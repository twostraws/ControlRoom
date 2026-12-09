//
//  DeviceCtl.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import AppKit

/// A container for interacting with `xcrun devicectl`.
enum DeviceCtl: CommandLineCommandExecuter {
    typealias Error = CommandLineError

    static let launchPath = "/usr/bin/xcrun"

    /// Polls the device list. Only one `devicectl list` runs at a time: timer ticks that arrive while a
    /// listing is still running are dropped instead of stacking up more processes. A failed listing is
    /// reported as a `.failure` value and polling carries on, so one bad response doesn't end monitoring.
    static func watchDeviceList(filter: DeviceFilter? = nil, interval: TimeInterval = 5) -> AnyPublisher<Result<DeviceList, DeviceCtl.Error>, Never> {
        Timer.publish(every: interval, on: .main, in: .common)
            .autoconnect()
            .map { _ in () }
            .prepend(())
            .flatMap(maxPublishers: .max(1)) { _ in
                listDevices(filter: filter)
                    .map { Result<DeviceList, DeviceCtl.Error>.success($0) }
                    .catch { Just(Result<DeviceList, DeviceCtl.Error>.failure($0)) }
            }
            .eraseToAnyPublisher()
    }

    static func listDevices(filter: DeviceFilter? = nil) -> AnyPublisher<DeviceList, DeviceCtl.Error> {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-devices-\(UUID().uuidString).json")
        return executeJSONOutput(.list(.devices(filter), flags: [.jsonOutput(outputURL.path)]), outputURL: outputURL)
    }

    static func listApplications(_ deviceId: String, includeAllApps: Bool = true) -> AnyPublisher<DeviceCtl.ApplicationsList, DeviceCtl.Error> {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-apps-\(UUID().uuidString).json")
        var flags: [Flag] = [.jsonOutput(outputURL.path)]
        if includeAllApps {
            flags.append(.includeAllApps)
        }
        return executeJSONOutput(.listApps(deviceId, flags: flags), outputURL: outputURL)
    }

    /// Lists the app groups that the device's apps belong to. This is asked for separately from
    /// `listApplications`, so a devicectl that lacks the option only loses this list and not the apps.
    static func listAppGroups(_ deviceId: String) -> AnyPublisher<[AppGroup], DeviceCtl.Error> {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-app-groups-\(UUID().uuidString).json")
        let flags: [Flag] = [.jsonOutput(outputURL.path), .includeAllApps, .includeAppGroupIdentifiers]
        let apps: AnyPublisher<ApplicationsList, DeviceCtl.Error> = executeJSONOutput(.listApps(deviceId, flags: flags), outputURL: outputURL)
        return apps.map { AppGroup.groups(from: $0.apps) }.eraseToAnyPublisher()
    }

