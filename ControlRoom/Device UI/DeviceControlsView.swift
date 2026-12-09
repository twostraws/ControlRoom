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

/// The screenshot and recording rows of a device's System tab, laid out like the simulator's.
struct DeviceCaptureRows: View {
    @ObservedObject var controls: DeviceControls

    /// The same settings the simulator captures use, so the file type menus stay in step.
    @AppStorage("captureSettings") private var captureSettings = CaptureSettings(imageFormat: .png, videoFormat: .h264, display: .internal, mask: .ignored, saveURL: .desktop)

    var body: some View {
        LabeledContent("Screenshot:") {
            HStack {
                Button("Take Screenshot", action: controls.takeScreenshot)
                    .disabled(controls.isTakingScreenshot)

                Picker("Screenshot file type", selection: $captureSettings.imageFormat) {
                    ForEach(SimCtl.IO.ImageFormat.allCases, id: \.self) { format in
                        Text(format.rawValue.uppercased()).tag(format)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("The file type screenshots are saved as")

                if controls.isTakingScreenshot {
                    ProgressView()
                        .controlSize(.small)
                } else if let url = controls.lastScreenshotURL {
                    saved(url)
                }
            }
        }

        LabeledContent("Recording:") {
            HStack {
                recordingButton

                Picker("Recording file type", selection: $captureSettings.videoFormat) {
                    ForEach(SimCtl.IO.VideoFormat.all, id: \.self) { format in
                        if format == .divider {
                            Divider()
                        } else {
                            Text(format.name).tag(format)
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
                // The file type is fixed when a recording starts.
                .disabled(controls.recordingState != .idle)
                .help("The file type recordings are saved as")

                recordingStatus
            }
        }
    }

    @ViewBuilder private var recordingButton: some View {
        switch controls.recordingState {
        case .idle:
            Button("Start Recording", action: controls.startRecording)
                .help("Records the device’s screen. The device must be connected by cable. The first time, macOS asks for camera access, which is how it treats a device’s screen.")
        case .starting:
            Button("Stop", action: controls.stopRecording)
        case .recording:
            Button("Stop Recording", action: controls.stopRecording)
        case .stopping:
            Button("Stop Recording", action: controls.stopRecording)
                .disabled(true)
        }
    }

    @ViewBuilder private var recordingStatus: some View {
        switch controls.recordingState {
        case .idle:
            if let url = controls.lastRecordingURL {
                saved(url)
            }
        case .starting:
            ProgressView()
                .controlSize(.small)
            Text("Starting… macOS may ask for camera access.")
                .foregroundColor(.secondary)
                .font(.caption)
        case .recording(let since):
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
            Text("Saving the recording…")
                .foregroundColor(.secondary)
                .font(.caption)
        }
    }

    private func saved(_ url: URL) -> some View {
        Group {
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

    /// Minutes and seconds since the recording began, e.g. "1:07".
    static func elapsedText(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// The appearance, orientation and clipboard rows of a device's System tab.
struct DeviceSettingsRows: View {
    @ObservedObject var controls: DeviceControls

    var body: some View {
        LabeledContent("Appearance:") {
            HStack {
                Picker("Appearance", selection: appearance) {
                    ForEach(DeviceCtl.UserInterfaceStyle.allCases) { style in
                        Text(style.displayName).tag(Optional(style))
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(controls.appearance == nil || controls.isChangingAppearance)

                Button("Refresh", action: controls.refresh)
                    .disabled(controls.isLoading)
                    .help("Read the appearance and orientation from the device again")

                if controls.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }

        LabeledContent("Orientation:") {
            HStack {
                Picker("Orientation", selection: orientation) {
                    ForEach(DeviceCtl.Orientation.allCases) { orientation in
                        Text(orientation.displayName).tag(Optional(orientation))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(controls.orientation == nil)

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

                if controls.isOrientationLocked {
                    Text("Orientation Lock is on, so apps may not follow.")
                        .foregroundColor(.secondary)
                        .font(.caption)
                }
            }
            .disabled(controls.isChangingOrientation)
        }

        LabeledContent("Copy pasteboard:") {
            HStack {
                Button("Device → Mac", action: controls.copyClipboardFromDevice)
                    .help("Replaces what is on this Mac’s clipboard")
                Button("Mac → Device", action: controls.sendClipboardToDevice)

                if controls.isTransferringClipboard {
                    ProgressView()
                        .controlSize(.small)
                } else if let clipboardMessage = controls.clipboardMessage {
                    Text(clipboardMessage)
                        .foregroundColor(.secondary)
                        .font(.caption)
                }
            }
            .disabled(controls.isTransferringClipboard)
        }

        if let errorMessage = controls.errorMessage {
            LabeledContent("") {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }
        }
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
