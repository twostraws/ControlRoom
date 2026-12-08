//
//  FakeMonitorWorld.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

import AppKit
@testable import Control_Room
import SwiftUI
import XCTest

/// Stands in for the devices and the clock: captures and timers happen only when a test says so.
final class FakeMonitorWorld {
    var now = Date(timeIntervalSince1970: 0)

    private(set) var captures: [(id: String, destination: URL)] = []
    private(set) var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
    private var completions: [(Result<Void, DeviceCtl.Error>) -> Void] = []
    private var finishedCount = 0

    private(set) var recordingStarts: [MonitorTarget] = []
    private(set) var recordingStops: [String] = []
    private var recordingOnStarted: [String: () -> Void] = [:]
    private var recordingOnFinished: [String: (Result<URL, DeviceCtl.Error>) -> Void] = [:]

    /// The recorder reports that recording is under way.
    func recordingStarted(_ id: String) {
        recordingOnStarted[id]?()
    }

    /// The recorder reports that the recording has ended.
    func recordingFinished(_ id: String, _ result: Result<URL, DeviceCtl.Error>) {
        recordingOnFinished.removeValue(forKey: id)?(result)
    }

    var client: MonitorClient {
        MonitorClient(
            capture: { [unowned self] id, destination, completion in
                captures.append((id, destination))
                completions.append(completion)
            },
            schedule: { [unowned self] delay, work in
                scheduled.append((delay, work))
            },
            startRecording: { [unowned self] target, onStarted, onFinished in
                recordingStarts.append(target)
                recordingOnStarted[target.id] = onStarted
                recordingOnFinished[target.id] = onFinished
            },
            stopRecording: { [unowned self] id in
                recordingStops.append(id)
            }
        )
    }

    /// Completes the oldest capture still in progress by writing `contents` where the picture was asked for.
    func finishCapture(writing contents: String) {
        let index = finishedCount
        finishedCount += 1
        try? Data(contents.utf8).write(to: captures[index].destination)
        completions[index](.success(()))
    }

    /// Fails the oldest capture still in progress.
    func failCapture(_ message: String) {
        let index = finishedCount
        finishedCount += 1
        completions[index](.failure(.unknown(NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))))
    }

    /// Lets the oldest timer fire.
    func runNextScheduled() {
        guard scheduled.isEmpty == false else { return }
        scheduled.removeFirst().work()
    }
}
