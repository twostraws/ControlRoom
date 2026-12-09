//
//  SystemView.swift
//  ControlRoom
//
//  Created by Paul Hudson on 12/02/2020.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import CoreLocation
import SwiftUI

/// Controls system-wide settings such as time and appearance.
struct SystemView: View {
    let simulator: Simulator

    /// Takes screenshots and records video. Owned by the control view, so a recording carries on while another tab is showing.
    @ObservedObject var captureController: CaptureController

    /// The capture settings shared with the Settings window, so a file type chosen here is the one used everywhere.
    @AppStorage("captureSettings") private var captureSettings = CaptureSettings(imageFormat: .png, videoFormat: .h264, display: .internal, mask: .ignored, saveURL: .desktop)

    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var deepLinks: DeepLinksController
    @EnvironmentObject var monitor: MonitorController

    @AppStorage("CRApps_LastOpenURL") private var lastOpenURL = ""
    @AppStorage("CRApps_LastCertificateFilePath") private var lastCertificateFilePath = ""

    /// The current state of logging.
    @State private var isLoggingEnabled = false

    /// Whether the user is currently hovering over the area to copy files.
	@State private var dropHovering: Bool = false

    var body: some View {
        ScrollView {
            Form {
                controlsSection

                // Names, identifiers and folders are worth copying or opening whether or not the simulator is running.
                Section {
                    LabeledContent("Device:") {
                        Text("\(simulator.name) – \(simulator.runtime?.description ?? "Unknown OS")")
                    }
                    .copyable("\(simulator.name) – \(simulator.runtime?.description ?? "Unknown OS")", named: "Device")

                    LabeledContent("Device ID:") {
                        Text(simulator.udid)
                    }
                    .padding(.vertical, 5)
                    .copyable(simulator.udid, named: "Device ID")

                    LabeledContent("Root path:") {
                        Text(simulator.urlForFilePath(.root).relativePath)
                            .truncationMode(.head)
                    }
                    .copyable(simulator.urlForFilePath(.root).relativePath, named: "Root Path")

                    HStack {
                        Spacer()
                        Button("Open in Finder", action: { openInFinder(.root) })
                        Button("Open in Terminal", action: { openInTerminal(.root) })
                    }

                    LabeledContent("Files path:") {
                        VStack(alignment: .leading) {
                            Text(simulator.urlForFilePath(.files).relativePath)
                                .copyable(simulator.urlForFilePath(.files).relativePath, named: "Files Path")

                            HStack(alignment: .bottom) {
                                Text(dropHovering ? "Drop to copy" : "Drag files here to copy").font(.caption)
                                Spacer()
                                Button("Open in Finder") { openInFinder(.files) }
                                Button("Open in Terminal") { openInTerminal(.files) }
                            }
                        }
                        .padding(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(dropHovering ? Color.accentColor : Color.gray, lineWidth: 1)
                        )
                        .onDrop(of: [.fileURL], isTargeted: $dropHovering) { providers in
                            return simulator.copyFilesFromProviders(providers, toFilePath: .files)
                        }
                    }
                    .padding(.vertical, 5)
                }

                // Everything below acts on a running simulator.
                Group {
                    Spacer()
                        .frame(height: 40)

                    HStack {
                        TextField("Open URL:", text: $lastOpenURL, prompt: Text("Enter the URL or deep link you want to open"))
                        Button("Open", action: openURL)
                        Menu("Saved Links") {
                            ForEach(deepLinks.links) { link in
                                Button(link.name) { open(link) }
                            }

                            if deepLinks.links.isEmpty == false {
                                Divider()
                            }

                            Button("Customize…") {
                                UIState.shared.currentSheet = .deepLinkEditor
                            }
                        }
                        .frame(width: 120)
                    }

                    HStack {
                        TextField("Root certificate:", text: $lastCertificateFilePath, prompt: Text("Enter the full path to a trusted root certificate"))
                        Button("Add", action: addRootCertificate)
                    }

                    Spacer()
                        .frame(height: 40)

                    LabeledContent("Data:") {
                        HStack {
                            Button("Trigger iCloud Sync", action: triggerSync)
                            Button("Reset Keychain", action: resetKeychain)
                            Button("Erase", action: eraseDevice)
                        }
                    }

                    Group {
                        Section {
                            LabeledContent("Copy pasteboard:") {
                                HStack {
                                    Button("Simulator → Mac", action: copyPasteboardToMac)
                                    Button("Mac → Simulator", action: copyPasteboardToSim)
                                }
                            }
                        }
                    }

                    LabeledContent("Logging:") {
                        HStack {
                            if isLoggingEnabled {
                                Button("Disable Logging", action: updateLogging)
                                Button("Get Logs", action: getLogs)
                            } else if !isLoggingEnabled {
                                Button("Enable Logging", action: updateLogging)
                            }
                        }
                    }
                }
                .disabled(isBooted == false)
            }
            .padding()
        }
        .tabItem {
            Label("System", systemImage: "gear")
        }
        .onAppear {
            isLoggingEnabled = UserDefaults.standard.bool(forKey: "\(simulator.udid).logging")
        }
    }

    private var isBooted: Bool {
        simulator.state == .booted
    }

