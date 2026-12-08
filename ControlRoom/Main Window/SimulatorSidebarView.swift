//
//  SimulatorSidebarView.swift
//  ControlRoom
//
//  Created by Dave DeLong on 2/12/20.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import SwiftUI
import KeyboardShortcuts

/// Shows one simulator in the sidebar.
struct SimulatorSidebarView: View {
    var simulator: Simulator
    let canShowContextualMenu: Bool

    @EnvironmentObject var monitor: MonitorController

    @State private var action: Action?
    @State private var newName: String

    init(simulator: Simulator, canShowContextualMenu: Bool) {
        self.simulator = simulator
        self.canShowContextualMenu = canShowContextualMenu
        self._newName = State(initialValue: simulator.name)
    }

    var body: some View {
        // The same row the device list uses, so simulators and devices read alike.
        SidebarDeviceRow(
            statusColor: simulator.state.statusColor,
            symbolName: simulator.deviceFamily.symbolName,
            title: simulator.name,
            subtitle: simulator.sidebarSubtitle
        )
        .frame(alignment: .leading)
        .contextMenu(
            ContextMenu(shouldDisplay: canShowContextualMenu) {
                Button("\(simulator.state.menuActionName)") { performAction(.power) }
                    .disabled(!simulator.state.isActionAllowed)
                Divider()
                Button("Rename...") { action = .rename }
                Button("Clone...") { action = .clone }
                    .disabled(simulator.state == .booted)
                Button("Create snapshot...") { performAction(.createSnapshot) }
                Button("Delete...") { action = .delete }
                Divider()

                if DeviceHub.isAvailable {
                    Button("Open in Device Hub") { DeviceHub.open(deviceID: simulator.udid) }
                        .disabled(simulator.state != .booted)
                }

                Button("Open in Finder") { performAction(.openRoot) }
                Divider()
                Button(monitor.isMonitoring(simulator.udid) ? "Stop Monitoring" : "Start Monitoring") {
                    monitor.toggle(MonitorTarget(simulator: simulator))
                }
                .disabled(simulator.state != .booted && monitor.isMonitoring(simulator.udid) == false)
            }
        )
        .sheet(item: $action) { action in
            switch action {
            case .power, .openRoot, .createSnapshot:
                EmptyView()
            case .rename, .clone:
                SimulatorActionSheet(
                    icon: simulator.image,
                    message: action.sheetTitle,
                    informativeText: action.sheetMessage,
                    confirmationTitle: action.saveActionTitle,
                    confirm: { performAction(action) },
                    canConfirm: newName.isNotEmpty,
                    content: {
                        TextField("Name", text: $newName)
                    }
                )
            case .delete:
                SimulatorActionSheet(
                    icon: simulator.image,
                    message: action.sheetTitle,
                    informativeText: action.sheetMessage,
                    confirmationTitle: action.saveActionTitle,
                    confirm: { performAction(action) })
            }
        }
    }

    private func performAction(_ action: Action) {
        guard newName.isNotEmpty else { return }

        switch action {
        case .rename: SimCtl.rename(simulator.udid, name: newName)
        case .clone: SimCtl.clone(simulator.udid, name: newName)
        case .createSnapshot: SnapshotCtl.createSnapshot(deviceId: simulator.udid, snapshotName: UUID().uuidString)
        case .delete: SimCtl.delete([simulator.udid])
        case .power:
            if simulator.state == .booted {
                SimCtl.shutdown(simulator.udid)
            } else if simulator.state == .shutdown {
                SimCtl.boot(simulator)
            }
        case .openRoot:
            simulator.open(.root)
        }
    }
}

struct SimulatorSidebarView_Previews: PreviewProvider {
    static var previews: some View {
        SimulatorSidebarView(simulator: .example, canShowContextualMenu: true)
            .environmentObject(MonitorController())
    }
}

extension Simulator.State {
    /// How the state reads in the simulator list, e.g. "Booted". Nil when the state isn't known.
    var displayName: String? {
        switch self {
        case .unknown: return nil
        case .creating: return "Creating"
        case .booting: return "Booting"
        case .booted: return "Booted"
        case .shuttingDown: return "Shutting Down"
        case .shutdown: return "Shutdown"
        }
    }

    /// The dot in the simulator list: green when booted, yellow on the way up or down, gray otherwise.
    var statusColor: Color {
        switch self {
        case .booted: return .green
        case .booting, .shuttingDown, .creating: return .yellow
        case .shutdown, .unknown: return .gray
        }
    }
}

extension SimCtl.DeviceFamily {
    /// The SF Symbol that pictures this kind of simulator.
    var symbolName: String {
        switch self {
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        case .tv: return "appletv"
        case .watch: return "applewatch"
        case .visionPro: return "visionpro"
        }
    }
}

extension Simulator {
    /// The line under a simulator's name in the list, e.g. "iOS 26.3 • Booted".
    var sidebarSubtitle: String {
        [runtime?.name, state.displayName].compactMap { $0 }.joined(separator: " • ")
    }
}
