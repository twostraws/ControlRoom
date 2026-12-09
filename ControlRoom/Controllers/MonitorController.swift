//
//  MonitorController.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit
import Foundation
import ImageIO

/// A screen that can be monitored: a physical device or a booted simulator.
struct MonitorTarget: Identifiable, Hashable {
    enum Kind: String {
        case device
        case simulator

        var displayName: String {
            switch self {
            case .device: return "Device"
            case .simulator: return "Simulator"
            }
        }
    }

    /// The UDID, which both devicectl and Device Hub accept for devices and simulators alike.
    let id: String
    let name: String
    let kind: Kind
}

extension MonitorTarget {
    init(device: DeviceCtl.Device) {
        self.init(id: device.udid, name: device.name, kind: .device)
    }

    init(simulator: Simulator) {
        self.init(id: simulator.udid, name: simulator.name, kind: .simulator)
    }
}

/// What monitoring needs from the outside world. The live version uses devicectl and real time; tests supply fakes.
struct MonitorClient {
    /// Saves a picture of the target's screen to `destination`. The completion must be called on the main thread.
    var capture: (_ targetID: String, _ destination: URL, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    /// Runs `work` on the main thread after `delay` seconds.
    var schedule: (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void
    /// Starts recording the target's screen to a movie. `onStarted` is called once recording is under way,
    /// and `onFinished` exactly once when it ends: with the movie, with why there isn't one, or with a
    /// cancellation if it was stopped before it began. Both on the main thread.
    var startRecording: (_ target: MonitorTarget, _ onStarted: @escaping () -> Void, _ onFinished: @escaping (Result<URL, DeviceCtl.Error>) -> Void) -> Void
    /// Ends the recording of a target, which then reports through its `onFinished`.
    var stopRecording: (_ targetID: String) -> Void
}

extension MonitorClient {
    static let live: MonitorClient = {
        let recorders = MonitorRecorders()

        return MonitorClient(
            capture: { targetID, destination, completion in
                DeviceCtl.takeScreenshot(targetID, to: destination) { result in
                    DispatchQueue.main.async { completion(result.map { _ in () }) }
                }
            },
            schedule: { delay, work in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            },
            startRecording: recorders.start,
            stopRecording: recorders.stop
        )
    }()
}

/// Keeps a folder of up-to-date screen pictures, one per monitored device or simulator.
///
/// Each monitored screen is captured again and again: a new capture starts `interval` seconds after
/// the last one finished, so a slow device is never asked for two pictures at once. Every picture
/// replaces the last one for that screen, under a name that doesn't change, so the folder always
/// holds the latest frame of everything being monitored and other tools can read it from there.
final class MonitorController: ObservableObject {
    /// How recently a monitored screen last sent a picture.
    enum Health: Equatable {
        /// A picture arrived within the last few seconds.
        case live
        /// No picture for a little while: slow, busy, or just started.
        case stale
        /// No picture for long enough that the screen is taken to be gone.
        case disconnected
    }

    /// What is known about one monitored screen.
    struct Status {
        /// When monitoring began, for judging a screen that has not sent a picture yet.
        var startedDate: Date?
        /// Where the latest picture is, and when it was taken.
        var frameURL: URL?
        var frameDate: Date?
        /// The latest picture, scaled down for showing in the grid.
        var image: NSImage?
        /// Why the last capture failed, if it did. The previous picture stays.
        var error: String?
    }

    /// Where a screen recording started from the Monitor view stands.
    enum RecordingState: Equatable {
        /// Asked to record; waiting for it to get going.
        case starting
        case recording
        /// Asked to stop; waiting for the movie to be saved.
        case stopping
    }

    /// What the last recording of a screen came to.
    struct RecordingNote: Equatable {
        let text: String
        /// The saved movie, when there is one.
        let url: URL?
    }

    /// The refresh intervals offered, in seconds.
    static let intervals: [TimeInterval] = [1, 2, 5, 10, 30]
    /// After a failed capture, wait at least this long before trying again.
    static let retryDelay: TimeInterval = 5

    private static let folderKey = "CRMonitor_Folder"
    private static let intervalKey = "CRMonitor_Interval"

    /// Everything being monitored, in the order it was added.
    @Published private(set) var targets: [MonitorTarget] = []
    @Published private(set) var statuses: [MonitorTarget.ID: Status] = [:]
    /// The screens being recorded. A screen that isn't here is not recording.
    @Published private(set) var recordings: [MonitorTarget.ID: RecordingState] = [:]
    /// How the last recording of each screen ended.
    @Published private(set) var recordingNotes: [MonitorTarget.ID: RecordingNote] = [:]

    /// Where the pictures are saved.
    @Published var folder: URL {
        didSet { defaults.set(folder.path, forKey: Self.folderKey) }
    }

    /// How long to wait after one picture before taking the next of the same screen.
    @Published var interval: TimeInterval {
        didSet { defaults.set(interval, forKey: Self.intervalKey) }
    }

    private let client: MonitorClient
    private let defaults: UserDefaults
    private let now: () -> Date
    /// Bumped when a screen stops being monitored, so a capture still on its way for it is dropped.
    private var generations: [MonitorTarget.ID: Int] = [:]

    init(client: MonitorClient = .live, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.defaults = defaults
        self.now = now

        if let path = defaults.string(forKey: Self.folderKey), path.isNotEmpty {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = Self.defaultFolder
        }

        let storedInterval = defaults.double(forKey: Self.intervalKey)
        interval = storedInterval > 0 ? storedInterval : 2
    }

    /// `Pictures/Control Room Monitor` in the user's home folder.
    static var defaultFolder: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        return pictures.appendingPathComponent("Control Room Monitor", isDirectory: true)
    }

    // MARK: - Choosing what to monitor

    func isMonitoring(_ id: MonitorTarget.ID) -> Bool {
        targets.contains { $0.id == id }
    }

    func startMonitoring(_ target: MonitorTarget) {
        guard isMonitoring(target.id) == false else { return }

        targets.append(target)
        statuses[target.id] = Status(startedDate: now())
        generations[target.id, default: 0] += 1
        capture(target.id)
    }

    func stopMonitoring(_ id: MonitorTarget.ID) {
        // A recording in progress is ended and saved rather than left running unseen.
        stopRecording(id)
        recordingNotes[id] = nil

        targets.removeAll { $0.id == id }
        statuses[id] = nil
        generations[id, default: 0] += 1
    }

    func toggle(_ target: MonitorTarget) {
        if isMonitoring(target.id) {
            stopMonitoring(target.id)
        } else {
            startMonitoring(target)
        }
    }

    func stopAll() {
        targets.map(\.id).forEach(stopMonitoring)
    }

    // MARK: - Recording

    /// Starts recording a monitored screen to a movie in the captures folder.
    func startRecording(_ id: MonitorTarget.ID) {
        guard recordings[id] == nil, let target = targets.first(where: { $0.id == id }) else { return }

        recordings[id] = .starting
        recordingNotes[id] = nil

        client.startRecording(target, { [weak self] in
            // A stop that arrived while starting wins.
            guard let self, self.recordings[id] == .starting else { return }
            self.recordings[id] = .recording
        }, { [weak self] result in
            guard let self else { return }

            self.recordings[id] = nil

            // The note belongs on the tile; a screen that is no longer monitored has none.
            guard self.isMonitoring(id) else { return }

            switch result {
            case .success(let url):
                self.recordingNotes[id] = RecordingNote(text: "Saved \(url.lastPathComponent)", url: url)
            case .failure(let error):
                // Stopping before anything was recorded is not worth a message.
                if error.isCancellation == false {
                    self.recordingNotes[id] = RecordingNote(text: "Couldn’t record: \(error.displayMessage)", url: nil)
                }
            }
        })
    }

    /// Ends a recording, or abandons one that hasn't begun yet. The movie is noted once it is saved.
    func stopRecording(_ id: MonitorTarget.ID) {
        switch recordings[id] {
        case .starting?, .recording?:
            recordings[id] = .stopping
            client.stopRecording(id)
        case .stopping?, nil:
            break
        }
    }

    func toggleRecording(_ id: MonitorTarget.ID) {
        if recordings[id] == nil {
            startRecording(id)
        } else {
            stopRecording(id)
        }
    }

    // MARK: - Health

    /// How old the latest picture may be and still count as live: 5 seconds, or longer when pictures are taken less often.
    static func liveLimit(interval: TimeInterval) -> TimeInterval {
        max(5, interval + 3)
    }

    /// How long a screen may go without a picture before it counts as disconnected: 15 seconds, or longer when pictures are taken less often.
    static func disconnectedLimit(interval: TimeInterval) -> TimeInterval {
        max(15, liveLimit(interval: interval) * 3)
    }

    /// Judges a screen by the age of its latest picture, or by how long it has been monitored if it has none yet.
    static func health(of status: Status, now: Date, interval: TimeInterval) -> Health {
        if let frameDate = status.frameDate, now.timeIntervalSince(frameDate) <= liveLimit(interval: interval) {
            return .live
        }

        guard let lastSign = status.frameDate ?? status.startedDate else { return .stale }

        return now.timeIntervalSince(lastSign) <= disconnectedLimit(interval: interval) ? .stale : .disconnected
    }

    // MARK: - Capturing

    /// The name of the file a target's pictures are saved under. It stays the same from one picture to
    /// the next, and the start of the UDID keeps two screens with the same name apart.
    static func fileName(for target: MonitorTarget) -> String {
        let unsafe = CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)
        let name = target.name.components(separatedBy: unsafe).joined(separator: "-").trimmingCharacters(in: .whitespaces)

        return "\(name.isEmpty ? "Screen" : name) [\(target.id.prefix(8))].png"
    }

