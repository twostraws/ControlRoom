//
//  MonitorControllerTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

import AppKit
@testable import Control_Room
import SwiftUI
import XCTest

final class MonitorControllerTests: XCTestCase {
    private var world: FakeMonitorWorld!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var folder: URL!
    private var monitor: MonitorController!

    private let tablet = MonitorTarget(id: "00008101-000A1B2C3D4E5F01", name: "Test iPad", kind: .device)
    private let simulator = MonitorTarget(id: "11111111-2222-3333-4444-555555555555", name: "iPad Pro Worker 1", kind: .simulator)

    override func setUpWithError() throws {
        world = FakeMonitorWorld()
        suiteName = "MonitorControllerTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)

        monitor = MonitorController(client: world.client, defaults: defaults, now: { [unowned self] in world.now })
        monitor.folder = folder
        monitor.interval = 2
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func contents(of url: URL?) -> String? {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    // MARK: - Capturing

    func testMonitoringSavesAFrameUnderANameThatStaysTheSame() {
        monitor.startMonitoring(tablet)

        XCTAssertEqual(world.captures.count, 1)
        XCTAssertEqual(world.captures[0].id, tablet.id)
        XCTAssertEqual(world.captures[0].destination.deletingLastPathComponent().path, folder.path)
        XCTAssertTrue(world.captures[0].destination.lastPathComponent.hasPrefix("."), "captured under a hidden name first")

        world.now = Date(timeIntervalSince1970: 1_000)
        world.finishCapture(writing: "frame 1")

        let status = monitor.statuses[tablet.id]
        XCTAssertEqual(status?.frameURL?.lastPathComponent, "Test iPad [00008101].png")
        XCTAssertEqual(contents(of: status?.frameURL), "frame 1")
        XCTAssertEqual(status?.frameDate, Date(timeIntervalSince1970: 1_000))
        XCTAssertNil(status?.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.captures[0].destination.path), "the incoming file was moved into place")
    }

    func testTheNextFrameWaitsForTheIntervalAndReplacesTheLast() {
        monitor.startMonitoring(tablet)
        world.finishCapture(writing: "frame 1")

        XCTAssertEqual(world.captures.count, 1, "nothing more until the interval has passed")
        XCTAssertEqual(world.scheduled.map(\.delay), [2])

        world.runNextScheduled()
        XCTAssertEqual(world.captures.count, 2)

        world.finishCapture(writing: "frame 2")

        XCTAssertEqual(contents(of: monitor.statuses[tablet.id]?.frameURL), "frame 2")
        XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: folder.path), ["Test iPad [00008101].png"], "one file per screen, however many frames")
    }

    func testFailedCaptureKeepsTheLastFrameAndTriesAgainLater() {
        monitor.startMonitoring(tablet)
        world.finishCapture(writing: "frame 1")
        world.runNextScheduled()

        world.failCapture("The device is locked.")

        let status = monitor.statuses[tablet.id]
        XCTAssertEqual(status?.error, "The device is locked.")
        XCTAssertEqual(contents(of: status?.frameURL), "frame 1")
        XCTAssertEqual(world.scheduled.map(\.delay), [MonitorController.retryDelay])

        world.runNextScheduled()
        world.finishCapture(writing: "frame 2")

        XCTAssertNil(monitor.statuses[tablet.id]?.error)
        XCTAssertEqual(contents(of: monitor.statuses[tablet.id]?.frameURL), "frame 2")
    }

    func testEachScreenHasItsOwnFrame() {
        monitor.startMonitoring(tablet)
        monitor.startMonitoring(simulator)

        world.finishCapture(writing: "tablet")
        world.finishCapture(writing: "simulator")

        XCTAssertEqual(contents(of: monitor.statuses[tablet.id]?.frameURL), "tablet")
        XCTAssertEqual(contents(of: monitor.statuses[simulator.id]?.frameURL), "simulator")
        XCTAssertEqual(monitor.targets, [tablet, simulator])
    }

    // MARK: - Starting and stopping

    func testStoppingEndsTheCapturesAndDropsOneStillOnItsWay() {
        monitor.startMonitoring(tablet)

        monitor.stopMonitoring(tablet.id)
        world.finishCapture(writing: "late frame")

        XCTAssertTrue(monitor.targets.isEmpty)
        XCTAssertNil(monitor.statuses[tablet.id])
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [], "the late picture is thrown away")
        XCTAssertTrue(world.scheduled.isEmpty)
    }

    func testAScheduledCaptureDoesNotRunAfterStopping() {
        monitor.startMonitoring(tablet)
        world.finishCapture(writing: "frame 1")

        monitor.stopMonitoring(tablet.id)
        world.runNextScheduled()

        XCTAssertEqual(world.captures.count, 1)
    }

    func testMonitoringAgainAfterStoppingStartsOneLoopOnly() {
        monitor.startMonitoring(tablet)
        world.finishCapture(writing: "frame 1")
        monitor.stopMonitoring(tablet.id)

        monitor.startMonitoring(tablet)
        world.runNextScheduled()

        XCTAssertEqual(world.captures.count, 2, "the old loop's timer is ignored; only the new loop captures")
    }

    func testStartingTwiceAndToggling() {
        monitor.startMonitoring(tablet)
        monitor.startMonitoring(tablet)

        XCTAssertEqual(monitor.targets.count, 1)
        XCTAssertEqual(world.captures.count, 1)
        XCTAssertTrue(monitor.isMonitoring(tablet.id))

        monitor.toggle(tablet)
        XCTAssertFalse(monitor.isMonitoring(tablet.id))

        monitor.toggle(tablet)
        XCTAssertTrue(monitor.isMonitoring(tablet.id))
    }

    func testStopAll() {
        monitor.startMonitoring(tablet)
        monitor.startMonitoring(simulator)

        monitor.stopAll()

        XCTAssertTrue(monitor.targets.isEmpty)
        XCTAssertTrue(monitor.statuses.isEmpty)
    }

    // MARK: - Recording

    func testRecordingAMonitoredScreenFromStartToSavedMovie() {
        let movie = folder.appendingPathComponent("ControlRoom-Test iPad-2026-12-08-14-05-09.mov")
        monitor.startMonitoring(tablet)

        monitor.startRecording(tablet.id)
        XCTAssertEqual(world.recordingStarts, [tablet])
        XCTAssertEqual(monitor.recordings[tablet.id], .starting)

        world.recordingStarted(tablet.id)
        XCTAssertEqual(monitor.recordings[tablet.id], .recording)

        monitor.stopRecording(tablet.id)
        XCTAssertEqual(monitor.recordings[tablet.id], .stopping)
        XCTAssertEqual(world.recordingStops, [tablet.id])

        world.recordingFinished(tablet.id, .success(movie))
        XCTAssertNil(monitor.recordings[tablet.id])
        XCTAssertEqual(monitor.recordingNotes[tablet.id], .init(text: "Saved ControlRoom-Test iPad-2026-12-08-14-05-09.mov", url: movie))
    }

    func testScreensRecordIndependently() {
        monitor.startMonitoring(tablet)
        monitor.startMonitoring(simulator)

        monitor.toggleRecording(tablet.id)
        monitor.toggleRecording(simulator.id)
        world.recordingStarted(tablet.id)
        world.recordingStarted(simulator.id)

        monitor.toggleRecording(tablet.id)

        XCTAssertEqual(monitor.recordings[tablet.id], .stopping)
        XCTAssertEqual(monitor.recordings[simulator.id], .recording)
        XCTAssertEqual(world.recordingStops, [tablet.id])
    }

    func testOnlyAMonitoredScreenRecordsAndOnlyOnceAtATime() {
        monitor.startRecording(tablet.id)
        XCTAssertTrue(world.recordingStarts.isEmpty, "not monitored")

        monitor.startMonitoring(tablet)
        monitor.startRecording(tablet.id)
        monitor.startRecording(tablet.id)
        XCTAssertEqual(world.recordingStarts.count, 1)
    }

    func testFailedRecordingSaysWhyAndStoppingEarlyDoesNot() {
        monitor.startMonitoring(tablet)

        monitor.startRecording(tablet.id)
        world.recordingFinished(tablet.id, .failure(.unknown(DeviceScreenRecorder.Failure.cameraAccessDenied)))
        XCTAssertEqual(monitor.recordingNotes[tablet.id]?.text.hasPrefix("Couldn’t record: Control Room isn’t allowed to use the camera"), true)
        XCTAssertNil(monitor.recordingNotes[tablet.id]?.url)

        monitor.startRecording(tablet.id)
        XCTAssertNil(monitor.recordingNotes[tablet.id], "a new recording clears the old note")
        monitor.stopRecording(tablet.id)
        world.recordingStarted(tablet.id)
        XCTAssertEqual(monitor.recordings[tablet.id], .stopping, "a late start doesn't undo the stop")
        world.recordingFinished(tablet.id, .failure(.cancelled))
        XCTAssertNil(monitor.recordings[tablet.id])
        XCTAssertNil(monitor.recordingNotes[tablet.id])
    }

    func testStoppingMonitoringEndsItsRecording() {
        monitor.startMonitoring(tablet)
        monitor.startRecording(tablet.id)
        world.recordingStarted(tablet.id)

        monitor.stopMonitoring(tablet.id)
        XCTAssertEqual(world.recordingStops, [tablet.id])

        world.recordingFinished(tablet.id, .success(folder.appendingPathComponent("movie.mov")))
        XCTAssertNil(monitor.recordings[tablet.id])
        XCTAssertNil(monitor.recordingNotes[tablet.id], "no note for a screen that is no longer on the wall")
    }

    func testRecordingFileNamesNameTheScreenAndItsKind() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 14, minute: 5, second: 9))!

        XCTAssertEqual(MonitorRecorders.fileName(for: tablet, at: date), "ControlRoom-Test iPad-2026-12-08-14-05-09.mov")
        XCTAssertEqual(MonitorRecorders.fileName(for: simulator, at: date), "ControlRoom-iPad Pro Worker 1-2026-12-08-14-05-09.mp4")
        XCTAssertEqual(MonitorRecorders.fileName(for: MonitorTarget(id: "X", name: "QA/iPad: 3", kind: .device), at: date), "ControlRoom-QA-iPad- 3-2026-12-08-14-05-09.mov")
    }
}

