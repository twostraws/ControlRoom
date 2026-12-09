//
//  DeviceControlsTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

@testable import Control_Room
import XCTest

final class DeviceControlsTests: XCTestCase {
    private var device: FakeControlsDevice!
    private var controls: DeviceControls!
    private let screenshotURL = URL(fileURLWithPath: "/tmp/ControlRoom-test.png")
    private let movieURL = URL(fileURLWithPath: "/tmp/ControlRoom-test.mov")
    private let gifURL = URL(fileURLWithPath: "/tmp/ControlRoom-test.gif")
    /// The file type chosen for recordings, as the capture settings would report it.
    private var recordingFormat = SimCtl.IO.VideoFormat.h264

    override func setUp() {
        device = FakeControlsDevice()
        recordingFormat = .h264
        controls = DeviceControls(
            client: device.client,
            screenshotDestination: { [screenshotURL] in screenshotURL },
            recordingDestination: { [movieURL] in movieURL },
            recordingFormat: { [unowned self] in recordingFormat }
        )
    }

    private var isRecording: Bool {
        if case .recording = controls.recordingState { return true }
        return false
    }

    private func failure(_ message: String) -> DeviceCtl.Error {
        .unknown(NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
    }

    // MARK: - Commands

    func testControlCommands() {
        XCTAssertEqual(DeviceCtl.Command.screenshot("D", destination: "/tmp/shot.png").arguments, ["devicectl", "device", "capture", "screenshot", "--device", "D", "--destination", "/tmp/shot.png"])
        XCTAssertEqual(DeviceCtl.Command.setAppearance("D", style: .dark).arguments, ["devicectl", "device", "settings", "appearance", "--device", "D", "--mode", "dark"])
        XCTAssertEqual(DeviceCtl.Command.setOrientation("D", orientation: .landscapeLeft).arguments, ["devicectl", "device", "orientation", "set", "--device", "D", "landscapeLeft"])
        XCTAssertEqual(DeviceCtl.Command.rotate("D", direction: .right).arguments, ["devicectl", "device", "orientation", "rotate", "--device", "D", "right"])
        XCTAssertEqual(DeviceCtl.Command.clearLocation("D").arguments, ["devicectl", "device", "simulate", "location", "clear", "--device", "D"])
        XCTAssertEqual(DeviceCtl.Command.appearanceInfo("D", flags: [.jsonOutput("/tmp/a.json")]).arguments, ["devicectl", "device", "info", "appearance", "--device", "D", "--json-output", "/tmp/a.json"])
        XCTAssertEqual(DeviceCtl.Command.orientationInfo("D", flags: [.jsonOutput("/tmp/o.json")]).arguments, ["devicectl", "device", "orientation", "get", "--device", "D", "--json-output", "/tmp/o.json"])
    }

    func testNegativeCoordinatesAreJoinedToTheirOptions() {
        // devicectl rejects "--longitude -122.00902": the value is taken for another option.
        let command: DeviceCtl.Command = .setLocation("D", latitude: 37.3349, longitude: -122.00902)

        XCTAssertEqual(command.arguments, ["devicectl", "device", "simulate", "location", "coordinate", "--device", "D", "--latitude=37.3349", "--longitude=-122.00902"])
    }

    // MARK: - Decoding

    func testAppearanceDecoding() throws {
        let json = #"{"info": {}, "result": {"deviceIdentifier": "D", "lookAndFeel": "Liquid Glass", "textSize": "Large", "userInterfaceStyle": "dark"}}"#
        let info = try JSONDecoder().decode(DeviceCtl.ResultEnvelope<DeviceCtl.AppearanceInfo>.self, from: Data(json.utf8)).result

        XCTAssertEqual(info.style, .dark)
        XCTAssertEqual(info.textSize, "Large")
    }

    func testOrientationDecodingPrefersTheNonFlatOrientation() throws {
        // A device lying on a desk reports faceUp; the screen is drawn for the last upright orientation.
        let json = #"{"result": {"deviceIsOrientationLocked": true, "deviceOrientation": "faceUp", "deviceOrientationNonFlat": "landscapeRight"}}"#
        let info = try JSONDecoder().decode(DeviceCtl.ResultEnvelope<DeviceCtl.OrientationInfo>.self, from: Data(json.utf8)).result

        XCTAssertEqual(info.orientation, .landscapeRight)
        XCTAssertEqual(info.deviceIsOrientationLocked, true)
    }

    // MARK: - Reading state

    func testRefreshReadsAppearanceAndOrientation() {
        device.appearance = "dark"
        device.orientation = "landscapeLeft"
        device.isOrientationLocked = true

        controls.refresh()

        XCTAssertEqual(controls.appearance, .dark)
        XCTAssertEqual(controls.orientation, .landscapeLeft)
        XCTAssertTrue(controls.isOrientationLocked)
        XCTAssertFalse(controls.isLoading)
        XCTAssertNil(controls.errorMessage)
    }

    func testRefreshFailureIsReportedAndLeavesControlsUnknown() {
        device.fetchFailure = failure("The device is locked.")

        controls.refresh()

        XCTAssertNil(controls.appearance)
        XCTAssertNil(controls.orientation)
        XCTAssertFalse(controls.isLoading)
        XCTAssertEqual(controls.errorMessage?.contains("The device is locked."), true)
    }

    // MARK: - Appearance

    func testChangingAppearanceShowsTheChoiceWhileTheDeviceCatchesUp() {
        device.holdsChanges = true
        controls.refresh()

        controls.setAppearance(.dark)

        XCTAssertEqual(controls.appearance, .dark)
        XCTAssertTrue(controls.isChangingAppearance)
        XCTAssertEqual(device.appearanceRequests, [.dark])

        device.finishChange(.success(()))

        XCTAssertEqual(controls.appearance, .dark)
        XCTAssertFalse(controls.isChangingAppearance)
    }

    func testRefusedAppearanceChangeIsPutBack() {
        device.holdsChanges = true
        controls.refresh()
        controls.setAppearance(.dark)

        device.finishChange(.failure(failure("Not supported by this device.")))

        XCTAssertEqual(controls.appearance, .light)
        XCTAssertEqual(controls.errorMessage, "Couldn’t change the appearance: Not supported by this device.")
    }

    func testChoosingTheCurrentAppearanceDoesNothing() {
        controls.refresh()

        controls.setAppearance(.light)

        XCTAssertTrue(device.appearanceRequests.isEmpty)
    }

    // MARK: - Orientation

    func testSettingAnOrientation() {
        controls.refresh()

        controls.setOrientation(.landscapeRight)

        XCTAssertEqual(device.orientationRequests, [.landscapeRight])
        XCTAssertEqual(controls.orientation, .landscapeRight)
        XCTAssertFalse(controls.isChangingOrientation)
    }

    func testRefusedOrientationChangeIsPutBack() {
        device.holdsChanges = true
        controls.refresh()
        controls.setOrientation(.landscapeRight)

        device.finishChange(.failure(failure("The device is locked.")))

        XCTAssertEqual(controls.orientation, .portrait)
        XCTAssertEqual(controls.errorMessage, "Couldn’t change the orientation: The device is locked.")
    }

    func testRotatingAsksTheDeviceWhichWayItNowFaces() {
        controls.refresh()

        controls.rotate(.right)

        XCTAssertEqual(device.rotations, [.right])
        XCTAssertEqual(controls.orientation, .landscapeRight, "read back from the device, not guessed")
        XCTAssertFalse(controls.isChangingOrientation)
    }

    // MARK: - Screenshot

    func testScreenshotIsSavedWhereTheDestinationSays() {
        controls.takeScreenshot()

        XCTAssertEqual(device.screenshotDestinations, [screenshotURL])
        XCTAssertEqual(controls.lastScreenshotURL, screenshotURL)
        XCTAssertFalse(controls.isTakingScreenshot)
    }
}

extension DeviceControlsTests {
    // MARK: - Screen recording