    private func capture(_ id: MonitorTarget.ID) {
        guard let target = targets.first(where: { $0.id == id }) else { return }

        let generation = generations[id]
        let folder = self.folder
        let frameURL = folder.appendingPathComponent(Self.fileName(for: target))
        // Captured under another name first, so a reader never sees a half-written picture.
        let incomingURL = folder.appendingPathComponent(".\(target.id).incoming.png")

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            statuses[id]?.error = "Couldn’t use the folder: \(error.localizedDescription)"
            scheduleNextCapture(of: id, generation: generation, after: max(interval, Self.retryDelay))
            return
        }

        client.capture(id, incomingURL) { [weak self] result in
            guard let self else { return }

            guard self.generations[id] == generation else {
                // No longer monitored: throw the picture away.
                try? FileManager.default.removeItem(at: incomingURL)
                return
            }

            var succeeded = false

            switch result {
            case .success:
                do {
                    try? FileManager.default.removeItem(at: frameURL)
                    try FileManager.default.moveItem(at: incomingURL, to: frameURL)
                    self.statuses[id] = Status(startedDate: self.statuses[id]?.startedDate, frameURL: frameURL, frameDate: self.now(), image: Self.thumbnail(at: frameURL), error: nil)
                    succeeded = true
                } catch {
                    self.statuses[id]?.error = "Couldn’t save the picture: \(error.localizedDescription)"
                }
            case .failure(let error):
                try? FileManager.default.removeItem(at: incomingURL)
                self.statuses[id]?.error = error.displayMessage
            }

            self.scheduleNextCapture(of: id, generation: generation, after: succeeded ? self.interval : max(self.interval, Self.retryDelay))
        }
    }

    private func scheduleNextCapture(of id: MonitorTarget.ID, generation: Int?, after delay: TimeInterval) {
        client.schedule(delay) { [weak self] in
            guard let self, self.generations[id] == generation else { return }
            self.capture(id)
        }
    }

    /// The picture at `url` scaled to fit the grid. Full-size device screenshots are several megapixels each.
    static func thumbnail(at url: URL, maxPixelSize: Int = 900) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            return nil
        }

        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
