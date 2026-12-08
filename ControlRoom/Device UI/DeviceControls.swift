//
//  DeviceControls.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Foundation

/// Drives a physical device's controls: screenshot, screen recording, appearance, orientation and clipboard.
final class DeviceControls: ObservableObject {
    enum RecordingState: Equatable {
        case idle
        /// Asked to record; waiting for permission, the device and the first video.
        case starting
        case recording(since: Date)
        /// Asked to stop; waiting for the movie to be saved.
        case stopping
    }

    /// Nil until the device has reported it.
    @Published private(set) var appearance: DeviceCtl.UserInterfaceStyle?
    /// Nil until the device has reported it.
    @Published private(set) var orientation: DeviceCtl.Orientation?
    /// With Orientation Lock on, the device accepts a new orientation but apps may not follow it.
    @Published private(set) var isOrientationLocked = false
    @Published private(set) var isLoading = false
    @Published private(set) var isChangingAppearance = false
    @Published private(set) var isChangingOrientation = false
    @Published private(set) var isTakingScreenshot = false
    @Published private(set) var errorMessage: String?
    /// Where the last screenshot was saved.
    @Published private(set) var lastScreenshotURL: URL?
    @Published private(set) var recordingState = RecordingState.idle
    /// Where the last screen recording was saved.
    @Published private(set) var lastRecordingURL: URL?
    @Published private(set) var isTransferringClipboard = false
    /// What the last clipboard transfer did.
    @Published private(set) var clipboardMessage: String?

    private let client: DeviceControlsClient
    private let screenshotDestination: () -> URL
    private let recordingDestination: () -> URL
    private let recordingFormat: () -> SimCtl.IO.VideoFormat
    private var pendingFetches = 0

    /// The destinations are asked for a fresh file URL each time a screenshot or a recording is made. A
    /// screenshot is saved in the image type its file extension names. A recording is always made as a
    /// movie at its destination, and then converted if `recordingFormat` asks for something else.
    init(
        client: DeviceControlsClient,
        screenshotDestination: @escaping () -> URL,
        recordingDestination: @escaping () -> URL,
        recordingFormat: @escaping () -> SimCtl.IO.VideoFormat = { .h264 }
    ) {
        self.client = client
        self.screenshotDestination = screenshotDestination
        self.recordingDestination = recordingDestination
        self.recordingFormat = recordingFormat
    }

    /// The controls for a real device. Captures go where simulator captures go, in the file types chosen for those.
    static func live(for device: DeviceCtl.Device) -> DeviceControls {
        DeviceControls(
            client: .live(deviceID: device.udid, deviceName: device.name),
            screenshotDestination: {
                let capture = CaptureController()
                return capture.makeScreenshotFilename(format: capture.settings.imageFormat)
            },
            recordingDestination: {
                // Same folder and naming as simulator recordings, but a QuickTime movie, which is what the recorder writes.
                let capture = CaptureController()
                let name = capture.makeVideoFilename().replacingOccurrences(of: ".mp4", with: ".mov")
                return capture.settings.saveURL.url.appendingPathComponent(name)
            },
            recordingFormat: { CaptureController().settings.videoFormat }
        )
    }

    /// Reads the device's current appearance and orientation.
    func refresh() {
        guard isLoading == false else { return }

        isLoading = true
        errorMessage = nil
        pendingFetches = 2

        client.fetchAppearance { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let info):
                self.appearance = info.style
            case .failure(let error):
                self.report("Couldn’t read the appearance", error)
            }

