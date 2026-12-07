//
//  SavedScenariosView.swift
//  ControlRoom
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import SwiftUI

/// The saved scenarios table: simulator scenarios, then the user's routes, which can be renamed, exported as GPX, or deleted.
/// Clicking the selected row again deselects it.
struct SavedScenariosView: View {
    @ObservedObject var locationsController: LocationsController
    @Binding var selectedScenario: LocationScenario.ID?
    /// Called whenever the selection changes, including when a click deselects the selected row.
    let onSelectionChange: () -> Void

    /// Set when a click selects a scenario, so the end of that same click doesn't deselect it.
    @State private var didJustSelectScenario = false

    /// The route being renamed.
    @State private var renamingRouteID: GPXRoute.ID?
    /// The name typed into the rename alert.
    @State private var newName = ""
    /// Indicates whether the rename alert is currently presented.
    @State private var isShowingRenameAlert = false

    /// The route being exported, as a GPX file.
    @State private var exportDocument: GPXDocument?
    /// The suggested file name for the export.
    @State private var exportFileName = ""
    /// Indicates whether the file exporter is currently presented.
    @State private var isExporting = false
    /// The reason the last export failed.
    @State private var exportErrorMessage = ""
    /// Indicates whether the export error alert is currently presented.
    @State private var isShowingExportError = false

    var body: some View {
        Table(of: LocationScenario.self, selection: $selectedScenario.onChange(selectionChanged)) {
            TableColumn("Saved scenarios") { scenario in
                Text(scenario.name)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { deselectIfAlreadySelected(scenario) })
            }
        } rows: {
            ForEach(locationsController.scenarios) { scenario in
                TableRow(scenario)
                    .contextMenu {
                        if case .route(let route) = scenario {
                            Button("Rename…") {
                                renamingRouteID = route.id
                                newName = route.name
                                isShowingRenameAlert = true
                            }
                            Button("Export as GPX…") {
                                exportDocument = GPXDocument(route: route)
                                exportFileName = route.name.isEmpty ? "Route" : route.name
                                isExporting = true
                            }
                            Divider()
                            Button("Delete") {
                                locationsController.deleteRoute(route.id)
                            }
                        }
                    }
            }
        }
        .cornerRadius(5)
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .gpx, defaultFilename: exportFileName) { result in
            if case .failure(let error) = result {
                exportErrorMessage = error.localizedDescription
                isShowingExportError = true
            }
        }
        .alert("Rename scenario", isPresented: $isShowingRenameAlert) {
            TextField("Name", text: $newName)
            Button("Rename") {
                if let renamingRouteID {
                    locationsController.renameRoute(renamingRouteID, to: newName)
                }
            }
            Button("Cancel", role: .cancel) { }
        }
        .alert("Couldn't export GPX file", isPresented: $isShowingExportError) {
            Button("OK") { }
        } message: {
            Text(exportErrorMessage)
        }
    }

    private func selectionChanged() {
        didJustSelectScenario = selectedScenario != nil
        onSelectionChange()
    }

    /// Clicking a scenario that was already selected deselects it.
    /// The table selects a row when the mouse goes down, before this runs when it goes up, so the click that selected it is skipped.
    private func deselectIfAlreadySelected(_ scenario: LocationScenario) {
        guard didJustSelectScenario == false else {
            didJustSelectScenario = false
            return
        }

        guard selectedScenario == scenario.id else { return }

        selectedScenario = nil
        onSelectionChange()
    }
}
