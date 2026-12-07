//
//  LocationsController.swift
//  ControlRoom
//
//  Created by Alexander Chekel on 17.11.2023.
//  Copyright © 2023 Paul Hudson. All rights reserved.
//

import Foundation

/// A location simulation: either a scenario the simulator lists with `simctl location list`, or a route the user made or imported.
enum LocationScenario: Identifiable {
    case simulator(String)
    case route(GPXRoute)

    var id: String {
        switch self {
        case .simulator(let name):
            return "simulator-\(name)"
        case .route(let route):
            return "route-\(route.id)"
        }
    }

    var name: String {
        switch self {
        case .simulator(let name):
            return name
        case .route(let route):
            return route.name
        }
    }
}

/// How far a running route has got, worked out from each connection's distance and speed, since simctl doesn't report it.
struct RouteProgress: Equatable {
    enum WaypointState {
        /// Not reached yet.
        case upcoming
        /// The most recently reached waypoint.
        case previous
        /// Reached before the previous waypoint, or the route has finished.
        case passed
    }

    /// The route that is running.
    var routeID: UUID
    /// How many waypoints have been reached, from the start.
    var reachedCount: Int
    /// Whether the last waypoint has been reached.
    var isFinished: Bool

    func state(ofWaypointAt index: Int) -> WaypointState {
        if isFinished || index < reachedCount - 1 {
            return .passed
        } else if index == reachedCount - 1 {
            return .previous
        } else {
            return .upcoming
        }
    }
}

/// Loads, manages, and saves the user's collection of saved locations.
class LocationsController: ObservableObject {
    /// The list of saved locations the user has created.
    @Published private(set) var locations: [Location]

    /// The GPX routes the user has imported.
    @Published private(set) var routes: [GPXRoute]

    /// The simulator's scenarios, as listed by `simctl location list`; this can include scenarios added through Xcode.
    @Published private(set) var simulatorScenarios = [String]()

    /// The simulator scenarios followed by the user's routes.
    var scenarios: [LocationScenario] {
        simulatorScenarios.map(LocationScenario.simulator) + routes.map(LocationScenario.route)
    }

    /// The UserDefaults key where we save locations.
    private let defaultsKey = "CRSavedLocations"

    /// The UserDefaults key where we save GPX routes.
    private let routesDefaultsKey = "CRSavedGPXRoutes"

    /// How far the running route has got, or `nil` when no route is running.
    @Published private(set) var routeProgress: RouteProgress?

    /// Whether a scenario is running: a route until its last waypoint is reached, a simulator scenario until it is stopped.
    @Published private(set) var isRunning = false

    /// Marks each waypoint of the running route as reached, and starts each segment, at its arrival time.
    private var routeTask: Task<Void, Never>?

    /// Attempts to load saved locations and routes from UserDefaults, or creates empty arrays otherwise.
    init() {
        if let data = UserDefaults.standard.data(forKey: routesDefaultsKey),
           let decoded = try? JSONDecoder().decode([GPXRoute].self, from: data) {
            routes = decoded
        } else {
            routes = []
        }

        if let data = UserDefaults.standard.data(forKey: defaultsKey) {
            if let decoded = try? JSONDecoder().decode([Location].self, from: data) {
                locations = decoded
                return
            }
        }

        locations = []
    }

    /// Creates a new Location instance from name, latitude, and longitude.
    /// - Parameters:
    ///   - name: The user's name for this location.
    ///   - latitude: Latitude.
    ///   - longitude: Longitude.
    func create(name: String, latitude: Double, longitude: Double) {
        let location = Location(id: UUID(), name: name, latitude: latitude, longitude: longitude)
        locations.append(location)
        save()
    }

    /// Deletes a Location instance based on its ID.
    /// - Parameter itemID: The identifier of the location we want to delete.
    func delete(_ itemID: Location.ID?) {
        guard let itemID else { return }

        locations.removeAll { location in
            location.id == itemID
        }

        save()
    }

    /// Returns a Location instance based on its ID.
    /// - Parameter itemID: The identifier of the location we want to return.
    /// - Returns: The Location instance with the request ID, if it could be found.
    func item(with itemID: Location.ID?) -> Location? {
        guard let itemID else { return nil }

        return locations.first { location in
            location.id == itemID
        }
    }

