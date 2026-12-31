//
//  ControlRoomTests.swift
//  ControlRoomTests
//
//  Created by Patrick Luddy on 2/16/20.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

@testable import Control_Room
import Combine
import XCTest

class SimCtlSubCommandsTests: XCTestCase {

    func testDeleteUnavailable() throws {
        let command: SimCtl.Command = .delete(.unavailable)
        let expectation = ["simctl", "delete", "unavailable"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testBoot() throws {
        let getSimulator: (String) -> Simulator = { buildVersion in
            let runtime = Runtime(buildversion: buildVersion, identifier: "made-up", version: "version", isAvailable: true, name: "iPhone 14")
            return Simulator(name: "iPhone 14", udid: "made-up-udid", state: .shutdown, runtime: runtime, deviceType: nil, dataPath: "fake-path")
        }
        let expectedArguments = ["simctl", "boot", "made-up-udid"]

        let command160: SimCtl.Command = .boot(simulator: getSimulator("16.0"))
        XCTAssertEqual(command160.arguments, expectedArguments)
        XCTAssertEqual(command160.environmentOverrides, nil)

        let command161: SimCtl.Command = .boot(simulator: getSimulator("16.1"))
        XCTAssertEqual(command161.arguments, expectedArguments)
        XCTAssertEqual(command161.environmentOverrides, ["SIMCTL_CHILD_SIMULATOR_RUNTIME_VERSION": "16.0"])
    }

    func testRecordAVideo() throws {
        let command: SimCtl.Command = .io(deviceId: "device1", operation: .recordVideo(codec: .h264, url: "~/my-video.mov"))
        let expectation = ["simctl", "io", "device1", "recordVideo", "--codec=h264", "~/my-video.mov"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testScreenshot() throws {
        let command: SimCtl.Command = .io(deviceId: "device1", operation: .screenshot(type: .png, display: .internal, mask: .ignored, url: "~/my-image.png"))
        let expectation = ["simctl", "io", "device1", "screenshot", "--type=png", "--display=internal", "--mask=ignored", "~/my-image.png"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testlist() throws {
        let command: SimCtl.Command = .list()
        let expectation = ["simctl", "list"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testlistFilterSearchFlag() throws {
        let command: SimCtl.Command = .list(filter: .devicetypes, search: .string("search"), flags: [.json])
        let expectation = ["simctl", "list", "devicetypes", "search", "-j"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testOpenUrl() throws {
        let command: SimCtl.Command = .openURL(deviceId: "device1", url: "https://www.hackingwithswift.com")
        let expectation = ["simctl", "openurl", "device1", "https://www.hackingwithswift.com"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testAddMedia() throws {
        let command: SimCtl.Command = .addMedia(deviceId: "device1", mediaPaths: ["~/sample-1.jpg"])
        let expectation = ["simctl", "addmedia", "device1", "~/sample-1.jpg"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testDefaultsForApp() throws {
        let command: SimCtl.Command = .spawn(deviceId: "device1", pathToExecutable: "defaults read", options: [.waitForDebugger])
        let expectation = ["simctl", "spawn", "-w", "device1", "defaults read"]
        XCTAssertEqual(command.arguments, expectation)
    }
}

final class SimulatorsControllerTests: XCTestCase {
    private var previousFilterText: Any?

    override func setUp() {
        super.setUp()
        previousFilterText = UserDefaults.standard.object(forKey: "CRSidebar_FilterText")
        UserDefaults.standard.removeObject(forKey: "CRSidebar_FilterText")
    }

    override func tearDown() {
        if let previousFilterText {
            UserDefaults.standard.set(previousFilterText, forKey: "CRSidebar_FilterText")
        } else {
            UserDefaults.standard.removeObject(forKey: "CRSidebar_FilterText")
        }
        super.tearDown()
    }

    func testLoadSnapshotsRunsOffMainThreadAndPublishesOnMainThread() {
        let expected = Snapshot(id: "snap-1", creationDate: Date(timeIntervalSince1970: 1_700_000_000), size: 1024)
        let loaderCalled = expectation(description: "snapshotLoader called")
        let published = expectation(description: "snapshots published on main thread")
        var loaderWasOnMainThread: Bool?
        var publishedOnMainThread: Bool?
        var cancellables = Set<AnyCancellable>()

        let controller = SimulatorsController(
            preferences: Preferences(),
            autoLoad: false,
            snapshotLoader: { deviceID in
                if deviceID == "device-A" {
                    loaderWasOnMainThread = Thread.isMainThread
                    loaderCalled.fulfill()
                    return [expected]
                }
                return []
            },
            snapshotRefreshInterval: 60
        )

        controller.$snapshots
            .dropFirst()
            .sink { snapshots in
                if snapshots == [expected] {
                    publishedOnMainThread = Thread.isMainThread
                    published.fulfill()
                }
            }
            .store(in: &cancellables)

        controller.selectedSimulatorIDs = ["device-A"]

        wait(for: [loaderCalled, published], timeout: 2.0)
        XCTAssertEqual(loaderWasOnMainThread, false, "Snapshot loading must run off the main thread")
        XCTAssertEqual(publishedOnMainThread, true, "Snapshot updates must be published on the main thread")
        XCTAssertEqual(controller.snapshots, [expected])
    }

    func testFilterSimulatorsDoesNotReloadWhenSelectionIsUnchanged() {
        let lock = NSLock()
        var loadCount = 0
        let initialLoad = expectation(description: "initial snapshot load")
        let preferences = Preferences()
        preferences.showDefaultSimulator = true
        preferences.shouldShowOnlyActiveDevices = false

        let controller = SimulatorsController(
            preferences: preferences,
            autoLoad: false,
            snapshotLoader: { _ in
                lock.lock()
                loadCount += 1
                let count = loadCount
                lock.unlock()
                if count == 1 {
                    initialLoad.fulfill()
                }
                return []
            },
            snapshotRefreshInterval: 60
        )

        controller.loadingStatus = .success
        controller.selectedSimulatorIDs = [Simulator.default.udid]
        wait(for: [initialLoad], timeout: 2.0)

        controller.filterSimulators()
        preferences.objectDidChange.send()

        let settle = expectation(description: "allow any redundant async load to run")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            settle.fulfill()
        }
        wait(for: [settle], timeout: 2.0)

        lock.lock()
        let finalCount = loadCount
        lock.unlock()
        XCTAssertEqual(finalCount, 1, "Unchanged selection in filterSimulators() must not trigger redundant snapshot reloads")
    }

    func testSwitchingSelectionIgnoresStaleInFlightSnapshotResults() {
        let snapshotA = Snapshot(id: "snap-A", creationDate: Date(timeIntervalSince1970: 1_700_000_001), size: 100)
        let snapshotB = Snapshot(id: "snap-B", creationDate: Date(timeIntervalSince1970: 1_700_000_002), size: 200)
        let deviceAStarted = expectation(description: "device-A snapshot load started")
        let deviceBPublished = expectation(description: "device-B snapshot published")
        deviceBPublished.assertForOverFulfill = false
        let releaseDeviceA = DispatchSemaphore(value: 0)
        var deviceARanOffMainThread = false
        var publishedSnapshotIDs = [[String]]()
        var cancellables = Set<AnyCancellable>()

        let controller = SimulatorsController(
            preferences: Preferences(),
            autoLoad: false,
            snapshotLoader: { deviceID in
                if deviceID == "device-A" {
                    deviceARanOffMainThread = !Thread.isMainThread
                    deviceAStarted.fulfill()
                    if !Thread.isMainThread {
                        _ = releaseDeviceA.wait(timeout: .now() + 2.0)
                    }
                    return [snapshotA]
                }
                if deviceID == "device-B" {
                    return [snapshotB]
                }
                return []
            },
            snapshotRefreshInterval: 60
        )

        controller.$snapshots
            .dropFirst()
            .sink { snapshots in
                publishedSnapshotIDs.append(snapshots.map(\.id))
                if snapshots == [snapshotB] {
                    deviceBPublished.fulfill()
                }
            }
            .store(in: &cancellables)

        controller.selectedSimulatorIDs = ["device-A"]
        wait(for: [deviceAStarted], timeout: 2.0)
        XCTAssertTrue(deviceARanOffMainThread, "In-flight snapshot load must run off the main thread")

        controller.selectedSimulatorIDs = ["device-B"]
        releaseDeviceA.signal()

        wait(for: [deviceBPublished], timeout: 2.0)
        XCTAssertFalse(publishedSnapshotIDs.contains(["snap-A"]), "Stale snapshot results for device-A must not be published after switching to device-B")
        XCTAssertEqual(controller.snapshots, [snapshotB])
    }

    func testClearingSelectionCancelsTimerAndClearsSnapshots() {
        let snapshotA = Snapshot(id: "snap-A", creationDate: Date(timeIntervalSince1970: 1_700_000_003), size: 300)
        let initialPublished = expectation(description: "initial snapshot published")
        initialPublished.assertForOverFulfill = false
        let lock = NSLock()
        var loadCount = 0
        var cancellables = Set<AnyCancellable>()

        let controller = SimulatorsController(
            preferences: Preferences(),
            autoLoad: false,
            snapshotLoader: { _ in
                lock.lock()
                loadCount += 1
                lock.unlock()
                return [snapshotA]
            },
            snapshotRefreshInterval: 0.05
        )

        controller.$snapshots
            .dropFirst()
            .sink { snapshots in
                if snapshots == [snapshotA] {
                    initialPublished.fulfill()
                }
            }
            .store(in: &cancellables)

        controller.selectedSimulatorIDs = ["device-A"]
        wait(for: [initialPublished], timeout: 2.0)

        controller.selectedSimulatorIDs = []
        XCTAssertTrue(controller.snapshots.isEmpty, "Clearing selection must clear snapshots")

        let countAfterClear: Int = {
            let drain = expectation(description: "drain in-flight work")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                drain.fulfill()
            }
            wait(for: [drain], timeout: 2.0)
            lock.lock()
            defer { lock.unlock() }
            return loadCount
        }()

        let waitForTicks = expectation(description: "wait to verify timer is cancelled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            waitForTicks.fulfill()
        }
        wait(for: [waitForTicks], timeout: 2.0)

        lock.lock()
        let countAfterWait = loadCount
        lock.unlock()
        XCTAssertEqual(countAfterWait, countAfterClear, "Clearing selection must cancel the periodic snapshot timer")
        XCTAssertTrue(controller.snapshots.isEmpty)
    }

    func testPeriodicRefreshRunsOffMainThreadAndControllerDeallocatesCleanly() {
        let periodicRefresh = expectation(description: "periodic snapshot refresh fired")
        let lock = NSLock()
        var callCount = 0
        var mainThreadFlags = [Bool]()

        weak var weakController: SimulatorsController?

        do {
            let controller = SimulatorsController(
                preferences: Preferences(),
                autoLoad: false,
                snapshotLoader: { _ in
                    lock.lock()
                    callCount += 1
                    mainThreadFlags.append(Thread.isMainThread)
                    let currentCount = callCount
                    lock.unlock()
                    if currentCount == 2 {
                        periodicRefresh.fulfill()
                    }
                    return []
                },
                snapshotRefreshInterval: 0.05
            )
            weakController = controller
            controller.selectedSimulatorIDs = ["device-A"]
            wait(for: [periodicRefresh], timeout: 2.0)
        }

        let settle = expectation(description: "allow controller deallocation")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            settle.fulfill()
        }
        wait(for: [settle], timeout: 2.0)

        lock.lock()
        let flags = mainThreadFlags
        lock.unlock()
        XCTAssertGreaterThanOrEqual(flags.count, 2, "Expected initial load plus at least one periodic refresh")
        XCTAssertTrue(flags.allSatisfy { !$0 }, "All snapshot refreshes must run off the main thread")
        XCTAssertNil(weakController, "SimulatorsController must deallocate cleanly without a timer retain cycle")
    }
}