    static func deviceInfo(_ deviceId: String, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.deviceInfo(deviceId), completion: completion)
    }

    static func pair(_ deviceId: String, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.pair(deviceId), completion: completion)
    }

    static func unpair(_ deviceId: String, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.unpair(deviceId), completion: completion)
    }

    static func install(_ deviceId: String, appBundlePath: String, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.install(deviceId, appBundle: appBundlePath), completion: completion)
    }

    static func fetchAppIcon(_ deviceId: String, appBundleId: String, width: Int = 60, height: Int = 60, scale: Int = 2, allowPlaceholder: Bool = true, completion: @escaping (NSImage?) -> Void) {
        let destinationURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-appicon-\(UUID().uuidString).png")

        run(.appIcon(deviceId, appBundleId: appBundleId, width: width, height: height, scale: scale, allowPlaceholder: allowPlaceholder, destination: destinationURL.path)) { result in
            defer {
                try? FileManager.default.removeItem(at: destinationURL)
            }

            guard case .success = result,
                  let image = NSImage(contentsOf: destinationURL)
            else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }

            DispatchQueue.main.async {
                completion(image)
            }
        }
    }

    static func uninstall(_ deviceId: String, appID: String, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.uninstall(deviceId, appBundleId: appID), completion: completion)
    }

    static func launch(_ deviceId: String, appID: String, options: [Launch.Option] = [], completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.launch(deviceId, appBundleId: appID, options: options), completion: completion)
    }

    static func terminate(_ deviceId: String, pid: Int, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.terminate(deviceId, pid: pid), completion: completion)
    }

    static func openURL(_ deviceId: String, url: String, appID: String? = nil, options: [Launch.Option] = [], completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.openURL(deviceId, url: url, appBundleId: appID, options: options), completion: completion)
    }

    static func reboot(_ deviceId: String, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.reboot(deviceId), completion: completion)
    }

    static func fetchDisplaySummary(_ deviceId: String, completion: @escaping (Result<String, DeviceCtl.Error>) -> Void) {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-displays-\(UUID().uuidString).json")
        executeJSONValueOutput(.displays(deviceId, flags: [.jsonOutput(outputURL.path)]), outputURL: outputURL) { result in
            switch result {
            case .success(let json):
                completion(.success(parseDisplaySummary(from: json) ?? "Unknown"))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    static func fetchLockState(_ deviceId: String, completion: @escaping (Result<String, DeviceCtl.Error>) -> Void) {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-lockstate-\(UUID().uuidString).json")
        executeJSONValueOutput(.lockState(deviceId, flags: [.jsonOutput(outputURL.path)]), outputURL: outputURL) { result in
            switch result {
            case .success(let json):
                completion(.success(parseLockState(from: json) ?? "Unknown"))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    static func registerLoggingProfile(completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.registerLoggingProfile(), completion: completion)
    }

    static func gatherSysdiagnose(_ deviceId: String, destination: String, gatherFullLogs: Bool = false, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.sysdiagnose(deviceId, destination: destination, gatherFullLogs: gatherFullLogs), completion: completion)
    }

    static func postNotifications(_ deviceId: String, names: [String], completion: ((Result<Data, CommandLineError>) -> Void)? = nil) {
        run(.postNotifications(deviceId, names: names), completion: completion)
    }

    static func observeNotifications(_ deviceId: String, names: [String], sessionTimeout: Int = 15, timeout: Int = 20, completion: @escaping (Result<String, DeviceCtl.Error>) -> Void) {
        executeText(.observeNotifications(deviceId, names: names, sessionTimeout: sessionTimeout, timeout: timeout)) { result in
            switch result {
            case .success(let output):
                completion(.success(output.trimmingCharacters(in: .whitespacesAndNewlines)))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    static func listProcesses(_ deviceId: String) -> AnyPublisher<DeviceCtl.ProcessesList, DeviceCtl.Error> {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-processes-\(UUID().uuidString).json")
        return executeJSONOutput(.listProcesses(deviceId, flags: [.jsonOutput(outputURL.path)]), outputURL: outputURL)
    }

    /// Finds the PID of a running app by matching bundle identifier to process executable path
    static func findPid(for bundleId: String, on deviceId: String) -> AnyPublisher<Int?, DeviceCtl.Error> {
        Publishers.Zip(
            listApplications(deviceId, includeAllApps: true),
            listProcesses(deviceId)
        )
        .map { (appsList, processesList) -> Int? in
            // Find the app with matching bundle identifier
            guard let app = appsList.apps.first(where: { $0.bundleIdentifier == bundleId }) else {
                return nil
            }

            // Find the process with matching container ID
            guard let appContainerId = app.appContainerId else {
                return nil
            }

            let matchingProcess = processesList.processes.first { process in
                process.appContainerId == appContainerId
            }

            return matchingProcess?.processIdentifier
        }
        .eraseToAnyPublisher()
    }

    /// Runs a command that writes its result to `outputURL` and decodes it. The command starts when the
    /// publisher is subscribed to, and cancelling the subscription stops the devicectl process.
    static func executeJSONOutput<T: Decodable>(_ command: Command, outputURL: URL) -> AnyPublisher<T, DeviceCtl.Error> {
        let cancellation = Cancellation()

        return Deferred {
            Future<Data, DeviceCtl.Error> { promise in
                let handle = run(command) { result in
                    switch result {
                    case .success:
                        do {
                            promise(.success(try Data(contentsOf: outputURL)))
                        } catch {
                            promise(.failure(.unknown(error)))
                        }
                    case .failure(let error):
                        promise(.failure(error))
                    }
                }

                cancellation.track(handle)
            }
        }
        .handleEvents(
            receiveCompletion: { _ in try? FileManager.default.removeItem(at: outputURL) },
            receiveCancel: {
                cancellation.cancel()
                try? FileManager.default.removeItem(at: outputURL)
            }
        )
        .tryMap { data -> T in
            try JSONDecoder().decode(T.self, from: data)
        }
        .mapError { error in
            if let cmd = error as? CommandLineError { return cmd }
            return .unknown(error)
        }
        .eraseToAnyPublisher()
    }

    private static func executeJSONValueOutput(_ command: Command, outputURL: URL, completion: @escaping (Result<Any, DeviceCtl.Error>) -> Void) {
        run(command) { result in
            defer {
                try? FileManager.default.removeItem(at: outputURL)
            }

            switch result {
            case .success:
                do {
                    let data = try Data(contentsOf: outputURL)
                    let json = try JSONSerialization.jsonObject(with: data)
                    completion(.success(json))
                } catch {
                    completion(.failure(.unknown(error)))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private static func executeText(_ command: Command, completion: @escaping (Result<String, DeviceCtl.Error>) -> Void) {
        run(command) { result in
            switch result {
            case .success(let data):
                let output = String(data: data, encoding: .utf8) ?? ""
                completion(.success(output))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    /// Runs a file transfer command and blocks the calling (background) thread until it finishes, times out or is cancelled.
    static func runFileCommand(_ command: Command, cancellation: Cancellation? = nil) -> Result<Data, DeviceCtl.Error> {
        DeviceCtlRunner.shared.runAndWait(launchPath, arguments: command.arguments, environmentOverrides: command.environmentOverrides, timeout: defaultTimeout(for: command), cancellation: cancellation)
    }

    /// Runs a devicectl command without blocking a thread while it runs. Every command gets a deadline,
    /// because devicectl has no timeout of its own and can wait forever on a device that is locked,
    /// asleep, mid-reconnect, or showing a Trust prompt.
    @discardableResult
    static func run(_ command: Command, timeout: TimeInterval? = nil, completion: ((Result<Data, CommandLineError>) -> Void)? = nil) -> DeviceCtlRunner.Handle {
        DeviceCtlRunner.shared.run(launchPath, arguments: command.arguments, environmentOverrides: command.environmentOverrides, timeout: timeout ?? defaultTimeout(for: command)) { result in
            completion?(result)
        }
    }

    /// How long a command may run before it is stopped. `nil` means no limit, for commands that are
    /// meant to wait (attached console sessions, or ones that pass devicectl's own `--timeout`).
    static func defaultTimeout(for command: Command) -> TimeInterval? {
        let arguments = command.arguments

        if arguments.contains("--console") || arguments.contains("--timeout") {
            return nil
        }

        if arguments.contains("sysdiagnose") {
            return 30 * 60
        }

        if arguments.contains("copy") {
            // Generous, because stopping devicectl doesn't stop a copy that is under way: a deadline that
            // fires on a slow but healthy transfer would report a failure for something that then succeeds.
            return 60 * 60
        }

        if arguments.contains("install") {
            return 15 * 60
        }

        if arguments.contains("pair") {
            // Pairing waits for someone to tap Trust on the device.
            return 2 * 60
        }

        return 45
    }
}
