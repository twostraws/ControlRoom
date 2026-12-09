//
//  DeviceControlsView.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit
import CoreLocation
import SwiftUI

/// Screenshot, screen recording, appearance, orientation and clipboard controls for a physical device.
struct DeviceControlsView: View {
    @StateObject private var controls: DeviceControls

    init(device: DeviceCtl.Device) {
        _controls = StateObject(wrappedValue: DeviceControls(
            client: .live(deviceID: device.udid, deviceName: device.name),
            screenshotDestination: {
                // Same folder and naming as simulator screenshots. devicectl only writes PNG.
                CaptureController().makeScreenshotFilename(format: .png)
            },
            recordingDestination: {
                // Same folder and naming as simulator recordings, but a QuickTime movie, which is what the recorder writes.
                let capture = CaptureController()
                let name = capture.makeVideoFilename().replacingOccurrences(of: ".mp4", with: ".mov")
                return capture.settings.saveURL.url.appendingPathComponent(name)
            }
        ))
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Button("Take Screenshot", action: controls.takeScreenshot)
                        .disabled(controls.isTakingScreenshot)

                    if controls.isTakingScreenshot {
                        ProgressView()
                            .controlSize(.small)
                    } else if let url = controls.lastScreenshotURL {
                        Text("Saved \(url.lastPathComponent)")
                            .foregroundColor(.secondary)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .controlSize(.small)
                    }
                }

                recordingRow
            } header: {
                header("Screen")
            }

            Section {
                Picker("Appearance:", selection: appearance) {
                    ForEach(DeviceCtl.UserInterfaceStyle.allCases) { style in
                        Text(style.displayName).tag(Optional(style))
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(controls.appearance == nil || controls.isChangingAppearance)
            } header: {
                header("Appearance")
            }

            Section {
                Picker("Orientation:", selection: orientation) {
                    ForEach(DeviceCtl.Orientation.allCases) { orientation in
                        Text(orientation.displayName).tag(Optional(orientation))
                    }
                }
                .fixedSize()
                .disabled(controls.orientation == nil || controls.isChangingOrientation)

                HStack {
                    Button {
                        controls.rotate(.left)
                    } label: {
                        Label("Rotate Left", systemImage: "rotate.left")
                    }

                    Button {
                        controls.rotate(.right)
                    } label: {
                        Label("Rotate Right", systemImage: "rotate.right")
                    }
                }
                .disabled(controls.isChangingOrientation)

                if controls.isOrientationLocked {
                    Text("Orientation Lock is on, so apps on the device may not follow.")
                        .foregroundColor(.secondary)
                        .font(.caption)
                }
            } header: {
                header("Orientation")
            }

            Section {
                HStack(spacing: 8) {
                    Button("Send Mac Clipboard to Device", action: controls.sendClipboardToDevice)
                    Button("Copy Device Clipboard to Mac", action: controls.copyClipboardFromDevice)
                        .help("Replaces what is on this Mac’s clipboard")

                    if controls.isTransferringClipboard {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .disabled(controls.isTransferringClipboard)

                if let clipboardMessage = controls.clipboardMessage {
                    Text(clipboardMessage)
                        .foregroundColor(.secondary)
                        .font(.caption)
                }
            } header: {
                header("Clipboard")
            }

            HStack(spacing: 8) {
                Button("Refresh", action: controls.refresh)
                    .disabled(controls.isLoading)
                    .help("Read the appearance and orientation from the device again")

                if controls.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let errorMessage = controls.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
        .tabItem {
            Label("Controls", systemImage: "slider.horizontal.3")
        }
        .onAppear(perform: controls.refresh)
    }

    private var recordingRow: some View {
        HStack(spacing: 8) {
            switch controls.recordingState {
            case .idle:
                Button("Record Screen", action: controls.startRecording)
                    .help("Records the device’s screen to a movie. The device must be connected by cable. The first time, macOS asks for camera access, which is how it treats a device’s screen.")

                if let url = controls.lastRecordingURL {
                    Text("Saved \(url.lastPathComponent)")
                        .foregroundColor(.secondary)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .controlSize(.small)
                }
            case .starting:
                Button("Stop", action: controls.stopRecording)
                ProgressView()
                    .controlSize(.small)
                Text("Starting… macOS may ask for camera access.")
                    .foregroundColor(.secondary)
                    .font(.caption)
            case .recording(let since):
                Button("Stop Recording", action: controls.stopRecording)
                Image(systemName: "record.circle.fill")
                    .foregroundColor(.red)
                    .accessibilityHidden(true)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(Self.elapsedText(from: since, to: context.date))
                        .monospacedDigit()
                }
            case .stopping:
                ProgressView()
                    .controlSize(.small)
                Text("Saving the movie…")
                    .foregroundColor(.secondary)
                    .font(.caption)
            }
        }
    }

    /// Minutes and seconds since the recording began, e.g. "1:07".
    static func elapsedText(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title2)
            .fontWeight(.semibold)
    }

    private var appearance: Binding<DeviceCtl.UserInterfaceStyle?> {
        Binding(
            get: { controls.appearance },
            set: { newValue in
                if let newValue {
                    controls.setAppearance(newValue)
                }
            }
        )
    }

    private var orientation: Binding<DeviceCtl.Orientation?> {
        Binding(
            get: { controls.orientation },
            set: { newValue in
                if let newValue {
                    controls.setOrientation(newValue)
                }
            }
        )
    }
}

/// Simulates a location on a physical device, using the same map screen as the simulators.
struct DeviceLocationView: View {
    /// Owned by the device's tab view, so the position keeps being re-sent while another tab is showing.
    @ObservedObject var simulator: DeviceLocationSimulator

    var body: some View {
        LocationPickerView(
            instructions: """
                Move the map, paste in coordinates or search for a location, then click Activate to make the device report your centered coordinate. \
                Control Room keeps re-sending it so that apps which expect fresh GPS fixes, such as moving maps, go on using it. \
                Click Stop Simulating to go back to the device’s real location.
                """,
            status: simulator.status,
            activate: simulator.activate,
            clear: simulator.stop
        )
    }
}

#if DEBUG
struct DeviceControlsView_Previews: PreviewProvider {
    static var previews: some View {
        DeviceControlsView(device: .preview)
            .frame(width: 600, height: 400)
    }
}
#endif