extension MonitorControllerTests {
    // MARK: - Settings

    func testFolderAndIntervalAreRemembered() {
        monitor.interval = 10

        let relaunched = MonitorController(client: world.client, defaults: defaults)

        XCTAssertEqual(relaunched.folder.path, folder.path)
        XCTAssertEqual(relaunched.interval, 10)
    }

    func testDefaultsWhenNothingWasChosen() {
        let fresh = MonitorController(client: world.client, defaults: UserDefaults(suiteName: suiteName + "-fresh")!)

        XCTAssertEqual(fresh.folder.lastPathComponent, "Control Room Monitor")
        XCTAssertEqual(fresh.interval, 2)
    }

    func testChangingTheFolderSendsLaterFramesThere() throws {
        monitor.startMonitoring(tablet)
        world.finishCapture(writing: "frame 1")

        let elsewhere = folder.appendingPathComponent("elsewhere", isDirectory: true)
        monitor.folder = elsewhere
        world.runNextScheduled()
        world.finishCapture(writing: "frame 2")

        XCTAssertEqual(monitor.statuses[tablet.id]?.frameURL?.deletingLastPathComponent().path, elsewhere.path)
        XCTAssertEqual(contents(of: monitor.statuses[tablet.id]?.frameURL), "frame 2")
    }

