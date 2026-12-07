//
//  RouteProgressTests.swift
//  ControlRoomTests
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

@testable import Control_Room
import XCTest

class RouteProgressTests: XCTestCase {

    func testNothingReachedIsAllUpcoming() {
        let progress = RouteProgress(routeID: UUID(), reachedCount: 0, isFinished: false)
        XCTAssertEqual((0..<3).map(progress.state(ofWaypointAt:)), [.upcoming, .upcoming, .upcoming])
    }

    func testStartReachedIsPrevious() {
        let progress = RouteProgress(routeID: UUID(), reachedCount: 1, isFinished: false)
        XCTAssertEqual((0..<3).map(progress.state(ofWaypointAt:)), [.previous, .upcoming, .upcoming])
    }

    func testEarlierWaypointsArePassed() {
        let progress = RouteProgress(routeID: UUID(), reachedCount: 3, isFinished: false)
        XCTAssertEqual((0..<4).map(progress.state(ofWaypointAt:)), [.passed, .passed, .previous, .upcoming])
    }

    func testFinishedIsAllPassed() {
        let progress = RouteProgress(routeID: UUID(), reachedCount: 3, isFinished: true)
        XCTAssertEqual((0..<3).map(progress.state(ofWaypointAt:)), [.passed, .passed, .passed])
    }
}
