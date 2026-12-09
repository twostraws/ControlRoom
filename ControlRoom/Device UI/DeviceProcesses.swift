//
//  DeviceProcesses.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Foundation

/// One process running on a device.
struct DeviceProcess: Identifiable, Hashable {
    let pid: Int
    /// Where its executable is on the device, e.g. `/private/var/containers/Bundle/Application/…/Notes.app/Notes`.
    let path: String

    var id: Int { pid }

    var name: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    /// True for the main executable of an app, as opposed to a daemon or an app extension.
    var isApp: Bool {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
        return folder.hasSuffix(".app")
    }
}

extension DeviceProcess {
    /// devicectl reports the executable as a `file://` URL.
    init(_ process: DeviceCtl.Process) {
        let path = URL(string: process.executable).flatMap { $0.isFileURL ? $0.path : nil } ?? process.executable
        self.init(pid: process.processIdentifier, path: path)
    }
}

/// The device operations the Processes tab needs. The live version talks to devicectl; tests supply fakes.
/// Every completion must be called on the main thread.
struct DeviceProcessesClient {
    var list: (_ completion: @escaping (Result<[DeviceProcess], DeviceCtl.Error>) -> Void) -> Void
    /// Asks a process to quit, or with `force` kills it outright.
    var terminate: (_ pid: Int, _ force: Bool, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
}

extension DeviceProcessesClient {
    static func live(deviceID: String) -> DeviceProcessesClient {
        DeviceProcessesClient(
            list: { completion in
                DeviceCtl.fetchProcesses(deviceID) { result in
                    let processes = result.map { $0.map(DeviceProcess.init) }
                    DispatchQueue.main.async { completion(processes) }
                }
            },
            terminate: { pid, force, completion in
                DeviceCtl.terminateProcess(deviceID, pid: pid, force: force) { result in
                    DispatchQueue.main.async { completion(result) }
                }
            }
        )
    }
}

/// Drives the Processes tab of a physical device: what is running, and stopping one of them.
final class DeviceProcesses: ObservableObject {
    /// Everything running on the device, as of the last refresh.
    @Published private(set) var processes: [DeviceProcess] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isTerminating = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var statusMessage: String?
    /// The process waiting for the user to confirm that it should be stopped.
    @Published private(set) var pendingTermination: DeviceProcess?

    /// Hides daemons and app extensions, which is most of what runs on a device.
    @Published var showsAppsOnly = true
    @Published var filter = ""
    @Published var selection: DeviceProcess.ID?
    @Published var sortOrder: [KeyPathComparator<DeviceProcess>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]

    private let client: DeviceProcessesClient

    init(client: DeviceProcessesClient) {
        self.client = client
    }

    /// The processes to list, after the Apps Only switch, the filter and the sort order.
    var visibleProcesses: [DeviceProcess] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)

        return processes
            .filter { showsAppsOnly == false || $0.isApp }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query) || String($0.pid) == query }
            .sorted(using: sortOrder)
    }

    var selectedProcess: DeviceProcess? {
        processes.first { $0.id == selection }
    }

    var canTerminate: Bool {
        selectedProcess != nil && isTerminating == false
    }

    func refresh() {
        guard isLoading == false else { return }

        isLoading = true
        errorMessage = nil

        client.list { [weak self] result in
            guard let self else { return }

            self.isLoading = false

            switch result {
            case .success(let processes):
                self.processes = processes

                if self.selectedProcess == nil {
                    self.selection = nil
                }
            case .failure(let error):
                self.errorMessage = "Couldn’t list the processes: \(error.displayMessage)"
            }
        }
    }

    /// Asks for confirmation before stopping the selected process. Nothing is stopped until `confirmTermination(force:)`.
    func requestTermination() {
        guard canTerminate else { return }
        pendingTermination = selectedProcess
    }

    func cancelTermination() {
        pendingTermination = nil
    }

    /// Stops the process that was confirmed. With `force` it is killed without the chance to save anything.
    func confirmTermination(force: Bool) {
        guard let process = pendingTermination else { return }

        pendingTermination = nil

        guard isTerminating == false else { return }

        isTerminating = true
        errorMessage = nil
        statusMessage = nil

        client.terminate(process.pid, force) { [weak self] result in
            guard let self else { return }

            self.isTerminating = false

            switch result {
            case .success:
                self.statusMessage = force ? "Force quit \(process.name)." : "Asked \(process.name) to quit."
                // Drop it from the list straight away, then check what is really running.
                self.processes.removeAll { $0.pid == process.pid }
                self.selection = nil
                self.refresh()
            case .failure(let error):
                self.errorMessage = "Couldn’t stop \(process.name): \(error.displayMessage)"
            }
        }
    }
}