    func testRecordingRunsFromStartToSavedMovie() {
        controls.startRecording()

        XCTAssertEqual(controls.recordingState, .starting)
        XCTAssertEqual(device.recordingDestinations, [movieURL])

        device.recordingStarted()
        XCTAssertTrue(isRecording)

        controls.stopRecording()
        XCTAssertEqual(controls.recordingState, .stopping)
        XCTAssertEqual(device.stopRecordingCount, 1)

        device.recordingFinished(.success(movieURL))

        XCTAssertEqual(controls.recordingState, .idle)
        XCTAssertEqual(controls.lastRecordingURL, movieURL)
        XCTAssertNil(controls.errorMessage)
    }

    func testAPlainRecordingIsNotConverted() {
        controls.startRecording()
        device.recordingStarted()
        controls.stopRecording()
        device.recordingFinished(.success(movieURL))

        XCTAssertTrue(device.exports.isEmpty)
        XCTAssertEqual(controls.lastRecordingURL, movieURL)
    }

    func testARecordingIsConvertedToTheChosenFileTypeBeforeItCountsAsSaved() {
        recordingFormat = .mediumGif
        controls.startRecording()
        device.recordingStarted()
        controls.stopRecording()
        device.recordingFinished(.success(movieURL))

        XCTAssertEqual(controls.recordingState, .stopping, "still saving while the movie is converted")
        XCTAssertNil(controls.lastRecordingURL)
        XCTAssertEqual(device.exports.map(\.movie), [movieURL])
        XCTAssertEqual(device.exports.map(\.format), [.mediumGif])

        device.exportFinished(.success(gifURL))

        XCTAssertEqual(controls.recordingState, .idle)
        XCTAssertEqual(controls.lastRecordingURL, gifURL)
        XCTAssertNil(controls.errorMessage)
    }