    /// Power, screenshot and recording. These used to be buttons in the window's toolbar.
    private var controlsSection: some View {
        Section {
            LabeledContent("Simulator:") {
                HStack {
                    if DeviceHub.isAvailable {
                        Button("Open in Device Hub") { DeviceHub.open(deviceID: simulator.udid) }
                            .disabled(isBooted == false)
                            .help("See this simulator’s screen and control it")
                    }

                    if simulator.state != .booted {
                        Button("Boot", action: bootDevice)
                    }

                    if simulator.state != .shutdown {
                        Button("Shutdown", action: shutdownDevice)
                    }

                    Button(monitor.isMonitoring(simulator.udid) ? "Stop Monitoring" : "Start Monitoring") {
                        monitor.toggle(MonitorTarget(simulator: simulator))
                    }
                    .disabled(isBooted == false && monitor.isMonitoring(simulator.udid) == false)
                    .help("Keep an up-to-date picture of this simulator’s screen in the Monitor tab")
                }
            }

            Group {
                LabeledContent("Screenshot:") {
                    HStack {
                        Button("Take Screenshot") {
                            captureController.takeScreenshot(of: simulator)
                        }

                        Picker("Screenshot file type", selection: $captureSettings.imageFormat) {
                            ForEach(SimCtl.IO.ImageFormat.allCases, id: \.self) { format in
                                Text(format.rawValue.uppercased()).tag(format)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .help("The file type screenshots are saved as")
                    }
                }

                LabeledContent("Recording:") {
                    HStack {
                        if captureController.recordingProcess == nil {
                            Button("Start Recording") {
                                captureController.startRecordingVideo(of: simulator)
                            }
                        } else {
                            Button("Stop Recording", action: captureController.stopRecordingVideo)
                        }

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
                        .disabled(captureController.recordingProcess != nil)
                        .help("The file type recordings are saved as")

                        if captureController.exportProgress < 1 {
                            ProgressView(value: captureController.exportProgress)
                                .frame(width: 80)
                            Text("Saving \(captureController.exportDescription)…")
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                    }
                }
            }
            .disabled(isBooted == false)

            Spacer()
                .frame(height: 20)
        }
    }
}

extension SystemView {
    /// Launches the current device.
    func bootDevice() {
        SimCtl.boot(simulator)
    }

    /// Terminates the current device.
    func shutdownDevice() {
        SimCtl.shutdown(simulator.udid)
    }

    /// Starts an immediate iCloud sync.
    func triggerSync() {
        SimCtl.triggeriCloudSync(simulator.udid)
    }
    /// Update logging.
    func updateLogging() {
        if isLoggingEnabled {
            SimCtl.setLogging(simulator, enableLogging: false)
            isLoggingEnabled = false
        } else {
            SimCtl.setLogging(simulator, enableLogging: true)
            isLoggingEnabled = true
        }
    }
    /// Get logs.
    func getLogs() {
        SimCtl.getLogs(simulator.udid)
    }

    /// Copies the simulator's pasteboard to the Mac.
    func copyPasteboardToMac() {
        SimCtl.copyPasteboardToMac(simulator.udid)
    }

    /// Copies the Mac's pasteboard to the simulator.
    func copyPasteboardToSim() {
        SimCtl.copyPasteboardToSimulator(simulator.udid)
    }

    /// Opens a URL in the appropriate device app.
    func openURL() {
        SimCtl.openURL(simulator.udid, URL: lastOpenURL)
    }

    func addRootCertificate() {
        SimCtl.addRootCertificate(simulator.udid, filePath: lastCertificateFilePath)
    }

    /// Erases the current device.
    func eraseDevice() {
        SimCtl.erase(simulator.udid)
    }

    /// Resets the keychain on the current device
    func resetKeychain() {
        SimCtl.execute(.keychain(deviceId: simulator.udid, action: .reset))
    }

	func copyDeviceID() {
		NSPasteboard.general.declareTypes([.string], owner: nil)
		NSPasteboard.general.setString(simulator.udid, forType: .string)
	}

	func copyPath(_ filePath: Simulator.FilePathKind) {
		NSPasteboard.general.declareTypes([.string], owner: nil)
		NSPasteboard.general.setString(simulator.urlForFilePath(filePath).relativePath, forType: .string)
	}

	func openInFinder(_ filePath: Simulator.FilePathKind) {
		simulator.open(filePath)
	}

	func openInTerminal(_ filePath: Simulator.FilePathKind) {
        guard preferences.terminalAppPath.isNotEmpty else { return }

        let terminalUrl = URL(fileURLWithPath: preferences.terminalAppPath) as CFURL
		let unmanagedTerminalUrl = Unmanaged<CFURL>.passUnretained(terminalUrl)
		let folderUrl = simulator.urlForFilePath(filePath)
		let unmanagedFolderUrl = Unmanaged<CFArray>.passRetained([folderUrl] as CFArray)

		let launchSpec = LSLaunchURLSpec(appURL: unmanagedTerminalUrl, itemURLs: unmanagedFolderUrl, passThruParams: nil, launchFlags: [], asyncRefCon: nil)

		_ = withUnsafePointer(to: launchSpec) { (pointer: UnsafePointer<LSLaunchURLSpec>) in
			LSOpenFromURLSpec(pointer, nil)
		}
	}

    func open(_ link: DeepLink) {
        SimCtl.openURL(simulator.udid, URL: link.url.absoluteString)
    }
}

struct SystemView_Previews: PreviewProvider {
    static var previews: some View {
		let preferences = Preferences()

		SystemView(simulator: .example, captureController: CaptureController())
			.environmentObject(preferences)
			.environmentObject(DeepLinksController())
			.environmentObject(MonitorController())
			.environmentObject(ToastCenter())
    }
}

extension SimCtl.UI.Appearance {
    var displayName: String {
        rawValue.capitalized
    }
}
