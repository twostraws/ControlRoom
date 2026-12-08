//
//  DeviceScreenRecorder.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AVFoundation
import CoreMediaIO
import Foundation

/// Finds the screens of cabled iPhones and iPads, which macOS can treat as capture devices.
///
/// devicectl can only record simulators. QuickTime Player records a real device by asking CoreMediaIO
/// to show iOS devices as capture devices and then recording one like a camera, and this does the same.
/// It only works for a device connected by cable, and macOS guards it with the camera permission.
enum DeviceScreenCapture {
    /// Makes cabled iOS devices visible to AVFoundation in this process. They take about a second to
    /// appear afterwards. Safe to call more than once.
    static func allowScreenCaptureDevices() {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var allow: UInt32 = 1

        CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &allow)
    }

    /// The device screens AVFoundation can see right now. Empty until `allowScreenCaptureDevices()` has taken effect.
    static var devices: [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType]

        if #available(macOS 14.0, *) {
            types = [.external]
        } else {
            types = [.externalUnknown]
        }

        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .muxed, position: .unspecified).devices
    }

    /// Which of `names` is the device called `name`, if exactly one is.
    ///
    /// A capture device carries the device's name but not its UDID, so the name is all there is to match
    /// on. Two connected devices with the same name can't be told apart, and guessing could record the wrong one.
    static func index(ofDeviceNamed name: String, in names: [String]) -> Int? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = names.indices.filter { names[$0].trimmingCharacters(in: .whitespacesAndNewlines).compare(wanted, options: .caseInsensitive) == .orderedSame }

        return matches.count == 1 ? matches[0] : nil
    }

    /// The capture device for the device called `name`, if exactly one matches.
    static func device(named name: String) -> AVCaptureDevice? {
        let found = devices
        return index(ofDeviceNamed: name, in: found.map(\.localizedName)).map { found[$0] }
    }
}

/// Records one physical device's screen to a QuickTime movie.
final class DeviceScreenRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    enum Failure: LocalizedError, Equatable {
        case cameraAccessDenied
        case deviceNotFound(String)
        case cannotRecord(String)
        case recordingFailed(String)
        case stoppedBeforeStarting