    /// Parses a GPX file and saves it as a route, named from the file's `<name>` or else its file name.
    /// - Parameter url: The GPX file to read.
    /// - Returns: The saved route.
    @discardableResult
    func importRoute(from url: URL) throws -> GPXRoute {
        let route = try GPXRoute(data: Data(contentsOf: url), fallbackName: url.deletingPathExtension().lastPathComponent)
        routes.append(route)
        saveRoutes()
        return route
    }

    /// Renames a saved route.
    /// - Parameters:
    ///   - routeID: The identifier of the route to rename.
    ///   - name: The new name.
    func renameRoute(_ routeID: GPXRoute.ID, to name: String) {
        guard let index = routes.firstIndex(where: { $0.id == routeID }) else { return }

        routes[index].name = name
        saveRoutes()
    }

    /// Saves a route, replacing the saved route with the same ID if there is one.
    /// - Parameter route: The route to save.
    func saveRoute(_ route: GPXRoute) {
        if let index = routes.firstIndex(where: { $0.id == route.id }) {
            routes[index] = route
        } else {
            routes.append(route)
        }

        saveRoutes()
    }

    /// Deletes a GPX route based on its ID.
    /// - Parameter routeID: The identifier of the route we want to delete.
    func deleteRoute(_ routeID: GPXRoute.ID?) {
        guard let routeID else { return }

        routes.removeAll { route in
            route.id == routeID
        }

        saveRoutes()
    }

    /// Loads the scenarios a simulator lists with `simctl location list`.
    /// - Parameter simulator: The simulator's UDID.
    func loadSimulatorScenarios(for simulator: String) {
        SimCtl.listLocationScenarios(simulator) { [weak self] scenarios in
            self?.simulatorScenarios = scenarios
        }
    }

    /// Starts a scenario: `run` for a simulator scenario; for a route, one `start` per segment, each when the previous one finishes.
    /// - Parameters:
    ///   - scenario: The scenario to start.
    ///   - simulator: The simulator's UDID.
    ///   - update: How often to issue location updates. Only used for routes; simctl doesn't accept it for `run`.
    func start(_ scenario: LocationScenario, on simulator: String, update: SimCtl.LocationUpdate? = nil) {
        routeTask?.cancel()
        routeProgress = nil
        isRunning = true

        switch scenario {
        case .simulator(let name):
            SimCtl.runLocationScenario(simulator, scenario: name)
        case .route(let route):
            // Each segment starts at the waypoint where the previous one ended.
            var segmentStarts = [Int: GPXRoute.Segment]()
            var startIndex = 0
            for segment in route.segments {
                segmentStarts[startIndex] = segment
                startIndex += segment.waypoints.count - 1
            }

            let arrivalTimes = route.arrivalTimes
            let clock = ContinuousClock()
            let startInstant = clock.now
            routeProgress = RouteProgress(routeID: route.id, reachedCount: 0, isFinished: false)

            routeTask = Task { @MainActor [weak self] in
                for (index, arrivalTime) in arrivalTimes.enumerated() {
                    try? await Task.sleep(until: startInstant.advanced(by: .seconds(arrivalTime)), clock: clock)
                    guard Task.isCancelled == false else { return }

                    self?.routeProgress?.reachedCount = index + 1

                    if let segment = segmentStarts[index] {
                        SimCtl.startLocationSegment(simulator, segment: segment, update: update)
                    }
                }

                self?.routeProgress?.isFinished = true
                self?.isRunning = false
            }
        }
    }

    /// Stops showing how far the running route has got. The route keeps running, and its remaining segments still start.
    func resetRouteProgress() {
        routeProgress = nil
    }

    /// Stops any running scenario and clears any simulated location.
    /// - Parameter simulator: The simulator's UDID.
    func clear(on simulator: String) {
        routeTask?.cancel()
        routeTask = nil
        routeProgress = nil
        isRunning = false
        SimCtl.clearLocation(simulator)
    }

    /// Writes the user's saved locations to UserDefaults.
    private func save() {
        if let encoded = try? JSONEncoder().encode(locations) {
            UserDefaults.standard.set(encoded, forKey: defaultsKey)
        }
    }

    /// Writes the user's GPX routes to UserDefaults.
    private func saveRoutes() {
        if let encoded = try? JSONEncoder().encode(routes) {
            UserDefaults.standard.set(encoded, forKey: routesDefaultsKey)
        }
    }
}
