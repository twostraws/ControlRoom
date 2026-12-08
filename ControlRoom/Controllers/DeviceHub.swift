//
//  DeviceHub.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit

/// Opens devices in Device Hub, the app inside Xcode 27 that shows a device's screen live and lets
/// you control it from the Mac. Xcode 27 no longer includes the Simulator app; Device Hub replaces it.
///
/// Device Hub handles `devices://` links. The format isn't documented; it was worked out from Device
/// Hub 27.2 and confirmed against a physical iPad:
/// - `devices://device/open?id=<identifier>` opens the device's own window with its live screen.
/// - `devices://manage/select?id=<identifier>` selects the device in the main Device Hub window.
///
/// `<identifier>` can be the hardware UDID or the CoreDevice identifier. Device Hub accepts a link for a
/// device it can't find without reporting anything back, so there is no failure to detect here.
enum DeviceHub {
    /// Whether an app that handles Device Hub links is installed, which means Xcode 27 or later.
    static var isAvailable: Bool {
        guard let url = openURL(forDeviceID: "") else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
    }

    /// True when the Simulator app is gone and Device Hub is there to show simulators instead, as in Xcode 27.
    static var replacesSimulatorApp: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator") == nil && isAvailable
    }

    /// The link that opens a device's live window.
    static func openURL(forDeviceID deviceID: String) -> URL? {
        url(host: "device", action: "open", deviceID: deviceID)
    }

    /// The link that selects a device in Device Hub's main window.
    static func selectURL(forDeviceID deviceID: String) -> URL? {
        url(host: "manage", action: "select", deviceID: deviceID)
    }

    /// Opens the device's live window in Device Hub, launching Device Hub if needed.
    @discardableResult
    static func open(deviceID: String) -> Bool {
        guard let url = openURL(forDeviceID: deviceID) else { return false }
        return NSWorkspace.shared.open(url)
    }

    private static func url(host: String, action: String, deviceID: String) -> URL? {
        var components = URLComponents()
        components.scheme = "devices"
        components.host = host
        components.path = "/" + action
        components.queryItems = [URLQueryItem(name: "id", value: deviceID)]
        return components.url
    }
}
