//
//  DeviceProcessesTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

@testable import Control_Room
import XCTest

final class DeviceProcessesTests: XCTestCase {
    private var device: FakeProcessDevice!
    private var model: DeviceProcesses!

    override func setUp() {
        device = FakeProcessDevice()
        device.running = [
            DeviceProcess(pid: 1, path: "/sbin/launchd"),
            DeviceProcess(pid: 895, path: "/private/var/containers/Bundle/Application/A8004760/ExampleTool.app/ExampleTool"),
            DeviceProcess(pid: 412, path: "/private/var/containers/Bundle/Application/6C2983C4/Maps.app/PlugIns/GeneralMapsWidget.appex/GeneralMapsWidget"),
            DeviceProcess(pid: 77, path: "/System/Library/CoreServices/SpringBoard.app/SpringBoard"),
            DeviceProcess(pid: 1203, path: "/private/var/containers/Bundle/Application/00AA2A24/SampleApp.app/SampleApp")
        ]
        model = DeviceProcesses(client: device.client)
    }

    // MARK: - Reading devicectl's output

    func testProcessComesFromAFileURL() {
        let process = DeviceProcess(DeviceCtl.Process(executable: "file:///private/var/containers/Bundle/Application/F42F5A0E/Mobile%20Notes.app/Mobile%20Notes", processIdentifier: 321))

        XCTAssertEqual(process.pid, 321)
        XCTAssertEqual(process.path, "/private/var/containers/Bundle/Application/F42F5A0E/Mobile Notes.app/Mobile Notes")
        XCTAssertEqual(process.name, "Mobile Notes")
        XCTAssertTrue(process.isApp)
    }

    func testDaemonsAndExtensionsAreNotApps() {
        XCTAssertFalse(DeviceProcess(pid: 1, path: "/sbin/launchd").isApp)
        XCTAssertFalse(DeviceProcess(pid: 2, path: "/private/var/containers/Bundle/Application/X/Maps.app/PlugIns/Widget.appex/Widget").isApp)
        XCTAssertTrue(DeviceProcess(pid: 3, path: "/System/Library/CoreServices/SpringBoard.app/SpringBoard").isApp)
    }

    func testRunningProcessesDecoding() throws {
        let json = #"{"result": {"runningProcesses": [{"executable": "file:///sbin/launchd", "processIdentifier": 1}]}}"#
        let payload = try JSONDecoder().decode(DeviceCtl.ResultEnvelope<DeviceCtl.RunningProcesses>.self, from: Data(json.utf8)).result

        XCTAssertEqual(payload.runningProcesses.map(\.processIdentifier), [1])
    }

    func testQuitCommands() {
        XCTAssertEqual(DeviceCtl.Command.terminate("D", pid: 42).arguments, ["devicectl", "device", "process", "terminate", "--device", "D", "--pid", "42"])
        XCTAssertEqual(DeviceCtl.Command.terminate("D", pid: 42, options: [.forceKill]).arguments, ["devicectl", "device", "process", "terminate", "--device", "D", "--pid", "42", "--kill"])
    }

    // MARK: - Listing

    func testAppsOnlyIsTheDefaultAndSortsByName() {
        model.refresh()

        XCTAssertEqual(model.visibleProcesses.map(\.name), ["ExampleTool", "SampleApp", "SpringBoard"])
        XCTAssertEqual(model.processes.count, 5)
    }

    func testEverythingIsListedWithAppsOnlyOff() {
        model.refresh()
        model.showsAppsOnly = false

        XCTAssertEqual(model.visibleProcesses.count, 5)
    }

    func testFilterMatchesNamePathAndPID() {
        model.refresh()
        model.showsAppsOnly = false

        model.filter = "sample"
        XCTAssertEqual(model.visibleProcesses.map(\.pid), [1203])

        model.filter = "PlugIns"
        XCTAssertEqual(model.visibleProcesses.map(\.pid), [412])

        model.filter = "77"
        XCTAssertEqual(model.visibleProcesses.map(\.pid), [77])
    }

    func testSortingByPID() {
        model.refresh()
        model.sortOrder = [KeyPathComparator(\DeviceProcess.pid, order: .reverse)]

        XCTAssertEqual(model.visibleProcesses.map(\.pid), [1203, 895, 77])
    }

    func testListingFailureIsReported() {
        device.listFailure = .unknown(NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: "The device is locked."]))

        model.refresh()

        XCTAssertEqual(model.errorMessage, "Couldn’t list the processes: The device is locked.")
        XCTAssertFalse(model.isLoading)
    }

    // MARK: - Quitting

    func testNothingIsStoppedUntilConfirmed() {
        model.refresh()
        XCTAssertFalse(model.canTerminate, "nothing is selected")

        model.selection = 895
        model.requestTermination()

        XCTAssertEqual(model.pendingTermination?.name, "ExampleTool")
        XCTAssertTrue(device.terminations.isEmpty)

        model.cancelTermination()

        XCTAssertNil(model.pendingTermination)
        XCTAssertTrue(device.terminations.isEmpty)
    }

    func testConfirmedQuitStopsTheProcessAndRefreshes() {
        model.refresh()
        model.selection = 895
        model.requestTermination()

        model.confirmTermination(force: false)

        XCTAssertEqual(device.terminations.map(\.pid), [895])
        XCTAssertEqual(device.terminations.map(\.force), [false])
        XCTAssertEqual(model.statusMessage, "Asked ExampleTool to quit.")
        XCTAssertFalse(model.processes.contains { $0.pid == 895 })
        XCTAssertNil(model.selection)
        XCTAssertEqual(device.listCount, 2, "the list is read again afterwards")
    }

    func testForceQuitKills() {
        model.refresh()
        model.selection = 1203
        model.requestTermination()

        model.confirmTermination(force: true)

        XCTAssertEqual(device.terminations.map(\.force), [true])
        XCTAssertEqual(model.statusMessage, "Force quit SampleApp.")
    }

    func testFailedQuitIsReportedAndLeavesTheProcessListed() {
        model.refresh()
        model.selection = 77
        model.requestTermination()
        device.terminateFailure = .unknown(NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: "Operation not permitted."]))

        model.confirmTermination(force: false)

        XCTAssertEqual(model.errorMessage, "Couldn’t stop SpringBoard: Operation not permitted.")
        XCTAssertTrue(model.processes.contains { $0.pid == 77 })
    }
}

/// An in-memory stand-in for a device's process list.
private final class FakeProcessDevice {
    var running: [DeviceProcess] = []
    var listFailure: DeviceCtl.Error?
    var terminateFailure: DeviceCtl.Error?

    private(set) var listCount = 0
    private(set) var terminations: [(pid: Int, force: Bool)] = []

    var client: DeviceProcessesClient {
        DeviceProcessesClient(
            list: { [unowned self] completion in
                listCount += 1
                completion(listFailure.map { .failure($0) } ?? .success(running))
            },
            terminate: { [unowned self] pid, force, completion in
                terminations.append((pid, force))

                if let terminateFailure {
                    completion(.failure(terminateFailure))
                } else {
                    running.removeAll { $0.pid == pid }
                    completion(.success(()))
                }
            }
        )
    }
}
