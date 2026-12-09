//
//  FakeControlsDevice.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

@testable import Control_Room
import XCTest

/// An in-memory stand-in for a device's controls. Changes apply immediately unless `holdsChanges` is set.
final class FakeControlsDevice {
    var appearance = "light"
    var orientation = "portrait"
    var isOrientationLocked = false
    var fetchFailure: DeviceCtl.Error?
    var screenshotFailure: DeviceCtl.Error?
    var holdsChanges = false

    private(set) var appearanceRequests: [DeviceCtl.UserInterfaceStyle] = []
    private(set) var orientationRequests: [DeviceCtl.Orientation] = []
    private(set) var rotations: [DeviceCtl.RotationDirection] = []
    private(set) var screenshotDestinations: [URL] = []
    var clipboardFailure: DeviceCtl.Error?
    private(set) var clipboardTransfers: [String] = []
    private(set) var recordingDestinations: [URL] = []
    private(set) var stopRecordingCount = 0
    private var recordingOnStarted: (() -> Void)?
    private var recordingOnFinished: ((Result<URL, DeviceCtl.Error>) -> Void)?
    private(set) var exports: [(movie: URL, format: SimCtl.IO.VideoFormat)] = []
    private var exportCompletion: ((Result<URL, DeviceCtl.Error>) -> Void)?

    /// The conversion to another file type has ended.
    func exportFinished(_ result: Result<URL, DeviceCtl.Error>) {
        exportCompletion?(result)
        exportCompletion = nil
    }

    /// The recorder reports that video is being written.
    func recordingStarted() {
        recordingOnStarted?()
    }

    /// The recorder reports that the recording has ended.
    func recordingFinished(_ result: Result<URL, DeviceCtl.Error>) {
        recordingOnFinished?(result)
        recordingOnFinished = nil
    }

    private var heldChange: ((Result<Void, DeviceCtl.Error>) -> Void)?

    var client: DeviceControlsClient {
        DeviceControlsClient(
            fetchAppearance: { [unowned self] completion in
                if let fetchFailure {
                    completion(.failure(fetchFailure))
                } else {
                    completion(.success(DeviceCtl.AppearanceInfo(userInterfaceStyle: appearance, textSize: "Large")))
                }
            },
            setAppearance: { [unowned self] style, completion in
                appearanceRequests.append(style)
                apply(completion) { self.appearance = style.rawValue }
            },
            fetchOrientation: { [unowned self] completion in
                if let fetchFailure {
                    completion(.failure(fetchFailure))
                } else {
                    completion(.success(DeviceCtl.OrientationInfo(deviceOrientation: orientation, deviceOrientationNonFlat: orientation, deviceIsOrientationLocked: isOrientationLocked)))
                }
            },
            setOrientation: { [unowned self] newOrientation, completion in
                orientationRequests.append(newOrientation)
                apply(completion) { self.orientation = newOrientation.rawValue }
            },
            rotate: { [unowned self] direction, completion in
                rotations.append(direction)
                apply(completion) {
                    // What the iPad did when asked to rotate right from portrait.
                    self.orientation = direction == .right ? "landscapeRight" : "landscapeLeft"
                }
            },
            takeScreenshot: { [unowned self] destination, completion in
                screenshotDestinations.append(destination)

                if let screenshotFailure {
                    completion(.failure(screenshotFailure))
                } else {
                    completion(.success(destination))
                }
            },
            sendClipboard: { [unowned self] completion in
                clipboardTransfers.append("to device")
                completion(clipboardFailure.map { .failure($0) } ?? .success(()))
            },
            fetchClipboard: { [unowned self] completion in
                clipboardTransfers.append("to Mac")
                completion(clipboardFailure.map { .failure($0) } ?? .success(()))
            },
            startRecording: { [unowned self] destination, onStarted, onFinished in
                recordingDestinations.append(destination)
                recordingOnStarted = onStarted
                recordingOnFinished = onFinished
            },
            stopRecording: { [unowned self] in
                stopRecordingCount += 1
            },
            exportRecording: { [unowned self] movie, format, completion in
                exports.append((movie, format))
                exportCompletion = completion
            }
        )
    }

    private func apply(_ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void, change: @escaping () -> Void) {
        if holdsChanges {
            heldChange = { result in
                if case .success = result {
                    change()
                }

                completion(result)
            }
        } else {
            change()
            completion(.success(()))
        }
    }

    func finishChange(_ result: Result<Void, DeviceCtl.Error>) {
        heldChange?(result)
        heldChange = nil
    }
}