            self.fetchFinished()
        }

        fetchOrientation { [weak self] in
            self?.fetchFinished()
        }
    }

    private func fetchFinished() {
        pendingFetches -= 1

        if pendingFetches <= 0 {
            isLoading = false
        }
    }

    private func fetchOrientation(then completion: @escaping () -> Void) {
        client.fetchOrientation { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let info):
                self.orientation = info.orientation
                self.isOrientationLocked = info.deviceIsOrientationLocked ?? false
            case .failure(let error):
                self.report("Couldn’t read the orientation", error)
            }

            completion()
        }
    }

    // MARK: - Appearance

    func setAppearance(_ style: DeviceCtl.UserInterfaceStyle) {
        guard style != appearance, isChangingAppearance == false else { return }

        let previous = appearance
        // Show the choice straight away; it is put back if the device refuses.
        appearance = style
        isChangingAppearance = true
        errorMessage = nil

        client.setAppearance(style) { [weak self] result in
            guard let self else { return }

            self.isChangingAppearance = false

            if case .failure(let error) = result {
                self.appearance = previous
                self.report("Couldn’t change the appearance", error)
            }
        }
    }

    // MARK: - Orientation

    func setOrientation(_ newOrientation: DeviceCtl.Orientation) {
        guard newOrientation != orientation, isChangingOrientation == false else { return }

        let previous = orientation
        orientation = newOrientation
        isChangingOrientation = true
        errorMessage = nil

        client.setOrientation(newOrientation) { [weak self] result in
            guard let self else { return }

            self.isChangingOrientation = false

            if case .failure(let error) = result {
                self.orientation = previous
                self.report("Couldn’t change the orientation", error)
            }
        }
    }

    /// Turns the device a quarter turn, then asks it which way it now faces.
    func rotate(_ direction: DeviceCtl.RotationDirection) {
        guard isChangingOrientation == false else { return }

        isChangingOrientation = true
        errorMessage = nil

        client.rotate(direction) { [weak self] result in
            guard let self else { return }

            switch result {
            case .success:
                self.fetchOrientation {
                    self.isChangingOrientation = false
                }
            case .failure(let error):
                self.isChangingOrientation = false
                self.report("Couldn’t rotate the device", error)
            }
        }
    }

    // MARK: - Screenshot

    func takeScreenshot() {
        guard isTakingScreenshot == false else { return }

        isTakingScreenshot = true
        errorMessage = nil

        client.takeScreenshot(screenshotDestination()) { [weak self] result in
            guard let self else { return }

            self.isTakingScreenshot = false

            switch result {
            case .success(let url):
                self.lastScreenshotURL = url
            case .failure(let error):
                self.report("Couldn’t take a screenshot", error)
            }
        }
    }

    // MARK: - Screen recording

    /// Starts recording the device's screen. The first time, macOS asks the user for camera access.
    func startRecording() {
        guard recordingState == .idle else { return }

        recordingState = .starting
        errorMessage = nil
        // The file type is fixed when a recording starts, as it is for simulator recordings.
        let format = recordingFormat()

        client.startRecording(recordingDestination(), { [weak self] in
            // A stop that arrived while starting wins.
            guard let self, self.recordingState == .starting else { return }
            self.recordingState = .recording(since: Date())
        }, { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let url):
                self.finishRecording(at: url, format: format)
            case .failure(let error):
                self.recordingState = .idle

                // Stopping before anything was recorded is not worth an error message.
                if error.isCancellation == false {
                    self.report("Couldn’t record the screen", error)
                }
            }
        })
    }

    /// Reports the movie, after converting it when another file type was chosen. Until then the recording counts as being saved.
    private func finishRecording(at movie: URL, format: SimCtl.IO.VideoFormat) {
        guard format != .h264 else {
            recordingState = .idle
            lastRecordingURL = movie
            return
        }

        recordingState = .stopping

        client.exportRecording(movie, format) { [weak self] result in
            guard let self else { return }

            self.recordingState = .idle

            switch result {
            case .success(let url):
                self.lastRecordingURL = url
            case .failure(let error):
                // The movie itself was recorded and is still there.
                self.lastRecordingURL = movie
                self.report("Couldn’t save the recording as \(format.name)", error)
            }
        }
    }

    /// Stops the recording, or abandons one that hasn't begun yet. The movie is reported once it is saved.
    func stopRecording() {
        switch recordingState {
        case .starting, .recording:
            recordingState = .stopping
            client.stopRecording()
        case .idle, .stopping:
            break
        }
    }

    // MARK: - Clipboard

    /// Copies whatever is on the Mac's clipboard to the device's.
    func sendClipboardToDevice() {
        transferClipboard(using: client.sendClipboard, success: "The Mac’s clipboard is now on the device.", failure: "Couldn’t send the clipboard")
    }

    /// Copies whatever is on the device's clipboard to the Mac's, replacing what was there.
    func copyClipboardFromDevice() {
        transferClipboard(using: client.fetchClipboard, success: "The device’s clipboard is now on this Mac.", failure: "Couldn’t get the device’s clipboard")
    }

    private func transferClipboard(using transfer: (@escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void, success: String, failure: String) {
        guard isTransferringClipboard == false else { return }

        isTransferringClipboard = true
        clipboardMessage = nil
        errorMessage = nil

        transfer { [weak self] result in
            guard let self else { return }

            self.isTransferringClipboard = false

            switch result {
            case .success:
                self.clipboardMessage = success
            case .failure(let error):
                self.report(failure, error)
            }
        }
    }

    private func report(_ what: String, _ error: DeviceCtl.Error) {
        errorMessage = "\(what): \(error.displayMessage)"
    }
}
