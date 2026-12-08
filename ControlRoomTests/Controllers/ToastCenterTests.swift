//
//  ToastCenterTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

import AppKit
@testable import Control_Room
import SwiftUI
import XCTest

final class ToastCenterTests: XCTestCase {
    /// A pasteboard of its own, so these tests never touch the real clipboard.
    private var pasteboard: NSPasteboard!
    private var timers: [() -> Void] = []
    private var toasts: ToastCenter!

    override func setUp() {
        pasteboard = NSPasteboard.withUniqueName()
        timers = []
        toasts = ToastCenter(pasteboard: pasteboard) { [unowned self] _, work in
            timers.append(work)
        }
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
    }

    func testCopyPutsTheValueOnTheClipboardAndSaysSo() {
        toasts.copy("00008101-000A1B2C3D4E5F01", named: "UDID")

        XCTAssertEqual(pasteboard.string(forType: .string), "00008101-000A1B2C3D4E5F01")
        XCTAssertEqual(toasts.message, "Copied UDID")
    }

    func testCopyReplacesWhatWasOnTheClipboard() {
        toasts.copy("first", named: "Name")
        toasts.copy("second", named: "Device ID")

        XCTAssertEqual(pasteboard.string(forType: .string), "second")
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        XCTAssertEqual(toasts.message, "Copied Device ID")
    }

    func testTheToastGoesAwayOnItsOwn() {
        toasts.show("Copied Name")
        XCTAssertEqual(toasts.message, "Copied Name")

        timers.removeFirst()()

        XCTAssertNil(toasts.message)
    }

    func testAnEarlierToastsTimerLeavesALaterToastUp() {
        toasts.show("Copied Name")
        toasts.show("Copied UDID")

        timers.removeFirst()()
        XCTAssertEqual(toasts.message, "Copied UDID", "only the latest toast's timer takes it down")

        timers.removeFirst()()
        XCTAssertNil(toasts.message)
    }

    // MARK: - Simulator list rows

    func testSimulatorRowsDescribeTheOSAndState() {
        let runtime = SimCtl.Runtime(buildversion: "23D8133", identifier: "com.apple.CoreSimulator.SimRuntime.iOS-26-3", version: "26.3.1", isAvailable: true, name: "iOS 26.3")

        let booted = Simulator(name: "iPad Pro", udid: "A", state: .booted, runtime: runtime, deviceType: nil, dataPath: "")
        XCTAssertEqual(booted.sidebarSubtitle, "iOS 26.3 • Booted")
        XCTAssertEqual(booted.state.statusColor, .green)

        let shutdown = Simulator(name: "iPad Pro", udid: "B", state: .shutdown, runtime: runtime, deviceType: nil, dataPath: "")
        XCTAssertEqual(shutdown.sidebarSubtitle, "iOS 26.3 • Shutdown")
        XCTAssertEqual(shutdown.state.statusColor, .gray)

        let booting = Simulator(name: "iPad Pro", udid: "C", state: .booting, runtime: nil, deviceType: nil, dataPath: "")
        XCTAssertEqual(booting.sidebarSubtitle, "Booting")
        XCTAssertEqual(booting.state.statusColor, .yellow)

        let unknown = Simulator(name: "iPad Pro", udid: "D", state: .unknown, runtime: nil, deviceType: nil, dataPath: "")
        XCTAssertEqual(unknown.sidebarSubtitle, "")
    }

    func testSimulatorRowsUseTheIconForTheirKind() {
        XCTAssertEqual(SimCtl.DeviceFamily.iPad.symbolName, "ipad")
        XCTAssertEqual(SimCtl.DeviceFamily.iPhone.symbolName, "iphone")
        XCTAssertEqual(SimCtl.DeviceFamily.tv.symbolName, "appletv")
        XCTAssertEqual(SimCtl.DeviceFamily.watch.symbolName, "applewatch")
        XCTAssertEqual(SimCtl.DeviceFamily.visionPro.symbolName, "visionpro")
    }
}
