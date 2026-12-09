//
//  DeviceProcessesView.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import SwiftUI

/// Lists what is running on a physical device and lets one process be stopped.
struct DeviceProcessesView: View {
    @StateObject private var model: DeviceProcesses

    init(device: DeviceCtl.Device) {
        _model = StateObject(wrappedValue: DeviceProcesses(client: .live(deviceID: device.udid)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("Apps only", isOn: $model.showsAppsOnly)
                    .help("Hide daemons and app extensions")

                TextField("Filter", text: $model.filter, prompt: Text("Filter by name, path or PID"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)

                Spacer()

                if model.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }

                Button(action: model.refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .labelStyle(.iconOnly)
                .disabled(model.isLoading)
                .help("List the running processes again")
            }

            Table(model.visibleProcesses, selection: $model.selection, sortOrder: $model.sortOrder) {
                TableColumn("Name", value: \.name)
                    .width(min: 120, ideal: 200)

                TableColumn("PID", value: \.pid) { process in
                    Text(String(process.pid))
                        .monospacedDigit()
                }
                .width(min: 50, ideal: 70, max: 90)

                TableColumn("Path", value: \.path) { process in
                    Text(process.path)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(process.path)
                }
            }
            .frame(minHeight: 200, maxHeight: .infinity)

            HStack(spacing: 8) {
                Button("Quit Process…", action: model.requestTermination)
                    .disabled(model.canTerminate == false)

                if model.isTerminating {
                    ProgressView()
                        .controlSize(.small)
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .lineLimit(2)
                        .textSelection(.enabled)
                } else if let statusMessage = model.statusMessage {
                    Text(statusMessage)
                }

                Spacer()

                Text(countSummary)
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
        .tabItem {
            Label("Processes", systemImage: "cpu")
        }
        .onAppear(perform: model.refresh)
        .alert(model.pendingTermination.map { "Quit “\($0.name)”?" } ?? "", isPresented: isConfirmingTermination, presenting: model.pendingTermination) { _ in
            Button("Quit") { model.confirmTermination(force: false) }
            Button("Force Quit", role: .destructive) { model.confirmTermination(force: true) }
            Button("Cancel", role: .cancel, action: model.cancelTermination)
        } message: { process in
            Text("Process \(String(process.pid)) on the device will be stopped. Anything it hasn’t saved may be lost. Force Quit stops it without letting it clean up.")
        }
    }

    private var countSummary: String {
        let shown = model.visibleProcesses.count
        let total = model.processes.count

        return shown == total ? "\(total) processes" : "\(shown) of \(total) processes"
    }

    private var isConfirmingTermination: Binding<Bool> {
        Binding(
            get: { model.pendingTermination != nil },
            set: { isPresented in
                if isPresented == false {
                    model.cancelTermination()
                }
            }
        )
    }
}

#if DEBUG
struct DeviceProcessesView_Previews: PreviewProvider {
    static var previews: some View {
        DeviceProcessesView(device: .preview)
            .frame(width: 700, height: 420)
    }
}
#endif
