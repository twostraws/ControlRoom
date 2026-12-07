//
//  ScenarioActionsView.swift
//  ControlRoom
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

/// The scenario mode buttons: new, add to route, import GPX, run, stop, and save.
struct ScenarioActionsView: View {
    /// How "Run with…" spaces out location updates.
    private enum UpdateKind {
        case distance
        case interval
    }

    @ObservedObject var locationsController: LocationsController
    let simulatorID: String
    /// The map's centered coordinate, which Add to route appends.
    let coordinate: CLLocationCoordinate2D
    /// The route being built or edited.
    @Binding var route: GPXRoute
    /// The simulator scenario picked from the scenario list. Simulator scenarios can't be edited.
    @Binding var simulatorScenario: String?
    /// Scenario table selection.
    @Binding var selectedScenario: LocationScenario.ID?
    /// Set when a new scenario is started with New or Add to route, so the current scenario table shows.
    @Binding var isNewScenario: Bool

    /// Name of the route the user is about to save.
    @State private var newRouteName = ""
    /// Indicates whether the save route alert is currently presented.
    @State private var isShowingSaveAlert = false

    /// Whether the "Run with…" alert asks for a distance or an interval.
    @State private var updateKind = UpdateKind.distance
    /// The distance or interval typed into the "Run with…" alert.
    @State private var updateText = ""
    /// Indicates whether the "Run with…" alert is currently presented.
    @State private var isShowingUpdateAlert = false

    /// Indicates whether the GPX file importer is currently presented.
    @State private var isImportingGPX = false
    /// The reason the last GPX import failed.
    @State private var importErrorMessage = ""
    /// Indicates whether the import error alert is currently presented.
    @State private var isShowingImportError = false

    var body: some View {
        HStack {
            Button("New", action: newRoute)
            Button("Add to route", action: addToRoute)
                .disabled(simulatorScenario != nil)
            Button("Import GPX…") {
                isImportingGPX = true
            }
            Spacer()
            Menu("Run") {
                Group {
                    Button("Run with distance…") {
                        showUpdateAlert(.distance)
                    }
                    Button("Run with interval…") {
                        showUpdateAlert(.interval)
                    }
                }
                .disabled(simulatorScenario != nil)
            } primaryAction: {
                run(update: nil)
            }
            .fixedSize()
            .disabled(locationsController.isRunning || (simulatorScenario == nil && route.waypoints.count < 2))
            Button("Stop") {
                locationsController.clear(on: simulatorID)
            }
            .disabled(locationsController.isRunning == false)
            Button("Save") {
                newRouteName = route.name
                isShowingSaveAlert = true
            }
            .disabled(simulatorScenario != nil || route.waypoints.isEmpty)
        }
        .alert("Save scenario", isPresented: $isShowingSaveAlert) {
            TextField("Name", text: $newRouteName)
            Button("Save", action: save)
            Button("Cancel", role: .cancel) { }
        }
        .alert(updateKind == .distance ? "Run with distance" : "Run with interval", isPresented: $isShowingUpdateAlert) {
            TextField(updateKind == .distance ? "Meters" : "Seconds", text: $updateText)
            Button("Run", action: runWithUpdate)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(updateKind == .distance ? "Send a location update every this many meters travelled." : "Send a location update every this many seconds.")
        }
        .alert("Couldn't import GPX file", isPresented: $isShowingImportError) {
            Button("OK") { }
        } message: {
            Text(importErrorMessage)
        }
        .fileImporter(isPresented: $isImportingGPX, allowedContentTypes: [.gpx], onCompletion: importGPX)
    }

    /// Clears the current scenario and the scenario selection, to start building a new route.
    private func newRoute() {
        route = GPXRoute(name: "")
        simulatorScenario = nil
        selectedScenario = nil
        isNewScenario = true
    }

    /// Adds the map's centered coordinate to the end of the route.
    private func addToRoute() {
        // With no scenario open, adding a location starts a new one.
        if selectedScenario == nil {
            isNewScenario = true
        }

        route.append(GPXRoute.Waypoint(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    /// Runs the picked simulator scenario, or the route.
    private func run(update: SimCtl.LocationUpdate?) {
        if let simulatorScenario {
            locationsController.start(.simulator(simulatorScenario), on: simulatorID)
        } else {
            locationsController.start(.route(route), on: simulatorID, update: update)
        }
    }

    private func showUpdateAlert(_ kind: UpdateKind) {
        updateKind = kind
        updateText = ""
        isShowingUpdateAlert = true
    }

    /// Runs the route with the distance or interval typed into the "Run with…" alert.
    private func runWithUpdate() {
        guard let value = Double(updateText), value > 0 else { return }
        run(update: updateKind == .distance ? .distance(value) : .interval(value))
    }

    /// Saves the route, replacing the saved route it was loaded from.
    private func save() {
        route.name = newRouteName
        locationsController.saveRoute(route)
        selectedScenario = LocationScenario.route(route).id
        newRouteName = ""
    }

    /// Saves the picked GPX file as a route and loads it into the current scenario.
    private func importGPX(_ result: Result<URL, Error>) {
        do {
            let imported = try locationsController.importRoute(from: result.get())
            simulatorScenario = nil
            route = imported
            selectedScenario = LocationScenario.route(imported).id
        } catch {
            importErrorMessage = error.localizedDescription
            isShowingImportError = true
        }
    }
}