    func testChangingTheIntervalAppliesFromTheNextFrame() {
        monitor.startMonitoring(tablet)
        monitor.interval = 30

        world.finishCapture(writing: "frame 1")

        XCTAssertEqual(world.scheduled.map(\.delay), [30])
    }

    // MARK: - Names and captions

    func testFileNamesAreSafeAndTellSameNamedScreensApart() {
        XCTAssertEqual(MonitorController.fileName(for: MonitorTarget(id: "ABCDEF12-3456", name: "QA/iPad: 3", kind: .device)), "QA-iPad- 3 [ABCDEF12].png")
        XCTAssertEqual(MonitorController.fileName(for: MonitorTarget(id: "ABCDEF12-3456", name: "  ", kind: .device)), "Screen [ABCDEF12].png")
        XCTAssertNotEqual(
            MonitorController.fileName(for: MonitorTarget(id: "AAAAAAAA-1", name: "iPad", kind: .device)),
            MonitorController.fileName(for: MonitorTarget(id: "BBBBBBBB-2", name: "iPad", kind: .device))
        )
    }

    // MARK: - Health

    func testHealthFollowsTheAgeOfTheLatestPicture() {
        let now = Date(timeIntervalSince1970: 10_000)
        func health(secondsOld: TimeInterval) -> MonitorController.Health {
            MonitorController.health(of: .init(startedDate: now.addingTimeInterval(-600), frameDate: now.addingTimeInterval(-secondsOld)), now: now, interval: 2)
        }

        XCTAssertEqual(health(secondsOld: 0), .live)
        XCTAssertEqual(health(secondsOld: 5), .live)
        XCTAssertEqual(health(secondsOld: 6), .stale)
        XCTAssertEqual(health(secondsOld: 15), .stale)
        XCTAssertEqual(health(secondsOld: 16), .disconnected)
    }

