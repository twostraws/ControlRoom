//
//  DeviceLocationSimulatorTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

import CoreLocation
@testable import Control_Room
import XCTest

final class DeviceLocationSimulatorTests: XCTestCase {
    private var device: FakeLocationDevice!
    private var simulator: DeviceLocationSimulator!
    private let airport = CLLocationCoordinate2D(latitude: 51.47, longitude: -0.4543)

    override func setUp() {
        device = FakeLocationDevice()
        simulator = DeviceLocationSimulator(client: device.client)
    }

    override func tearDown() {
        // Ends the refresh timer.
        simulator = nil
    }

    private func failure(_ message: String) -> DeviceCtl.Error {
        .unknown(NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
    }

    func testActivateSendsThePositionAndSaysSo() {
        simulator.activate(airport)

        XCTAssertEqual(device.sent.count, 1)
        XCTAssertEqual(device.sent[0].latitude, 51.47)
        XCTAssertEqual(device.sent[0].longitude, -0.4543)
        XCTAssertTrue(simulator.isActive)
        XCTAssertEqual(simulator.status, "The device is reporting 51.47000, -0.45430. It is re-sent every second so apps keep treating it as current.")
    }

    func testRefreshSendsAPositionThatIsNewButEffectivelyTheSame() {
        simulator.activate(airport)

        simulator.refresh()
        simulator.refresh()

        XCTAssertEqual(device.sent.count, 3)

        for refreshed in device.sent.dropFirst() {
            // iOS only issues a new fix when the position changes, so it must differ…
            XCTAssertNotEqual(refreshed.latitude, airport.latitude)
            // …but by no more than about 10 cm.
            XCTAssertEqual(refreshed.latitude, airport.latitude, accuracy: DeviceLocationSimulator.refreshNudge)
            XCTAssertEqual(refreshed.longitude, airport.longitude, accuracy: DeviceLocationSimulator.refreshNudge)
        }
    }

    func testRefreshesStayAroundTheChosenPositionRatherThanDrifting() {
        simulator.activate(airport)

        for _ in 0..<200 {
            simulator.refresh()
        }

        XCTAssertEqual(device.sent.last!.latitude, airport.latitude, accuracy: DeviceLocationSimulator.refreshNudge)
        XCTAssertEqual(device.sent.last!.longitude, airport.longitude, accuracy: DeviceLocationSimulator.refreshNudge)
    }

    func testNothingIsSentBeforeActivate() {
        simulator.refresh()

        XCTAssertTrue(device.sent.isEmpty)
        XCTAssertFalse(simulator.isActive)
    }

    func testRefreshWaitsForASendThatIsStillRunning() {
        device.holdsSends = true
        simulator.activate(airport)

        simulator.refresh()
        simulator.refresh()

        XCTAssertEqual(device.sent.count, 1, "refreshes don't pile up behind a slow device")

        device.finishSend(.success(()))
        simulator.refresh()

        XCTAssertEqual(device.sent.count, 2)
    }

    func testActivatingSomewhereElseMovesTheRefreshesToo() {
        let elsewhere = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        simulator.activate(airport)

        simulator.activate(elsewhere)
        simulator.refresh()

        XCTAssertEqual(device.sent.last!.latitude, elsewhere.latitude, accuracy: DeviceLocationSimulator.refreshNudge)
        XCTAssertEqual(simulator.status, "The device is reporting 35.67620, 139.65030. It is re-sent every second so apps keep treating it as current.")
    }

    func testStopClearsTheSimulationAndEndsTheRefreshes() {
        simulator.activate(airport)

        simulator.stop()
        simulator.refresh()

        XCTAssertEqual(device.clearCount, 1)
        XCTAssertEqual(device.sent.count, 1)
        XCTAssertFalse(simulator.isActive)
        XCTAssertEqual(simulator.status, "The device is reporting its real location again.")
    }

    func testAFailedSendIsReportedAndRetried() {
        device.sendFailure = failure("The device is locked.")
        simulator.activate(airport)

        XCTAssertEqual(simulator.status, "Couldn’t change the location: The device is locked.")
        XCTAssertTrue(simulator.isActive)

        device.sendFailure = nil
        simulator.refresh()

        XCTAssertEqual(simulator.status, "The device is reporting 51.47000, -0.45430. It is re-sent every second so apps keep treating it as current.")
    }

    func testRefreshingGivesUpAfterRepeatedFailures() {
        device.sendFailure = failure("The device must be paired before it can be connected.")
        simulator.activate(airport)

        for _ in 0..<10 {
            simulator.refresh()
        }

        XCTAssertEqual(device.sent.count, DeviceLocationSimulator.failureLimit)
        XCTAssertFalse(simulator.isActive)
        XCTAssertEqual(simulator.status, "Stopped re-sending the location after repeated failures: The device must be paired before it can be connected.")
    }

    func testTheTimerRefreshesOnItsOwn() {
        simulator.activate(airport)

        RunLoop.current.run(until: Date().addingTimeInterval(2.4))

        XCTAssertGreaterThanOrEqual(device.sent.count, 3, "the first send plus a refresh each second")
    }
}

/// An in-memory stand-in for a device's location simulation.
private final class FakeLocationDevice {
    var sendFailure: DeviceCtl.Error?
    var holdsSends = false

    private(set) var sent: [CLLocationCoordinate2D] = []
    private(set) var clearCount = 0

    private var heldSend: ((Result<Void, DeviceCtl.Error>) -> Void)?

    var client: DeviceLocationClient {
        DeviceLocationClient(
            setLocation: { [unowned self] coordinate, completion in
                sent.append(coordinate)

                if holdsSends {
                    heldSend = completion
                } else {
                    completion(sendFailure.map { .failure($0) } ?? .success(()))
                }
            },
            clearLocation: { [unowned self] completion in
                clearCount += 1
                completion(.success(()))
            }
        )
    }

    func finishSend(_ result: Result<Void, DeviceCtl.Error>) {
        heldSend?(result)
        heldSend = nil
    }
}
