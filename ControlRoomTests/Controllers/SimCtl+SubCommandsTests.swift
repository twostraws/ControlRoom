//
//  ControlRoomTests.swift
//  ControlRoomTests
//
//  Created by Patrick Luddy on 2/16/20.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

@testable import Control_Room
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

    func testLocationList() throws {
        let command: SimCtl.Command = .locationList(deviceId: "device1")
        let expectation = ["simctl", "location", "device1", "list"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testLocationClear() throws {
        let command: SimCtl.Command = .locationClear(deviceId: "device1")
        let expectation = ["simctl", "location", "device1", "clear"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testLocationRun() throws {
        let command: SimCtl.Command = .locationRun(deviceId: "device1", scenario: "City Bicycle Ride")
        let expectation = ["simctl", "location", "device1", "run", "City Bicycle Ride"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testLocationStart() throws {
        let segment = GPXRoute.Segment(waypoints: [.init(latitude: 37.5, longitude: -122.25), .init(latitude: 40.5, longitude: -73.75)], speed: 20)
        let command: SimCtl.Command = .locationStart(deviceId: "device1", segment: segment)
        let expectation = ["simctl", "location", "device1", "start", "--speed=20.0", "37.5,-122.25", "40.5,-73.75"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testLocationStartWithDistance() throws {
        let segment = GPXRoute.Segment(waypoints: [.init(latitude: 1, longitude: 2), .init(latitude: 3, longitude: 4), .init(latitude: 5, longitude: 6)], speed: 260)
        let command: SimCtl.Command = .locationStart(deviceId: "device1", segment: segment, update: .distance(1000))
        let expectation = ["simctl", "location", "device1", "start", "--speed=260.0", "--distance=1000.0", "1.0,2.0", "3.0,4.0", "5.0,6.0"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testLocationStartWithInterval() throws {
        let segment = GPXRoute.Segment(waypoints: [.init(latitude: 1, longitude: 2), .init(latitude: 3, longitude: 4)], speed: 7.5)
        let command: SimCtl.Command = .locationStart(deviceId: "device1", segment: segment, update: .interval(0.5))
        let expectation = ["simctl", "location", "device1", "start", "--speed=7.5", "--interval=0.5", "1.0,2.0", "3.0,4.0"]
        XCTAssertEqual(command.arguments, expectation)
    }

    func testParseLocationScenarios() throws {
        let output = """
        Name                 Description
        ========================================================
        City Run             City Run
        City Bicycle Ride    City Bicycle Ride
        Freeway Drive        Freeway Drive
        Apple                Apple

        """
        XCTAssertEqual(SimCtl.parseLocationScenarios(output), ["City Run", "City Bicycle Ride", "Freeway Drive", "Apple"])
    }

    func testParseLocationScenariosWithUnexpectedOutput() throws {
        XCTAssertEqual(SimCtl.parseLocationScenarios(""), [])
        XCTAssertEqual(SimCtl.parseLocationScenarios("Invalid device: device1"), [])
    }
}
