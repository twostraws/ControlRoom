//
//  DeviceControlsClient.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Foundation

/// The device operations the device controls need. The live version talks to devicectl; tests supply fakes.
/// Every completion must be called on the main thread.
struct DeviceControlsClient {
    var fetchAppearance: (_ completion: @escaping (Result<DeviceCtl.AppearanceInfo, DeviceCtl.Error>) -> Void) -> Void
    var setAppearance: (_ style: DeviceCtl.UserInterfaceStyle, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    var fetchOrientation: (_ completion: @escaping (Result<DeviceCtl.OrientationInfo, DeviceCtl.Error>) -> Void) -> Void
    var setOrientation: (_ orientation: DeviceCtl.Orientation, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    var rotate: (_ direction: DeviceCtl.RotationDirection, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    var takeScreenshot: (_ destination: URL, _ completion: @escaping (Result<URL, DeviceCtl.Error>) -> Void) -> Void
    /// Copies the Mac's clipboard to the device.
    var sendClipboard: (_ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    /// Copies the device's clipboard to the Mac, replacing what was on the Mac's.
    var fetchClipboard: (_ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    /// Starts recording the device's screen to a movie. `onStarted` is called once video is being written,
    /// and `onFinished` exactly once when the recording ends for any reason: with the movie, with why
    /// there isn't one, or with a cancellation if it was stopped before it began.
    var startRecording: (_ destination: URL, _ onStarted: @escaping () -> Void, _ onFinished: @escaping (Result<URL, DeviceCtl.Error>) -> Void) -> Void
    /// Ends the recording, which then reports through `onFinished`.
    var stopRecording: () -> Void
    /// Turns a finished movie into another file type, and reports where the result is.
    var exportRecording: (_ movie: URL, _ format: SimCtl.IO.VideoFormat, _ completion: @escaping (Result<URL, DeviceCtl.Error>) -> Void) -> Void
}

extension DeviceControlsClient {
    /// `deviceName` is how the screen recorder finds the device: a capture device carries the name, not the UDID.
    static func live(deviceID: String, deviceName: String) -> DeviceControlsClient {
        let recorder = DeviceScreenRecorder()

        /// devicectl answers on a background queue; the model lives on the main thread.
        func onMain<Value>(_ completion: @escaping (Result<Value, DeviceCtl.Error>) -> Void) -> (Result<Value, DeviceCtl.Error>) -> Void {
            { result in DispatchQueue.main.async { completion(result) } }
        }

        return DeviceControlsClient(
            fetchAppearance: { DeviceCtl.fetchAppearance(deviceID, completion: onMain($0)) },
            setAppearance: { DeviceCtl.setAppearance(deviceID, style: $0, completion: onMain($1)) },
            fetchOrientation: { DeviceCtl.fetchOrientation(deviceID, completion: onMain($0)) },
            setOrientation: { DeviceCtl.setOrientation(deviceID, orientation: $0, completion: onMain($1)) },
            rotate: { DeviceCtl.rotate(deviceID, direction: $0, completion: onMain($1)) },
            takeScreenshot: { destination, completion in
                let format = DeviceCaptureFormats.imageFormat(for: destination)

                guard format != .png else {
                    DeviceCtl.takeScreenshot(deviceID, to: destination, completion: onMain(completion))
                    return
                }

                // devicectl only writes PNG, so capture one and convert it.
                let capture = FileManager.default.temporaryDirectory.appendingPathComponent("ControlRoom-\(UUID().uuidString).png")

                DeviceCtl.takeScreenshot(deviceID, to: capture) { result in
                    let converted: Result<URL, DeviceCtl.Error> = result.flatMap { _ in
                        do {
                            try DeviceCaptureFormats.convertScreenshot(at: capture, to: destination, format: format)
                            return .success(destination)
                        } catch {
                            return .failure(.unknown(error))
                        }
                    }

                    try? FileManager.default.removeItem(at: capture)
                    onMain(completion)(converted)
                }
            },
            sendClipboard: { DeviceCtl.sendPasteboard(deviceID, completion: onMain($0)) },
            fetchClipboard: { DeviceCtl.fetchPasteboard(deviceID, completion: onMain($0)) },
            startRecording: { destination, onStarted, onFinished in
                // The recorder already answers on the main queue.
                recorder.start(deviceName: deviceName, to: destination, onStarted: onStarted) { result in
                    onFinished(result.mapError { $0 == .stoppedBeforeStarting ? .cancelled : .unknown($0) })
                }
            },
            stopRecording: { recorder.stop() },
            exportRecording: { movie, format, completion in
                // The exporter already answers on the main queue.
                DeviceCaptureFormats.export(movie: movie, as: format) { completion($0.mapError { .unknown($0) }) }
            }
        )
    }
}