    func testTheFileTypeIsFixedWhenTheRecordingStarts() {
        recordingFormat = .smallGif
        controls.startRecording()
        device.recordingStarted()

        recordingFormat = .h264
        controls.stopRecording()
        device.recordingFinished(.success(movieURL))

        XCTAssertEqual(device.exports.map(\.format), [.smallGif])
    }

    func testAFailedConversionKeepsTheMovieAndSaysWhy() {
        recordingFormat = .fullGif
        controls.startRecording()
        device.recordingStarted()
        controls.stopRecording()
        device.recordingFinished(.success(movieURL))

        device.exportFinished(.failure(failure("The movie has no video.")))

        XCTAssertEqual(controls.recordingState, .idle)
        XCTAssertEqual(controls.lastRecordingURL, movieURL)
        XCTAssertEqual(controls.errorMessage, "Couldn’t save the recording as GIF (Full): The movie has no video.")
    }

    func testOnlyOneRecordingAtATime() {
        controls.startRecording()
        device.recordingStarted()

        controls.startRecording()

        XCTAssertEqual(device.recordingDestinations.count, 1)
    }

    func testStoppingBeforeRecordingBeginsIsNotAnError() {
        controls.startRecording()

        controls.stopRecording()
        device.recordingStarted()
        XCTAssertEqual(controls.recordingState, .stopping, "a late start doesn't undo the stop")

        device.recordingFinished(.failure(.cancelled))

        XCTAssertEqual(controls.recordingState, .idle)
        XCTAssertNil(controls.lastRecordingURL)
        XCTAssertNil(controls.errorMessage)
    }

    func testRecordingThatCannotStartSaysWhy() {
        controls.startRecording()

        device.recordingFinished(.failure(.unknown(DeviceScreenRecorder.Failure.cameraAccessDenied)))

        XCTAssertEqual(controls.recordingState, .idle)
        XCTAssertEqual(controls.errorMessage?.hasPrefix("Couldn’t record the screen: Control Room isn’t allowed to use the camera"), true)
    }

    func testRecordingThatEndsOnItsOwnIsReported() {
        controls.startRecording()
        device.recordingStarted()

        device.recordingFinished(.failure(.unknown(DeviceScreenRecorder.Failure.recordingFailed("The device was disconnected."))))

        XCTAssertEqual(controls.recordingState, .idle)
        XCTAssertEqual(controls.errorMessage, "Couldn’t record the screen: The recording stopped: The device was disconnected.")
    }

