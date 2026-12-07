//
//  CurrentScenarioView.swift
//  ControlRoom
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import SwiftUI

/// The current scenario table: the route being edited, as alternating location and connection rows, or the simulator scenario that was picked.
struct CurrentScenarioView: View {
    /// A row in the route list: a waypoint, or the connection after the waypoint with the same index.
    private enum RouteItem: Hashable, Identifiable {
        case location(Int)
        case connection(Int)

        var id: Self {
            self
        }

        /// The text dragged for this row, such as "location:2".
        var dragPayload: String {
            switch self {
            case .location(let index):
                return "location:\(index)"
            case .connection(let index):
                return "connection:\(index)"
            }
        }

        init?(dragPayload: String) {
            let parts = dragPayload.split(separator: ":")
            guard parts.count == 2, let index = Int(parts[1]) else { return nil }

            switch parts[0] {
            case "location":
                self = .location(index)
            case "connection":
                self = .connection(index)
            default:
                return nil
            }
        }
    }

    @Binding var route: GPXRoute
    /// The simulator scenario that was picked. Simulator scenarios can't be edited.
    let simulatorScenario: String?
    /// The user's saved locations, offered in the New location menu.
    let savedLocations: [Location]
    /// How far the route has got, if it is running.
    let progress: RouteProgress?

    /// Selected rows; right-clicking acts on these, or on the empty list area when there are none.
    @State private var selection = Set<RouteItem>()

    /// The latitude typed into the custom location alert.
    @State private var latitudeText = ""
    /// The longitude typed into the custom location alert.
    @State private var longitudeText = ""
    /// Indicates whether the custom location alert is currently presented.
    @State private var isShowingCustomLocationAlert = false
    /// The waypoint the custom location alert changes, or `nil` to add a new one at the end.
    @State private var customLocationIndex: Int?