        var errorDescription: String? {
            switch self {
            case .cameraAccessDenied:
                return "Control Room isn’t allowed to use the camera, which is how macOS treats a device’s screen. Allow it in System Settings › Privacy & Security › Camera."
            case .deviceNotFound(let name):
                return "“\(name)” isn’t available for recording. Screen recording needs the device connected by cable and unlocked, and its name must be unique among connected devices."
            case .cannotRecord(let reason):
                return "Recording couldn’t be set up: \(reason)"
            case .recordingFailed(let reason):
                return "The recording stopped: \(reason)"
            case .stoppedBeforeStarting:
                return "Recording was stopped before it started."
            }
        }
    }

    /// How long to wait for the device to show up after asking macOS to list device screens.
    private static let discoveryTimeout: TimeInterval = 6
    /// How long to wait for the device to send its first video once the output has been started.
    private static let firstVideoTimeout: TimeInterval = 15

    private let queue = DispatchQueue(label: "ControlRoom.DeviceScreenRecorder")
    private var session: AVCaptureSession?
    private var output: AVCaptureMovieFileOutput?
    private var onStarted: (() -> Void)?
    private var onFinished: ((Result<URL, Failure>) -> Void)?
    /// Set when the recording is ended because the device never sent any video.
    private var noVideoArrived = false

    /// Set from any thread by `stop()`, so that a start still waiting for the device can give up at once.
    private let stopLock = NSLock()
    private var stopFlag = false

    private var stopRequested: Bool {
        get {
            stopLock.lock()
            defer { stopLock.unlock() }
            return stopFlag
        }
        set {
            stopLock.lock()
            stopFlag = newValue
            stopLock.unlock()
        }
    }

    /// Starts recording the screen of the device called `deviceName` to `url`.
    ///
    /// `onStarted` is called once video is being written. `onFinished` is called exactly once, when the
    /// recording ends for any reason, with the movie's URL or why there isn't one. Both arrive on the
    /// main queue. The first use makes macOS ask the user for camera access.
    func start(deviceName: String, to url: URL, onStarted: @escaping () -> Void, onFinished: @escaping (Result<URL, Failure>) -> Void) {
        queue.async { [self] in
            guard self.onFinished == nil else {
                DispatchQueue.main.async { onFinished(.failure(.cannotRecord("A recording is already in progress."))) }
                return
            }

            self.onStarted = onStarted
            self.onFinished = onFinished
            stopRequested = false
            noVideoArrived = false

            // AVFoundation raises an exception, which ends the app, when asked to record to anything else.
            guard url.isFileURL else {
                finish(.failure(.cannotRecord("There is no folder to save the movie in.")))
                return
            }

            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                beginRecording(deviceName: deviceName, to: url)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [self] granted in
                    queue.async { [self] in
                        if granted {
                            beginRecording(deviceName: deviceName, to: url)
                        } else {
                            finish(.failure(.cameraAccessDenied))
                        }
                    }
                }
            default:
                finish(.failure(.cameraAccessDenied))
            }
        }
    }

    /// Ends the recording and saves the movie. If recording hasn't begun yet, it is abandoned.
    func stop() {
        stopRequested = true

        queue.async { [self] in
            // No output yet means the start is still looking for the device, and it will see the flag.
            guard let output else { return }

            output.stopRecording()

            // The delegate normally reports the saved movie. Don't leave the caller waiting if it never does.
            queue.asyncAfter(deadline: .now() + 10) { [self] in
                if self.output === output {
                    finish(.failure(.recordingFailed("The movie didn’t finish saving.")))
                }
            }
        }
    }

    /// Runs on `queue`.
    private func beginRecording(deviceName: String, to url: URL) {
        DeviceScreenCapture.allowScreenCaptureDevices()

        // The device takes a moment to appear after the opt-in.
        let deadline = Date().addingTimeInterval(Self.discoveryTimeout)
        var device = DeviceScreenCapture.device(named: deviceName)

        while device == nil, Date() < deadline, stopRequested == false {
            Thread.sleep(forTimeInterval: 0.25)
            device = DeviceScreenCapture.device(named: deviceName)
        }

        guard stopRequested == false else {
            finish(.failure(.stoppedBeforeStarting))
            return
        }

        guard let device else {
            finish(.failure(.deviceNotFound(deviceName)))
            return
        }

        let session = AVCaptureSession()
        let output = AVCaptureMovieFileOutput()

        do {
            let input = try AVCaptureDeviceInput(device: device)

            guard session.canAddInput(input) else {
                finish(.failure(.cannotRecord("The device’s screen can’t be used as a video source.")))
                return
            }

            session.addInput(input)
        } catch {
            finish(.failure(.cannotRecord(error.localizedDescription)))
            return
        }

        guard session.canAddOutput(output) else {
            finish(.failure(.cannotRecord("The movie file output couldn’t be attached.")))
            return
        }

        session.addOutput(output)

        // Picture only. The device's sound would bring the microphone permission into it as well.
        output.connection(with: .audio)?.isEnabled = false

        limitBitRate(of: output)

        self.session = session
        self.output = output

        session.startRunning()

        guard stopRequested == false else {
            finish(.failure(.stoppedBeforeStarting))
            return
        }

        try? FileManager.default.removeItem(at: url)
        output.startRecording(to: url, recordingDelegate: self)
    }

    /// The bit rate movies are recorded at. Left to itself the output records a full-resolution iPad
    /// screen at about 20 Mbit/s, which is 150 MB a minute; screen content looks the same at far less.
    static let videoBitRate = 6_000_000

    /// Asks for H.264 at `videoBitRate`. On macOS a movie file output takes the full set of video settings.
    private func limitBitRate(of output: AVCaptureMovieFileOutput) {
        guard let connection = output.connection(with: .video) else { return }

        output.setOutputSettings([
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Self.videoBitRate]
        ], for: connection)
    }

    /// Runs on `queue`. Tears the session down and reports the outcome once.
    private func finish(_ result: Result<URL, Failure>) {
        session?.stopRunning()
        session = nil
        output = nil
        onStarted = nil

        let completion = onFinished
        onFinished = nil

        DispatchQueue.main.async {
            completion?(result)
        }
    }

    // MARK: - AVCaptureFileOutputRecordingDelegate

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async { [self] in
            waitForFirstVideo(from: output, since: Date())
        }
    }

    /// Runs on `queue`. The output says it has started before the device has sent any video, so the
    /// start is only reported once the movie is actually growing. Otherwise what happens on the device
    /// in the first moments after "recording" appears would not be in the movie.
    private func waitForFirstVideo(from output: AVCaptureFileOutput, since start: Date) {
        guard self.output === output, onStarted != nil else { return }

        if output.recordedDuration.seconds > 0 {
            let started = onStarted
            onStarted = nil

            DispatchQueue.main.async {
                started?()
            }
        } else if Date().timeIntervalSince(start) > Self.firstVideoTimeout {
            noVideoArrived = true
            output.stopRecording()
        } else {
            queue.asyncAfter(deadline: .now() + 0.1) { [self] in
                waitForFirstVideo(from: output, since: start)
            }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        queue.async { [self] in
            // AVFoundation reports some normal endings, such as the device being unplugged, as errors
            // that say the movie was still finished properly.
            if noVideoArrived {
                try? FileManager.default.removeItem(at: outputFileURL)
                finish(.failure(.recordingFailed("The device didn’t send any video. Make sure it is unlocked and its screen is on.")))
            } else if let error = error as NSError?, (error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) != true {
                finish(.failure(.recordingFailed(error.localizedDescription)))
            } else {
                finish(.success(outputFileURL))
            }
        }
    }
}
