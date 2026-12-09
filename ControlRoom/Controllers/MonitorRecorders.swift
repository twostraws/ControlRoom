//
//  MonitorRecorders.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Foundation

/// Records a booted simulator's screen with `simctl io recordVideo`.
///
/// Everything here runs on the main thread, and so do the callbacks.
final class SimulatorScreenRecorder {
    /// simctl says nothing useful when it begins, so a recording counts as started once it has survived this long.
    static let startupTime: TimeInterval = 1

    private var process: Process?
    private var didStart = false
    private var didFinish = false
    private var stopRequested = false

    /// Starts recording the simulator to `url`, an MPEG-4 movie. `onStarted` is called once recording
    /// is under way, and `onFinished` exactly once when it ends: with the movie, with why there isn't
    /// one, or with a cancellation if it was stopped before it got going.
    func start(simulatorID: String, to url: URL, onStarted: @escaping () -> Void, onFinished: @escaping (Result<URL, CommandLineError>) -> Void) {
        let settings = CaptureController().settings
        let temporaryURL = FileManager.default.temporaryDirectory.appendingPathComponent("ControlRoom-monitor-\(UUID().uuidString).mp4")
        let process = SimCtl.startVideo(simulatorID, to: temporaryURL.path, type: .h264, display: settings.display, with: settings.mask)

        self.process = process
        didStart = false
        didFinish = false
        stopRequested = false

        let finish: () -> Void = { [weak self] in
            guard let self, self.didFinish == false else { return }

            self.didFinish = true
            self.process = nil

            let size = (try? FileManager.default.attributesOfItem(atPath: temporaryURL.path)[.size] as? Int) ?? 0

            guard size > 0 else {
                try? FileManager.default.removeItem(at: temporaryURL)

                if self.didStart {
                    onFinished(.failure(Self.failure("Nothing was recorded.")))
                } else if self.stopRequested {
                    onFinished(.failure(.cancelled))
                } else {
                    onFinished(.failure(Self.failure("The simulator couldn’t be recorded. Check that it is booted.")))
                }

                return
            }

            do {
                try FileManager.default.moveItem(at: temporaryURL, to: url)
                onFinished(.success(url))
            } catch {
                onFinished(.failure(.unknown(error)))
            }
        }

        process.terminationHandler = { _ in
            DispatchQueue.main.async(execute: finish)
        }

        // The process may have ended, or never launched, before the handler was in place.
        if process.isRunning == false {
            DispatchQueue.main.async(execute: finish)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startupTime) { [weak self] in
            guard let self, self.didFinish == false, process.isRunning else { return }

            self.didStart = true
            onStarted()
        }
    }

    /// Ends the recording. simctl finishes writing the movie when it is interrupted, then `onFinished` reports it.
    func stop() {
        stopRequested = true
        process?.interrupt()
    }

    private static func failure(_ message: String) -> CommandLineError {
        .unknown(NSError(domain: "SimulatorScreenRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
    }
}

/// Runs the screen recordings started from the Monitor view: at most one per monitored screen, of either kind.
///
/// Devices are recorded the way the Controls tab does it, and simulators with simctl. Both save plain
/// movies named after the screen, so several recordings made at once can be told apart.
final class MonitorRecorders {
    private let saveFolder: () -> URL
    private var deviceRecorders: [MonitorTarget.ID: DeviceScreenRecorder] = [:]
    private var simulatorRecorders: [MonitorTarget.ID: SimulatorScreenRecorder] = [:]

    /// `saveFolder` is asked where to put each new recording. By default that is the folder the other captures use.
    init(saveFolder: @escaping () -> URL = { CaptureController().settings.saveURL.url }) {
        self.saveFolder = saveFolder
    }

    /// Starts recording a monitored screen. Both callbacks arrive on the main thread; `onFinished` exactly once.
    func start(_ target: MonitorTarget, onStarted: @escaping () -> Void, onFinished: @escaping (Result<URL, DeviceCtl.Error>) -> Void) {
        let folder = saveFolder()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let destination = DeviceCtl.availableURL(forItemNamed: Self.fileName(for: target, at: Date()), in: folder)

        switch target.kind {
        case .device:
            let recorder = DeviceScreenRecorder()
            deviceRecorders[target.id] = recorder

            recorder.start(deviceName: target.name, to: destination, onStarted: onStarted) { [weak self] result in
                self?.deviceRecorders[target.id] = nil
                onFinished(result.mapError { $0 == .stoppedBeforeStarting ? .cancelled : .unknown($0) })
            }
        case .simulator:
            let recorder = SimulatorScreenRecorder()
            simulatorRecorders[target.id] = recorder

            recorder.start(simulatorID: target.id, to: destination, onStarted: onStarted) { [weak self] result in
                self?.simulatorRecorders[target.id] = nil
                onFinished(result)
            }
        }
    }

    /// Ends the recording of a screen, if there is one. Its `onFinished` then reports the movie.
    func stop(_ id: MonitorTarget.ID) {
        deviceRecorders[id]?.stop()
        simulatorRecorders[id]?.stop()
    }

    /// The name a recording is saved under, e.g. `ControlRoom-Test iPad-2026-12-08-14-05-09.mov`.
    /// Devices are recorded as QuickTime movies and simulators as MPEG-4.
    static func fileName(for target: MonitorTarget, at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "y-MM-dd-HH-mm-ss"

        let unsafe = CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)
        let name = target.name.components(separatedBy: unsafe).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let fileExtension = target.kind == .device ? "mov" : "mp4"

        return "ControlRoom-\(name.isEmpty ? "Screen" : name)-\(formatter.string(from: date)).\(fileExtension)"
    }
}
