//
//  GPXRouteTests.swift
//  ControlRoomTests
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

@testable import Control_Room
import XCTest

class GPXRouteTests: XCTestCase {

    // MARK: - Points

    func testTrackPointsTakePriority() throws {
        let route = try parse("""
        <wpt lat="9" lon="9"/><wpt lat="8" lon="8"/>
        <rte><rtept lat="7" lon="7"/><rtept lat="6" lon="6"/></rte>
        <trk><trkseg><trkpt lat="1" lon="2"/><trkpt lat="3" lon="4"/></trkseg></trk>
        """)
        XCTAssertEqual(coordinates(route), ["1.0,2.0", "3.0,4.0"])
    }

    func testRoutePointsUsedWithoutTrackPoints() throws {
        let route = try parse("""
        <wpt lat="9" lon="9"/><wpt lat="8" lon="8"/>
        <rte><rtept lat="1" lon="2"/><rtept lat="3" lon="4"/></rte>
        """)
        XCTAssertEqual(coordinates(route), ["1.0,2.0", "3.0,4.0"])
    }

    func testWaypointsUsedWithoutTrackOrRoutePoints() throws {
        let route = try parse(#"<wpt lat="1" lon="2"/><wpt lat="3" lon="4"/>"#)
        XCTAssertEqual(coordinates(route), ["1.0,2.0", "3.0,4.0"])
    }

    func testTrackPointsAcrossSegmentsKeepOrder() throws {
        let route = try parse("""
        <trk><trkseg><trkpt lat="1" lon="1"/><trkpt lat="2" lon="2"/></trkseg>
        <trkseg><trkpt lat="3" lon="3"/></trkseg></trk>
        """)
        XCTAssertEqual(coordinates(route), ["1.0,1.0", "2.0,2.0", "3.0,3.0"])
    }

    func testPointsWithMissingCoordinatesAreSkipped() throws {
        let route = try parse(#"<wpt lat="1" lon="2"/><wpt lat="abc" lon="4"/><wpt lon="5"/><wpt lat="3" lon="4"/>"#)
        XCTAssertEqual(coordinates(route), ["1.0,2.0", "3.0,4.0"])
    }

    func testNamespacedGPX11File() throws {
        let data = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><trkseg>
        <trkpt lat="1" lon="2"><ele>10</ele></trkpt><trkpt lat="3" lon="4"><ele>11</ele></trkpt>
        </trkseg></trk></gpx>
        """.utf8)
        let route = try GPXRoute(data: data, fallbackName: "File")
        XCTAssertEqual(coordinates(route), ["1.0,2.0", "3.0,4.0"])
    }

    // MARK: - Speeds

    func testOneSpeedPerConnection() throws {
        let route = try parse(#"<wpt lat="1" lon="1"/><wpt lat="2" lon="2"/><wpt lat="3" lon="3"/>"#)
        XCTAssertEqual(route.speeds.count, 2)
    }

    func testSpeedAveragedFromSpeedElements() throws {
        let route = try parse("""
        <trk><trkseg>
        <trkpt lat="1" lon="2"><speed>5</speed></trkpt>
        <trkpt lat="3" lon="4"><speed>7</speed></trkpt>
        <trkpt lat="5" lon="6"><speed>11</speed></trkpt>
        </trkseg></trk>
        """)
        XCTAssertEqual(route.speeds, [6, 9])
    }

    func testSpeedFromOneSpeedElement() throws {
        let route = try parse(#"<rte><rtept lat="1" lon="2"><speed>5</speed></rtept><rtept lat="3" lon="4"/></rte>"#)
        XCTAssertEqual(route.speeds, [5])
    }

    func testSpeedElementsPreferredOverTimes() throws {
        let route = try parse("""
        <trk><trkseg>
        <trkpt lat="0" lon="0"><time>2024-01-01T00:00:00Z</time><speed>3</speed></trkpt>
        <trkpt lat="1" lon="0"><time>2024-01-01T00:00:01Z</time><speed>3</speed></trkpt>
        </trkseg></trk>
        """)
        XCTAssertEqual(route.speeds, [3])
    }

    func testSpeedCalculatedFromTimesForEachConnection() throws {
        // 0.001° of latitude is about 111 m: 10.5 s for the first connection, 1 s for the second.
        let route = try parse("""
        <trk><trkseg>
        <trkpt lat="37.3318" lon="-122.0312"><time>2024-01-01T00:00:00Z</time></trkpt>
        <trkpt lat="37.3328" lon="-122.0312"><time>2024-01-01T00:00:10.500Z</time></trkpt>
        <trkpt lat="37.3338" lon="-122.0312"><time>2024-01-01T00:00:11.500Z</time></trkpt>
        </trkseg></trk>
        """)
        XCTAssertEqual(route.speeds.count, 2)
        XCTAssertEqual(route.speeds[0], 10.57, accuracy: 0.05)
        XCTAssertEqual(route.speeds[1], 111, accuracy: 0.5)
    }

    func testDefaultSpeedWithoutTimesOrSpeeds() throws {
        let route = try parse(#"<wpt lat="1" lon="2"/><wpt lat="3" lon="4"/>"#)
        XCTAssertEqual(route.speeds, [GPXRoute.defaultSpeed])
    }

    func testDefaultSpeedWhenTimeDoesNotMoveForward() throws {
        let route = try parse("""
        <trk><trkseg>
        <trkpt lat="1" lon="2"><time>2024-01-01T00:00:00Z</time></trkpt>
        <trkpt lat="3" lon="4"><time>2024-01-01T00:00:00Z</time></trkpt>
        </trkseg></trk>
        """)
        XCTAssertEqual(route.speeds, [GPXRoute.defaultSpeed])
    }

    func testDefaultSpeedWhenSpeedIsZero() throws {
        let route = try parse(#"<rte><rtept lat="1" lon="2"><speed>0</speed></rtept><rtept lat="3" lon="4"><speed>0</speed></rtept></rte>"#)
        XCTAssertEqual(route.speeds, [GPXRoute.defaultSpeed])
    }

    func testMetadataTimeIsIgnored() throws {
        let route = try parse("""
        <metadata><time>2000-01-01T00:00:00Z</time></metadata>
        <wpt lat="1" lon="2"/><wpt lat="3" lon="4"/>
        """)
        XCTAssertEqual(route.speeds, [GPXRoute.defaultSpeed])
    }

    // MARK: - Names

    func testNameFromTrackOfTrackPoints() throws {
        let route = try parse("""
        <metadata><name>File name</name></metadata>
        <rte><name>Route name</name><rtept lat="7" lon="7"/></rte>
        <trk><name>Track name</name><trkseg><trkpt lat="1" lon="2"><name>Point name</name></trkpt><trkpt lat="3" lon="4"/></trkseg></trk>
        """)
        XCTAssertEqual(route.name, "Track name")
    }

    func testNameFromRouteOfRoutePoints() throws {
        let route = try parse("""
        <trk><name>Track name</name></trk>
        <rte><name>Route name</name><rtept lat="1" lon="2"/><rtept lat="3" lon="4"/></rte>
        """)
        XCTAssertEqual(route.name, "Route name")
    }

    func testNameFromMetadata() throws {
        let route = try parse("""
        <metadata><name>File name</name></metadata>
        <wpt lat="1" lon="2"><name>Point name</name></wpt><wpt lat="3" lon="4"/>
        """)
        XCTAssertEqual(route.name, "File name")
    }

    func testNameFromGPX10TopLevel() throws {
        let route = try parse(#"<name>File name</name><wpt lat="1" lon="2"/><wpt lat="3" lon="4"/>"#)
        XCTAssertEqual(route.name, "File name")
    }

    func testFallbackNameWithoutNameTags() throws {
        let route = try parse(#"<trk><name>  </name><trkseg><trkpt lat="1" lon="2"/><trkpt lat="3" lon="4"/></trkseg></trk>"#)
        XCTAssertEqual(route.name, "Fallback")
    }

    // MARK: - Errors

    func testFewerThanTwoPointsThrows() throws {
        XCTAssertThrowsError(try parse(#"<wpt lat="1" lon="2"/>"#)) { error in
            XCTAssertEqual(error as? GPXRoute.ParseError, .notEnoughWaypoints)
        }
        XCTAssertThrowsError(try parse("")) { error in
            XCTAssertEqual(error as? GPXRoute.ParseError, .notEnoughWaypoints)
        }
    }

    func testInvalidXMLThrows() throws {
        XCTAssertThrowsError(try GPXRoute(data: Data("<gpx><wpt lat=\"1\"".utf8), fallbackName: "Bad")) { error in
            XCTAssertEqual(error as? GPXRoute.ParseError, .invalidXML)
        }
    }

    // MARK: - Editing

    func testAppendAddsConnectionsAtDefaultSpeed() {
        var route = GPXRoute(name: "Route")

        route.append(.init(latitude: 1, longitude: 2))
        XCTAssertEqual(route.speeds, [])

        route.append(.init(latitude: 3, longitude: 4))
        route.append(.init(latitude: 5, longitude: 6))
        XCTAssertEqual(coordinates(route), ["1.0,2.0", "3.0,4.0", "5.0,6.0"])
        XCTAssertEqual(route.speeds, [GPXRoute.defaultSpeed, GPXRoute.defaultSpeed])
    }

    func testRemoveMiddleWaypointKeepsConnectionBeforeIt() {
        var route = GPXRoute(name: "Route", waypoints: points(4), speeds: [10, 20, 30])
        route.removeWaypoint(at: 1)
        XCTAssertEqual(coordinates(route), ["0.0,0.0", "2.0,2.0", "3.0,3.0"])
        XCTAssertEqual(route.speeds, [10, 30])
    }

    func testRemoveFirstWaypointRemovesItsConnection() {
        var route = GPXRoute(name: "Route", waypoints: points(3), speeds: [10, 20])
        route.removeWaypoint(at: 0)
        XCTAssertEqual(coordinates(route), ["1.0,1.0", "2.0,2.0"])
        XCTAssertEqual(route.speeds, [20])
    }

    func testRemoveLastWaypointRemovesItsConnection() {
        var route = GPXRoute(name: "Route", waypoints: points(3), speeds: [10, 20])
        route.removeWaypoint(at: 2)
        XCTAssertEqual(coordinates(route), ["0.0,0.0", "1.0,1.0"])
        XCTAssertEqual(route.speeds, [10])
    }

    func testRemoveOnlyWaypoint() {
        var route = GPXRoute(name: "Route", waypoints: points(1), speeds: [])
        route.removeWaypoint(at: 0)
        XCTAssertEqual(route.waypoints, [])
        XCTAssertEqual(route.speeds, [])
    }

    func testRemoveWaypointOutOfRangeDoesNothing() {
        var route = GPXRoute(name: "Route", waypoints: points(2), speeds: [10])
        route.removeWaypoint(at: 5)
        XCTAssertEqual(coordinates(route), ["0.0,0.0", "1.0,1.0"])
        XCTAssertEqual(route.speeds, [10])
    }

    // MARK: - Segments

    func testConnectionsWithSameSpeedShareASegment() {
        let route = GPXRoute(name: "Route", waypoints: points(5), speeds: [10, 10, 20, 10])
        XCTAssertEqual(route.segments, [
            GPXRoute.Segment(waypoints: Array(points(5)[0...2]), speed: 10),
            GPXRoute.Segment(waypoints: Array(points(5)[2...3]), speed: 20),
            GPXRoute.Segment(waypoints: Array(points(5)[3...4]), speed: 10)
        ])
    }

    func testRouteWithOneSpeedIsOneSegment() {
        let route = GPXRoute(name: "Route", waypoints: points(4), speeds: [20, 20, 20])
        XCTAssertEqual(route.segments, [GPXRoute.Segment(waypoints: points(4), speed: 20)])
    }

    func testRouteWithoutConnectionsHasNoSegments() {
        XCTAssertEqual(GPXRoute(name: "Route").segments, [])
        XCTAssertEqual(GPXRoute(name: "Route", waypoints: points(1), speeds: []).segments, [])
    }

    // MARK: - Arrival times

    func testArrivalTimesUseEachConnectionsSpeed() {
        // 0.001° of latitude is about 111 m: 11.1 s at 10 m/s, then 5.55 s at 20 m/s.
        let route = GPXRoute(name: "Route", waypoints: [
            .init(latitude: 37.3318, longitude: -122.0312),
            .init(latitude: 37.3328, longitude: -122.0312),
            .init(latitude: 37.3338, longitude: -122.0312)
        ], speeds: [10, 20])
        let times = route.arrivalTimes
        XCTAssertEqual(times.count, 3)
        XCTAssertEqual(times[0], 0)
        XCTAssertEqual(times[1], 11.1, accuracy: 0.1)
        XCTAssertEqual(times[2], 16.65, accuracy: 0.1)
    }

    func testArrivalTimesForEmptyAndSingleWaypointRoutes() {
        XCTAssertEqual(GPXRoute(name: "Route").arrivalTimes, [])
        XCTAssertEqual(GPXRoute(name: "Route", waypoints: points(1), speeds: []).arrivalTimes, [0])
    }

    // MARK: - Saving

    func testCodableRoundTrip() throws {
        let route = GPXRoute(name: "Route", waypoints: points(3), speeds: [5, 15])
        let decoded = try JSONDecoder().decode(GPXRoute.self, from: JSONEncoder().encode(route))
        XCTAssertEqual(decoded.id, route.id)
        XCTAssertEqual(decoded.name, route.name)
        XCTAssertEqual(decoded.waypoints, route.waypoints)
        XCTAssertEqual(decoded.speeds, route.speeds)
    }

    // MARK: - Helpers

    private func parse(_ body: String) throws -> GPXRoute {
        try GPXRoute(data: Data("<gpx>\(body)</gpx>".utf8), fallbackName: "Fallback")
    }

    private func points(_ count: Int) -> [GPXRoute.Waypoint] {
        (0..<count).map { GPXRoute.Waypoint(latitude: Double($0), longitude: Double($0)) }
    }

    private func coordinates(_ route: GPXRoute) -> [String] {
        route.waypoints.map { "\($0.latitude),\($0.longitude)" }
    }
}
