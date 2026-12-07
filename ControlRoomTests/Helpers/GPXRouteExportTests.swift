//
//  GPXRouteExportTests.swift
//  ControlRoomTests
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

@testable import Control_Room
import XCTest

class GPXRouteExportTests: XCTestCase {

    func testExportRoundTrip() throws {
        let route = GPXRoute(name: "Commute", waypoints: [
            .init(latitude: 37.3318, longitude: -122.0312),
            .init(latitude: 37.3328, longitude: -122.0312),
            .init(latitude: 37.3338, longitude: -122.0322)
        ], speeds: [5, 30])

        let imported = try GPXRoute(data: route.gpxData(), fallbackName: "Fallback")

        XCTAssertEqual(imported.name, "Commute")
        XCTAssertEqual(imported.waypoints, route.waypoints)
        XCTAssertEqual(imported.speeds.count, 2)
        XCTAssertEqual(imported.speeds[0], 5, accuracy: 0.05)
        XCTAssertEqual(imported.speeds[1], 30, accuracy: 0.5)
    }

    func testExportWritesTimedTrackPoints() throws {
        let route = GPXRoute(name: "Route", waypoints: [.init(latitude: 0, longitude: 0), .init(latitude: 0.001, longitude: 0)], speeds: [10])
        let gpx = String(decoding: route.gpxData(startDate: Date(timeIntervalSince1970: 0)), as: UTF8.self)

        XCTAssertTrue(gpx.contains(#"<gpx version="1.1""#))
        XCTAssertTrue(gpx.contains(#"<trkpt lat="0.0" lon="0.0"><time>1970-01-01T00:00:00.000Z</time></trkpt>"#))
        XCTAssertTrue(gpx.contains(#"<trkpt lat="0.001" lon="0.0"><time>1970-01-01T00:00:11."#))
    }

    func testExportEscapesName() throws {
        let route = GPXRoute(name: "A & B <C>", waypoints: points(2), speeds: [10])
        let gpx = String(decoding: route.gpxData(), as: UTF8.self)

        XCTAssertTrue(gpx.contains("<name>A &amp; B &lt;C&gt;</name>"))
        XCTAssertEqual(try GPXRoute(data: route.gpxData(), fallbackName: "Fallback").name, "A & B <C>")
    }

    private func points(_ count: Int) -> [GPXRoute.Waypoint] {
        (0..<count).map { GPXRoute.Waypoint(latitude: Double($0), longitude: Double($0)) }
    }
}