    func testStopDoesNothingWhenIdle() {
        controls.stopRecording()

        XCTAssertEqual(device.stopRecordingCount, 0)
        XCTAssertEqual(controls.recordingState, .idle)
    }

    func testCaptureDeviceIsMatchedByNameOnlyWhenUnambiguous() {
        XCTAssertEqual(DeviceScreenCapture.index(ofDeviceNamed: "Test iPad", in: ["Other iPad", "Test iPad"]), 1)
        XCTAssertEqual(DeviceScreenCapture.index(ofDeviceNamed: " TEST ipad ", in: ["Test iPad"]), 0)
        XCTAssertNil(DeviceScreenCapture.index(ofDeviceNamed: "Test iPad", in: ["iPad", "iPad"]))
        XCTAssertNil(DeviceScreenCapture.index(ofDeviceNamed: "iPad", in: ["iPad", "iPad"]), "two devices with one name can't be told apart")
        XCTAssertNil(DeviceScreenCapture.index(ofDeviceNamed: "Test iPad", in: []))
    }

    func testElapsedTimeText() {
        let start = Date(timeIntervalSince1970: 1_000)

        XCTAssertEqual(DeviceCaptureRows.elapsedText(from: start, to: start), "0:00")
        XCTAssertEqual(DeviceCaptureRows.elapsedText(from: start, to: start.addingTimeInterval(67.9)), "1:07")
        XCTAssertEqual(DeviceCaptureRows.elapsedText(from: start, to: start.addingTimeInterval(-5)), "0:00")
    }

    // MARK: - Capture settings

    func testFileTypeChosenInTheSystemTabIsTheOneCapturesUse() {
        // The System tab's dropdowns write the shared capture settings; the capture controller reads them when it captures.
        let defaults = UserDefaults.standard
        let original = defaults.string(forKey: "captureSettings")
        defer { defaults.set(original, forKey: "captureSettings") }

        var settings = CaptureSettings(imageFormat: .png, videoFormat: .h264, display: .internal, mask: .ignored, saveURL: .desktop)
        settings.imageFormat = .jpeg
        settings.videoFormat = .mediumGif
        defaults.set(settings.rawValue, forKey: "captureSettings")

        let capture = CaptureController()

        XCTAssertEqual(capture.imageFormatString, "JPEG")
        XCTAssertEqual(capture.videoFormatString, "GIF (Medium)")
        XCTAssertEqual(capture.makeScreenshotFilename(format: capture.settings.imageFormat).pathExtension, "jpeg")
    }

    // MARK: - Clipboard

    func testClipboardGoesEachWay() {
        controls.sendClipboardToDevice()
        XCTAssertEqual(controls.clipboardMessage, "The Mac’s clipboard is now on the device.")

        controls.copyClipboardFromDevice()
        XCTAssertEqual(controls.clipboardMessage, "The device’s clipboard is now on this Mac.")

        XCTAssertEqual(device.clipboardTransfers, ["to device", "to Mac"])
        XCTAssertFalse(controls.isTransferringClipboard)
    }

    func testFailedClipboardTransferIsReported() {
        device.clipboardFailure = failure("The device is locked.")

        controls.sendClipboardToDevice()

        XCTAssertNil(controls.clipboardMessage)
        XCTAssertEqual(controls.errorMessage, "Couldn’t send the clipboard: The device is locked.")
    }

    func testClipboardCommands() {
        XCTAssertEqual(DeviceCtl.Command.sendPasteboard("D").arguments, ["devicectl", "device", "pasteboard", "transfer", "to", "--device", "D"])
        XCTAssertEqual(DeviceCtl.Command.fetchPasteboard("D").arguments, ["devicectl", "device", "pasteboard", "transfer", "from", "--device", "D"])
    }

    func testFailedScreenshotIsReported() {
        device.screenshotFailure = failure("The device is locked.")

        controls.takeScreenshot()

        XCTAssertNil(controls.lastScreenshotURL)
        XCTAssertEqual(controls.errorMessage, "Couldn’t take a screenshot: The device is locked.")
    }
}
