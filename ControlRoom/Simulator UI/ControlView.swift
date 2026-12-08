//
//  ControlView.swift
//  ControlRoom
//
//  Created by Paul Hudson on 12/02/2020.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import SwiftUI

/// The main tab view to control simulator settings.
struct ControlView: View {
    /// Used to handle creating screenshots, videos, and GIFs.
    @StateObject private var captureController = CaptureController()

    /// Let's us watch the list of active simulators.
    @ObservedObject var controller: SimulatorsController

    let simulator: Simulator
    let applications: [Application]

    var body: some View {
        TabView {
            // Disables its own contents when the simulator isn't booted, apart from Boot and Shutdown.
            SystemView(simulator: simulator, captureController: captureController)
            SnapshotsView(simulator: simulator, controller: controller)
            Group {
                AppView(simulator: simulator, applications: applications)
                LocationView(controller: controller, simulator: simulator)
                StatusBarView(simulator: simulator)
                OverridesView(simulator: simulator)
                ColorsView()
            }
            .disabled(simulator.state != .booted)

        }
        .navigationSubtitle("\(simulator.name) – \(simulator.runtime?.name ?? "Unknown OS")")
    }
}

struct ControlView_Previews: PreviewProvider {
    static var previews: some View {
        ControlView(controller: .init(preferences: .init()),
                    simulator: .example,
                    applications: [])
            .environmentObject(Preferences())
            .environmentObject(DeepLinksController())
            .environmentObject(MonitorController())
            .environmentObject(ToastCenter())
    }
}
