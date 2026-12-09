//
//  DeviceCtl+Controls.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import AppKit

extension DeviceCtl {
    // MARK: - Device controls

    /// Saves a PNG of the device's screen to `url`. `completion` is called on a background queue.
    static func takeScreenshot(_ deviceId: String, to url: URL, completion: @escaping (Result<URL, DeviceCtl.Error>) -> Void) {
        run(.screenshot(deviceId, destination: url.path)) { result in
            completion(result.map { _ in url })
        }
    }

    static func fetchAppearance(_ deviceId: String, completion: @escaping (Result<AppearanceInfo, DeviceCtl.Error>) -> Void) {
        fetchJSON(completion: completion) { .appearanceInfo(deviceId, flags: [.jsonOutput($0)]) }
    }

    static func setAppearance(_ deviceId: String, style: UserInterfaceStyle, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.setAppearance(deviceId, style: style)) { completion($0.map { _ in () }) }
    }

    static func fetchOrientation(_ deviceId: String, completion: @escaping (Result<OrientationInfo, DeviceCtl.Error>) -> Void) {
        fetchJSON(completion: completion) { .orientationInfo(deviceId, flags: [.jsonOutput($0)]) }
    }

    static func setOrientation(_ deviceId: String, orientation: Orientation, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.setOrientation(deviceId, orientation: orientation)) { completion($0.map { _ in () }) }
    }

    static func rotate(_ deviceId: String, direction: RotationDirection, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.rotate(deviceId, direction: direction)) { completion($0.map { _ in () }) }
    }

    static func setLocation(_ deviceId: String, latitude: Double, longitude: Double, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.setLocation(deviceId, latitude: latitude, longitude: longitude)) { completion($0.map { _ in () }) }
    }

    static func clearLocation(_ deviceId: String, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.clearLocation(deviceId)) { completion($0.map { _ in () }) }
    }

    /// Copies the Mac's clipboard to the device's.
    static func sendPasteboard(_ deviceId: String, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.sendPasteboard(deviceId)) { completion($0.map { _ in () }) }
    }

    /// Copies the device's clipboard to the Mac's, replacing what was there.
    static func fetchPasteboard(_ deviceId: String, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.fetchPasteboard(deviceId)) { completion($0.map { _ in () }) }
    }

    // MARK: - Processes

    /// Lists every process running on the device. `completion` is called on a background queue.
    static func fetchProcesses(_ deviceId: String, completion: @escaping (Result<[Process], DeviceCtl.Error>) -> Void) {
        fetchJSON(completion: { (result: Result<RunningProcesses, DeviceCtl.Error>) in
            completion(result.map(\.runningProcesses))
        }, command: { .listProcesses(deviceId, flags: [.jsonOutput($0)]) })
    }

    /// Asks a process to quit, or with `force` kills it without giving it the chance to clean up.
    static func terminateProcess(_ deviceId: String, pid: Int, force: Bool, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) {
        run(.terminate(deviceId, pid: pid, options: force ? [.forceKill] : [])) { completion($0.map { _ in () }) }
    }

    /// Runs a command that writes JSON to a temporary file and decodes the payload inside its `result`.
    /// `completion` is called on a background queue.
    private static func fetchJSON<Payload: Decodable>(completion: @escaping (Result<Payload, DeviceCtl.Error>) -> Void, command: (_ outputPath: String) -> Command) {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-\(UUID().uuidString).json")

        run(command(outputURL.path)) { result in
            defer { try? FileManager.default.removeItem(at: outputURL) }

            switch result {
            case .success:
                do {
                    let envelope = try JSONDecoder().decode(ResultEnvelope<Payload>.self, from: Data(contentsOf: outputURL))
                    completion(.success(envelope.result))
                } catch {
                    completion(.failure(.unknown(error)))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }
}