    func testAScreenWithNoPictureYetIsStaleThenDisconnected() {
        let now = Date(timeIntervalSince1970: 10_000)
        func health(monitoredFor seconds: TimeInterval) -> MonitorController.Health {
            MonitorController.health(of: .init(startedDate: now.addingTimeInterval(-seconds)), now: now, interval: 2)
        }

        XCTAssertEqual(health(monitoredFor: 1), .stale, "never green before the first picture")
        XCTAssertEqual(health(monitoredFor: 15), .stale)
        XCTAssertEqual(health(monitoredFor: 16), .disconnected)
    }

    func testSlowerRefreshAllowsOlderPictures() {
        let now = Date(timeIntervalSince1970: 10_000)
        let twentySecondsOld = MonitorController.Status(startedDate: now.addingTimeInterval(-600), frameDate: now.addingTimeInterval(-20))

        XCTAssertEqual(MonitorController.health(of: twentySecondsOld, now: now, interval: 2), .disconnected)
        XCTAssertEqual(MonitorController.health(of: twentySecondsOld, now: now, interval: 30), .live, "at one picture every 30 seconds, 20 seconds old is expected")
        XCTAssertEqual(MonitorController.liveLimit(interval: 30), 33)
        XCTAssertEqual(MonitorController.disconnectedLimit(interval: 30), 99)
    }

    func testMonitoringRecordsWhenItBegan() {
        world.now = Date(timeIntervalSince1970: 500)
        monitor.startMonitoring(tablet)
        XCTAssertEqual(monitor.statuses[tablet.id]?.startedDate, Date(timeIntervalSince1970: 500))

        world.now = Date(timeIntervalSince1970: 503)
        world.finishCapture(writing: "frame 1")

        XCTAssertEqual(monitor.statuses[tablet.id]?.startedDate, Date(timeIntervalSince1970: 500), "kept when a picture arrives")
        XCTAssertEqual(monitor.statuses[tablet.id]?.frameDate, Date(timeIntervalSince1970: 503))
    }

    func testDotColorsAndTooltips() {
        XCTAssertEqual(MonitorTile.color(for: .live), .green)
        XCTAssertEqual(MonitorTile.color(for: .stale), .yellow)
        XCTAssertEqual(MonitorTile.color(for: .disconnected), .red)
        XCTAssertEqual(MonitorTile.explanation(for: .disconnected, error: "The device is locked."), "Disconnected: no picture for a while. Last error: The device is locked.")
        XCTAssertEqual(MonitorTile.explanation(for: .live, error: nil), "Live. Double-click to open in Device Hub.")
    }

    func testThumbnailIsScaledDownAndRejectsNonImages() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pictureURL = folder.appendingPathComponent("big.png")
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 1000, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: pictureURL)

        let thumbnail = try XCTUnwrap(MonitorController.thumbnail(at: pictureURL, maxPixelSize: 900))
        XCTAssertEqual(thumbnail.size.width, 900)
        XCTAssertEqual(thumbnail.size.height, 450)

        let textURL = folder.appendingPathComponent("not-a-picture.png")
        try Data("hello".utf8).write(to: textURL)
        XCTAssertNil(MonitorController.thumbnail(at: textURL))
    }
}