    /// Index of the connection whose speed is being changed.
    @State private var speedConnectionIndex = 0
    /// The speed typed into the change speed alert.
    @State private var speedText = ""
    /// Indicates whether the change speed alert is currently presented.
    @State private var isShowingSpeedAlert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Table(of: RouteItem.self, selection: $selection) {
                TableColumn("Current scenario") { item in
                    row(item)
                        .draggable(item.dragPayload)
                        .dropDestination(for: String.self) { payloads, _ in
                            swap(payloads.first, with: item)
                        }
                }
            } rows: {
                ForEach(routeItems) { item in
                    TableRow(item)
                }
            }
            .contextMenu(forSelectionType: RouteItem.self, menu: contextMenu)
            .overlay {
                if let simulatorScenario {
                    Text("Simulator scenario: \(simulatorScenario) (can't be edited)")
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            .cornerRadius(5)

            if simulatorScenario == nil && route.waypoints.count < 2 {
                Text("At least 2 locations are required to run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .alert("Change speed", isPresented: $isShowingSpeedAlert) {
            TextField("Meters per second", text: $speedText)
            Button("Change", action: changeSpeed)
            Button("Cancel", role: .cancel) { }
        }
        .alert("Enter location", isPresented: $isShowingCustomLocationAlert) {
            TextField("Latitude", text: $latitudeText)
            TextField("Longitude", text: $longitudeText)
            Button("OK", action: setCustomLocation)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Latitude from -90 to 90, longitude from -180 to 180.")
        }
    }

    /// Right-click menu: New location on the empty table area; Change location and Delete for one location;
    /// Change speed for one connection; Delete when several rows include locations. Nothing for a simulator scenario.
    @ViewBuilder
    private func contextMenu(for items: Set<RouteItem>) -> some View {
        let locationIndices = items.compactMap { item -> Int? in
            if case .location(let index) = item { index } else { nil }
        }

        if simulatorScenario != nil {
            EmptyView()
        } else if items.isEmpty {
            locationMenu("New location", changing: nil)
        } else if items.count == 1, case .connection(let index) = items.first {
            Button("Change speed") {
                speedConnectionIndex = index
                speedText = "\(route.speeds[index])"
                isShowingSpeedAlert = true
            }
        } else if locationIndices.isEmpty == false {
            if items.count == 1 {
                locationMenu("Change location", changing: locationIndices[0])
                Divider()
            }

            Button("Delete") {
                deleteLocations(in: items)
            }
        }
    }

    /// Custom… then the saved locations. Picking one changes the waypoint at `index`, or adds one at the end when it is `nil`.
    private func locationMenu(_ title: String, changing index: Int?) -> some View {
        Menu(title) {
            Button("Custom…") {
                customLocationIndex = index
                latitudeText = ""
                longitudeText = ""
                isShowingCustomLocationAlert = true
            }

            if savedLocations.isEmpty == false {
                Divider()

                ForEach(savedLocations) { location in
                    Button(location.name) {
                        setWaypoint(GPXRoute.Waypoint(latitude: location.latitude, longitude: location.longitude), at: index)
                    }
                }
            }
        }
    }

    /// Changes the waypoint at `index`, or adds the waypoint at the end when it is `nil`.
    private func setWaypoint(_ waypoint: GPXRoute.Waypoint, at index: Int?) {
        if let index {
            guard route.waypoints.indices.contains(index) else { return }
            route.waypoints[index] = waypoint
        } else {
            route.append(waypoint)
        }
    }

    /// Removes the locations among the given rows, highest index first so the others stay valid.
    private func deleteLocations(in items: Set<RouteItem>) {
        let indices = items.compactMap { item -> Int? in
            if case .location(let index) = item { index } else { nil }
        }

        for index in indices.sorted(by: >) {
            route.removeWaypoint(at: index)
        }

        selection.removeAll()
    }

    /// Uses the coordinate typed into the custom location alert to change a waypoint, or add one at the end.
    private func setCustomLocation() {
        guard let latitude = Double(latitudeText), let longitude = Double(longitudeText),
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return }

        setWaypoint(GPXRoute.Waypoint(latitude: latitude, longitude: longitude), at: customLocationIndex)
    }

    /// The route's waypoints, with a connection between each pair. Empty for a simulator scenario, which can't be edited.
    private var routeItems: [RouteItem] {
        guard simulatorScenario == nil else { return [] }

        return route.waypoints.indices.flatMap { index -> [RouteItem] in
            index == 0 ? [.location(0)] : [.connection(index - 1), .location(index)]
        }
    }

    @ViewBuilder
    private func row(_ item: RouteItem) -> some View {
        switch item {
        case .location(let index):
            let waypoint = route.waypoints[index]
            Label {
                Text(String(format: "%.5f, %.5f", waypoint.latitude, waypoint.longitude))
            } icon: {
                Image(systemName: "mappin.circle.fill")
                    .foregroundStyle((progress?.state(ofWaypointAt: index) ?? .upcoming).color)
            }
        case .connection(let index):
            Label("\(route.speeds[index].formatted(.number.precision(.fractionLength(0...2)))) m/s", systemImage: "arrow.down")
                .foregroundStyle(.secondary)
        }
    }

    /// Swaps a dragged row with the row it was dropped on. Only locations swap with locations, and connections with connections.
    private func swap(_ payload: String?, with target: RouteItem) -> Bool {
        guard let payload, let source = RouteItem(dragPayload: payload) else { return false }

        switch (source, target) {
        case let (.location(from), .location(to)) where route.waypoints.indices.contains(from):
            route.waypoints.swapAt(from, to)
        case let (.connection(from), .connection(to)) where route.speeds.indices.contains(from):
            route.speeds.swapAt(from, to)
        default:
            return false
        }

        return true
    }

    /// Sets the speed typed into the change speed alert on the connection being edited.
    private func changeSpeed() {
        guard let speed = Double(speedText), speed > 0, route.speeds.indices.contains(speedConnectionIndex) else { return }
        route.speeds[speedConnectionIndex] = speed
    }
}

extension RouteProgress.WaypointState {
    /// Red for not reached yet, orange for the previous location, gray for passed.
    var color: Color {
        switch self {
        case .upcoming:
            return .red
        case .previous:
            return .orange
        case .passed:
            return .gray
        }
    }
}
