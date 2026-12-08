//
//  AppView.swift
//  ControlRoom
//
//  Created by Paul Hudson on 12/02/2020.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import SwiftUI
import Combine
import AppKit

// swiftlint:disable file_length

/// Controls features relating to one specific app.
struct DeviceAppView: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var deepLinks: DeepLinksController

    @AppStorage("CRApps_ShowSystemApps") private var shouldShowSystemApps = true
    @AppStorage("CRApps_LastBundleID") private var lastBundleID = ""
    @AppStorage("CRApps_LastOpenURL") private var lastOpenURL = ""
    @AppStorage("CRApps_RestartBeforeOpenURL") private var shouldRestartAppBeforeOpeningURL = false
    @State private var applications: [Application] = []
    @State private var allApplications: [Application] = []
    @State private var appsCancellable: AnyCancellable?
    @State private var cancellables = Set<AnyCancellable>()
    @State private var currentAppIcon: NSImage?
    @StateObject private var fileBrowser = DeviceFileBrowser()
    /// Which files the browser shows: the selected app's data, an app group's shared container, or the device's crash logs.
    @State private var fileLocation = FileLocation.appData
    /// The app group last browsed, e.g. `group.com.example.shared`.
    @AppStorage("CRDevice_AppGroupID") private var appGroupID = ""
    /// The app groups devicectl reports for this device's apps. Empty until loaded, or if it can't list them.
    @State private var appGroups: [DeviceCtl.AppGroup] = []
    @State private var appGroupsCancellable: AnyCancellable?
    /// True while an app group identifier is being typed in instead of picked from `appGroups`.
    @State private var isTypingAppGroup = false

    let device: DeviceCtl.Device

    /// The selected application we want to manipulate.
    private var selectedApplication: Application {
        applications.first(where: { $0.bundleIdentifier == lastBundleID })
            ?? .default
    }

    private var visibleApplications: [Application] {
        applications
            .filter { $0.type == .user || $0.isFilesApp || shouldShowSystemApps }
            .sorted()
    }

    private var currentApplication: Application {
        visibleApplications.first(where: { $0.bundleIdentifier == lastBundleID }) ?? .default
    }

    private var isApplicationSelected: Bool {
        currentApplication.bundleIdentifier.isNotEmpty
    }

    private var supportsFileOperations: Bool {
        currentApplication.type == .user || currentApplication.isFilesApp
    }

    /// The current permission option the user has selected to grant, reset, or revoke.
    @State private var resetPermission: SimCtl.Privacy.Permission = .all

    /// If true shows the uninstall confirmation alert.
    @State private var shouldShowUninstallConfirmationAlert: Bool = false

    init(device: DeviceCtl.Device) {
        self.device = device
    }

    var body: some View {
        GeometryReader { proxy in
            // The files section stretches to fill a tall window. In a window too short to fit
            // everything, the content keeps its minimum height and the tab scrolls instead of clipping.
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    applicationSection
                    filesSection
                }
                .padding()
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
            }
        }
        .tabItem {
            Label("App", systemImage: "app")
        }
        .onAppear {
            loadApplications()
        }
        .onChange(of: shouldShowSystemApps) { _ in
            loadApplications()
        }
        .onChange(of: lastBundleID) { _ in
            loadCurrentAppIcon()
            chooseAppGroup()
            syncFileBrowser()
        }
        .onChange(of: fileLocation) { _ in
            chooseAppGroup()
            syncFileBrowser()
        }
        .onChange(of: appGroupID) { newValue in
            // A group picked from the list opens straight away. A typed one waits for Return or the Open button.
            if appGroups.contains(where: { $0.identifier == newValue }) { syncFileBrowser() }
        }
        .onChange(of: isTypingAppGroup) { isTyping in
            if isTyping == false { syncFileBrowser() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .deviceAppInstallDidFinish)) { notification in
            guard let installedDeviceID = notification.object as? String, installedDeviceID == device.udid else { return }
            let previousBundleIDs = Set(applications.map(\.bundleIdentifier))
            let preferredBundleID = notification.userInfo?[DeviceAppInstallNotification.bundleIdentifierKey] as? String
            loadApplications(preferredBundleID: preferredBundleID, previousBundleIDs: previousBundleIDs)
        }
        .alert(isPresented: $shouldShowUninstallConfirmationAlert) {
            Alert(title: Text("Are you sure you want to permanently delete \(currentApplication.displayName)"),
                  message: Text("You can’t undo this action."),
                  primaryButton: .destructive(Text("Delete the app"), action: uninstallApp),
                  secondaryButton: .default(Text("Cancel")))
        }
    }

    private var applicationSection: some View {
        GroupBox {
            applicationPickerRow
            applicationSummaryRow
            applicationDeepLinkRow
        }
    }

    private var applicationPickerRow: some View {
        HStack {
            Picker("Application:", selection: $lastBundleID) {
                ForEach(visibleApplications, id: \.bundleIdentifier) { application in
                    Text("\(application.displayName) – \(application.bundleIdentifier)")
                        .tag(application.bundleIdentifier)
                }
            }
            .pickerStyle(.menu)

            Toggle("Show system apps", isOn: $shouldShowSystemApps)
        }
    }

    private var applicationSummaryRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSummaryView(application: currentApplication, iconOverride: currentAppIcon)

            HStack {
                Button("Launch", action: launchApp)
                Button("Terminate", action: terminateApp)
            }

            HStack {
                Button("Restart", action: restartApp)
                Button("Uninstall", action: confirmDeleteApp)
            }
            .disabled(currentApplication == .default)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var applicationDeepLinkRow: some View {
        VStack(alignment: .leading, spacing: 10) {

            VStack(alignment: .leading, spacing: 8) {
                TextField("Open URL:", text: $lastOpenURL, prompt: Text("Enter the URL or deep link you want to open"))
                HStack {
                    Button("Open in App", action: openURLInSelectedApp)
                        .disabled(!isApplicationSelected || lastOpenURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Open in Safari", action: openURLInSafari)
                        .disabled(lastOpenURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Menu("Saved Links") {
                        ForEach(deepLinks.links) { link in
                            Menu(link.name) {
                                Button("Open in App") { openInSelectedApp(link) }
                                    .disabled(!isApplicationSelected)
                                Button("Open in Safari") { openInSafari(link) }
                            }
                        }

                        if deepLinks.links.isEmpty == false {
                            Divider()
                        }

                        Button("Customize…") {
                            UIState.shared.currentSheet = .deepLinkEditor
                        }
                    }
                }
            }

            Toggle("Restart app first", isOn: $shouldRestartAppBeforeOpeningURL)
                .disabled(!isApplicationSelected)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filesSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Show:", selection: $fileLocation) {
                        ForEach(FileLocation.allCases) { location in
                            Text(location.title).tag(location)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()

                    if fileLocation == .appGroup {
                        DeviceAppGroupPicker(groups: appGroups, groupID: $appGroupID, isTyping: $isTypingAppGroup, open: syncFileBrowser)
                    }
                }

                DeviceFileBrowserView(browser: fileBrowser)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } label: {
            Label("Files", systemImage: "folder")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension DeviceAppView {
    /// Launches the currently selected app.
    func launchApp() {
        DeviceCtl.launch(device.udid, appID: lastBundleID)
    }

    func openURLInSelectedApp() {
        let trimmedURL = lastOpenURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedURL.isNotEmpty, isApplicationSelected else { return }

        var options: [DeviceCtl.Launch.Option] = []

        if shouldRestartAppBeforeOpeningURL {
            options.append(.terminateExisting)
        }

        DeviceCtl.openURL(device.udid, url: trimmedURL, appID: lastBundleID, options: options)
    }

    func openURLInSafari() {
        let trimmedURL = lastOpenURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedURL.isNotEmpty else { return }

        DeviceCtl.openURL(device.udid, url: trimmedURL)
    }

    func openInSelectedApp(_ link: DeepLink) {
        lastOpenURL = link.url.absoluteString
        openURLInSelectedApp()
    }

    func openInSafari(_ link: DeepLink) {
        lastOpenURL = link.url.absoluteString
        openURLInSafari()
    }

    /// Terminates the currently selected app.
    func terminateApp() {
        DeviceCtl.findPid(for: lastBundleID, on: device.udid)
            .sink(receiveCompletion: { completion in
                if case .failure(let error) = completion {
                    print("❌ Failed to find PID for \(self.lastBundleID): \(error)")
                }
            }, receiveValue: { pid in
                guard let pid = pid else {
                    print("⚠️ No running process found for \(self.lastBundleID)")
                    return
                }
                print("🔪 Terminating process \(pid) for \(self.lastBundleID)")
                DeviceCtl.terminate(self.device.udid, pid: pid)
            })
            .store(in: &cancellables)
    }

    /// Terminates the currently selected app, then restarts it immediately.
    func restartApp() {
        DeviceCtl.findPid(for: lastBundleID, on: device.udid)
            .sink(receiveCompletion: { completion in
                if case .failure(let error) = completion {
                    print("❌ Failed to find PID for \(self.lastBundleID): \(error)")
                }
            }, receiveValue: { pid in
                guard let pid = pid else {
                    print("⚠️ No running process found for \(self.lastBundleID), launching instead")
                    self.launchApp()
                    return
                }
                print("🔄 Restarting process \(pid) for \(self.lastBundleID)")
                DeviceCtl.terminate(self.device.udid, pid: pid) { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        self.launchApp()
                    }
                }
            })
            .store(in: &cancellables)
    }

    /// Shows a confirmation alert asking the user if they are sure they want to delete the selected app.
    func confirmDeleteApp() {
        shouldShowUninstallConfirmationAlert = true
    }

    /// Removes the identified app from the device.
    func uninstallApp() {
        DeviceCtl.uninstall(device.udid, appID: selectedApplication.bundleIdentifier)
    }

    /// Loads the list of applications from the device using devicectl.
    private func loadApplications(preferredBundleID: String? = nil, previousBundleIDs: Set<String>? = nil) {
        print("📱 Loading applications for device: \(device.udid)")
        appsCancellable = DeviceCtl.listApplications(device.udid, includeAllApps: shouldShowSystemApps)
            .catch { error -> Just<DeviceCtl.ApplicationsList> in
                print("⚠️ Error loading applications: \(error)")
                return Just(DeviceCtl.ApplicationsList(apps: []))
            }
            .map { appsList -> [Application] in
                let apps = appsList.apps.compactMap(Application.init)
                print("✅ Loaded \(apps.count) applications from devicectl")
                return apps
            }
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { completion in
                print("🏁 Applications load completed: \(completion)")
            }, receiveValue: { apps in
                print("📦 Received \(apps.count) applications in view")
                self.allApplications = apps
                self.applications = apps

                self.selectPreferredApplication(from: apps, preferredBundleID: preferredBundleID, previousBundleIDs: previousBundleIDs)
                self.loadCurrentAppIcon()
                self.syncFileBrowser()
            })

        loadAppGroups()
    }

    /// Asks the device which app groups its apps belong to. Without an answer the identifier has to be typed in.
    private func loadAppGroups() {
        appGroupsCancellable = DeviceCtl.listAppGroups(device.udid)
            .replaceError(with: [])
            .receive(on: DispatchQueue.main)
            .sink { groups in
                self.appGroups = groups
                self.chooseAppGroup()
            }
    }

    /// Picks the app group to browse once the list is known, or when the selected app or location changes.
    private func chooseAppGroup() {
        guard fileLocation == .appGroup else { return }

        let current = appGroupID.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferred = DeviceAppGroupPicker.preferredGroupID(current: current, isTyping: isTypingAppGroup, selectedBundleID: lastBundleID, groups: appGroups)

        if preferred != appGroupID {
            appGroupID = preferred
        }
    }

    private func loadCurrentAppIcon() {
        guard currentApplication.bundleIdentifier.isNotEmpty else {
            currentAppIcon = nil
            return
        }

        currentAppIcon = nil
        DeviceCtl.fetchAppIcon(device.udid, appBundleId: currentApplication.bundleIdentifier) { image in
            guard self.currentApplication.bundleIdentifier == self.lastBundleID else { return }
            self.currentAppIcon = image
        }
    }

    private func selectPreferredApplication(from apps: [Application], preferredBundleID: String?, previousBundleIDs: Set<String>?) {
        if let preferredBundleID, apps.contains(where: { $0.bundleIdentifier == preferredBundleID }) {
            lastBundleID = preferredBundleID
            return
        }

        if let previousBundleIDs {
            let newApplications = apps.filter { !previousBundleIDs.contains($0.bundleIdentifier) }

            if newApplications.count == 1, let newApplication = newApplications.first {
                lastBundleID = newApplication.bundleIdentifier
                return
            }
        }

        if apps.contains(where: { $0.bundleIdentifier == lastBundleID }) {
            return
        }

        lastBundleID = apps.first?.bundleIdentifier ?? ""
    }

    /// Points the file browser at the chosen location. Choosing what is already showing keeps its place.
    private func syncFileBrowser() {
        switch fileLocation {
        case .appData:
            showAppData()
        case .appGroup:
            let groupID = appGroupID.trimmingCharacters(in: .whitespacesAndNewlines)

            guard groupID.isNotEmpty else {
                fileBrowser.showNothing(reason: "Enter an app group identifier, then click Open. It looks like group.com.example.shared and is listed in the app’s entitlements.")
                return
            }

            fileBrowser.show(
                .live(deviceID: device.udid, domain: .appGroupDataContainer(groupID), canWriteToRoot: true),
                id: device.udid + "|group|" + groupID,
                title: groupID,
                unreadableExplanation: "Can’t read that app group. Check the identifier, and that a development build using the group is installed."
            )
        case .crashLogs:
            fileBrowser.show(
                .live(deviceID: device.udid, domain: .systemCrashLogs, canWriteToRoot: false, isReadOnly: true),
                id: device.udid + "|crashlogs",
                title: "Crash Logs",
                unreadableExplanation: "Can’t read the device’s crash logs."
            )
        }
    }

    private func showAppData() {
        let application = currentApplication

        guard application.bundleIdentifier.isNotEmpty else {
            fileBrowser.showNothing()
            return
        }

        guard supportsFileOperations else {
            fileBrowser.showNothing(reason: "Only development builds and the Files app share their files.")
            return
        }

        fileBrowser.show(
            .live(deviceID: device.udid, domain: .appDataContainer(application.bundleIdentifier), canWriteToRoot: false),
            id: device.udid + "|" + application.bundleIdentifier,
            title: application.displayName,
            unreadableExplanation: "Can’t read this app’s files. Only development builds and the Files app share their data container."
        )
    }
}

private extension DeviceAppView {
    /// The places on a device that the file browser can show.
    enum FileLocation: String, CaseIterable, Identifiable {
        case appData
        case appGroup
        case crashLogs

        var id: String { rawValue }

        var title: String {
            switch self {
            case .appData: return "App Data"
            case .appGroup: return "App Group"
            case .crashLogs: return "Crash Logs"
            }
        }
    }
}

extension Notification.Name {
    static let deviceAppInstallDidFinish = Notification.Name("deviceAppInstallDidFinish")
}

enum DeviceAppInstallNotification {
    static let bundleIdentifierKey = "bundleIdentifier"
}

struct DeviceAppView_Previews: PreviewProvider {
    static var previews: some View {
        DeviceAppView(device: .preview)
            .environmentObject(Preferences())
            .environmentObject(DeepLinksController())
    }
}
// swiftlint:enable file_length
