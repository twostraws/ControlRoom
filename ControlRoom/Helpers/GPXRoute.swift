//
//  GPXRoute.swift
//  ControlRoom
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import CoreLocation
import Foundation

/// A route of waypoints joined by connections, each with its own speed, in the form `simctl location start` accepts.
struct GPXRoute: Identifiable, Codable, Equatable {
    struct Waypoint: Codable, Equatable {
        var latitude: Double
        var longitude: Double
    }

    /// Consecutive connections that share a speed, which one `simctl location start` call can run.
    struct Segment: Equatable {
        var waypoints: [Waypoint]
        /// Speed in meters per second.
        var speed: Double
    }

    enum ParseError: LocalizedError {
        case invalidXML
        case notEnoughWaypoints

        var errorDescription: String? {
            switch self {
            case .invalidXML:
                return "The file isn't valid GPX."
            case .notEnoughWaypoints:
                return "The file needs at least two points."
            }
        }
    }

    /// The speed simctl uses when none is given, in meters per second.
    static let defaultSpeed = 20.0

    var id: UUID
    var name: String
    var waypoints: [Waypoint]
    /// Speed in meters per second of each connection; `speeds[i]` joins `waypoints[i]` and `waypoints[i + 1]`.
    var speeds: [Double]

    init(id: UUID = UUID(), name: String, waypoints: [Waypoint] = [], speeds: [Double] = []) {
        self.id = id
        self.name = name
        self.waypoints = waypoints
        self.speeds = speeds
    }

    /// Parses GPX data, using track points if present, otherwise route points, otherwise waypoints.
    /// - Parameters:
    ///   - data: The GPX file's contents.
    ///   - fallbackName: The name to use when the file has no `<name>` for its track, route, or itself.
    init(id: UUID = UUID(), data: Data, fallbackName: String) throws {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate

        guard parser.parse() else { throw ParseError.invalidXML }

        let (namedParent, points) = [("trkpt", "trk"), ("rtept", "rte"), ("wpt", "")]
            .compactMap { element, parent in delegate.points[element].map { (parent, $0) } }
            .first { $0.1.isEmpty == false } ?? ("", [])

        guard points.count >= 2 else { throw ParseError.notEnoughWaypoints }

        self.id = id
        self.name = delegate.names[namedParent] ?? delegate.names["metadata"] ?? delegate.names["gpx"] ?? fallbackName
        self.waypoints = points.map { Waypoint(latitude: $0.latitude, longitude: $0.longitude) }
        self.speeds = zip(points, points.dropFirst()).map(Self.speed)
    }

    /// The route split into runs of consecutive connections with the same speed.
    var segments: [Segment] {
        var segments = [Segment]()

        for (index, speed) in speeds.enumerated() {
            if segments.last?.speed == speed {
                segments[segments.count - 1].waypoints.append(waypoints[index + 1])
            } else {
                segments.append(Segment(waypoints: [waypoints[index], waypoints[index + 1]], speed: speed))
            }
        }

        return segments
    }

    /// Seconds from the start of the route until each waypoint is reached, moving along each connection at its speed.
    var arrivalTimes: [TimeInterval] {
        guard waypoints.isEmpty == false else { return [] }

        var times: [TimeInterval] = [0]

        for (index, speed) in speeds.enumerated() where waypoints.indices.contains(index + 1) {
            let from = CLLocation(latitude: waypoints[index].latitude, longitude: waypoints[index].longitude)
            let to = CLLocation(latitude: waypoints[index + 1].latitude, longitude: waypoints[index + 1].longitude)
            times.append(times[index] + from.distance(from: to) / speed)
        }

        return times
    }

    /// The route as a GPX 1.1 track. GPX has no speed per connection, so each track point gets a `<time>` from `startDate`
    /// that makes each connection take as long as its speed gives; importing the file works the speeds out again from those times.
    func gpxData(startDate: Date = Date()) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let points = zip(waypoints, arrivalTimes).map { waypoint, arrivalTime in
            let time = formatter.string(from: startDate.addingTimeInterval(arrivalTime))
            return "      <trkpt lat=\"\(waypoint.latitude)\" lon=\"\(waypoint.longitude)\"><time>\(time)</time></trkpt>"
        }

        let escapedName = name
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        let gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Control Room" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(escapedName)</name>
            <trkseg>
        \(points.joined(separator: "\n"))
            </trkseg>
          </trk>
        </gpx>

        """

        return Data(gpx.utf8)
    }

    /// Adds a waypoint at the end, joined to the previous one by a connection at the default speed.
    mutating func append(_ waypoint: Waypoint) {
        if waypoints.isEmpty == false {
            speeds.append(Self.defaultSpeed)
        }

        waypoints.append(waypoint)
    }

    /// Removes a waypoint and one of its connections. A middle waypoint's neighbors are joined by the connection that led into it.
    mutating func removeWaypoint(at index: Int) {
        guard waypoints.indices.contains(index) else { return }

        waypoints.remove(at: index)

        if speeds.isEmpty == false {
            speeds.remove(at: min(index, speeds.count - 1))
        }
    }

    /// Speed of the connection between two points: the average of their `<speed>` values (GPX 1.0),
    /// otherwise the distance divided by the time between their `<time>` values, otherwise the default speed.
    private static func speed(from start: ParserDelegate.Point, to end: ParserDelegate.Point) -> Double {
        let speeds = [start.speed, end.speed].compactMap { $0 }
        if speeds.isEmpty == false {
            let average = speeds.reduce(0, +) / Double(speeds.count)
            return average > 0 ? average : defaultSpeed
        }

        if let startTime = start.time, let endTime = end.time, endTime > startTime {
            let distance = CLLocation(latitude: start.latitude, longitude: start.longitude)
                .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))

            if distance > 0 {
                return distance / endTime.timeIntervalSince(startTime)
            }
        }

        return defaultSpeed
    }
}

private final class ParserDelegate: NSObject, XMLParserDelegate {
    struct Point {
        var latitude: Double
        var longitude: Double
        var time: Date?
        var speed: Double?
    }

    private static let pointElements: Set<String> = ["trkpt", "rtept", "wpt"]
    private static let namedElements: Set<String> = ["trk", "rte", "metadata", "gpx"]

    private static let dateFormatters: [ISO8601DateFormatter] = {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [plain, fractional]
    }()

    /// Parsed points, keyed by element name.
    private(set) var points = [String: [Point]]()
    /// The first `<name>` found directly inside each of `trk`, `rte`, `metadata` and `gpx`, keyed by that element.
    private(set) var names = [String: String]()

    private var elementStack = [String]()
    private var currentElement: String?
    private var currentPoint: Point?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        elementStack.append(elementName)
        text = ""

        guard Self.pointElements.contains(elementName),
              let latitude = attributeDict["lat"].flatMap(Double.init),
              let longitude = attributeDict["lon"].flatMap(Double.init) else { return }

        currentElement = elementName
        currentPoint = Point(latitude: latitude, longitude: longitude)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        elementStack.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)

        switch elementName {
        case "name":
            if let parent = elementStack.last, Self.namedElements.contains(parent), names[parent] == nil, value.isEmpty == false {
                names[parent] = value
            }
        case "time":
            currentPoint?.time = Self.dateFormatters.lazy.compactMap { $0.date(from: value) }.first
        case "speed":
            currentPoint?.speed = Double(value)
        case currentElement:
            if let currentPoint {
                points[elementName, default: []].append(currentPoint)
            }
            currentElement = nil
            currentPoint = nil
        default:
            break
        }
    }
}
