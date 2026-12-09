//
//  DeviceCtl+SubCommands.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Foundation

// swiftlint:disable file_length
extension DeviceCtl {
    struct Command: CommandLineCommand {
        let arguments: [String]
        let environmentOverrides: [String: String]?

        private init(_ components: [String], arguments: [String] = [], environmentOverrides: [String: String]? = nil) {
            self.arguments = ["devicectl"] + components + arguments
            self.environmentOverrides = environmentOverrides
        }

        static func list(_ scope: List, flags: [Flag] = []) -> Command {
            Command(scope.arguments + flags.flatMap(\.arguments))
        }

        static func deviceInfo(_ deviceId: String) -> Command {
            Command(["device", "info", deviceId])
        }

        static func pair(_ deviceId: String) -> Command {
            Command(["manage", "pair", "--device", deviceId])
        }

        static func unpair(_ deviceId: String) -> Command {
            Command(["manage", "unpair", "--device", deviceId])
        }

        static func install(_ deviceId: String, appBundle: String) -> Command {
            Command(["device", "install", "app", "--device", deviceId, appBundle])
        }

        static func uninstall(_ deviceId: String, appBundleId: String) -> Command {
            Command(["device", "uninstall", "app", "--device", deviceId, appBundleId])
        }

        static func launch(_ deviceId: String, appBundleId: String, options: [Launch.Option] = []) -> Command {
            Command(["device", "process", "launch", "--device", deviceId] + options.flatMap(\.arguments) + [appBundleId])
        }

        static func terminate(_ deviceId: String, pid: Int, options: [Terminate.Option] = []) -> Command {
            Command(["device", "process", "terminate", "--device", deviceId, "--pid", String(pid)] + options.flatMap(\.arguments))
        }

        static func listApps(_ deviceId: String, flags: [Flag] = []) -> Command {
            Command(["device", "info", "apps", "--device", deviceId] + flags.flatMap(\.arguments))
        }

        static func appIcon(_ deviceId: String, appBundleId: String, width: Int, height: Int, scale: Int = 2, allowPlaceholder: Bool = true, destination: String) -> Command {
            Command([
                "device", "info", "appIcon",
                "--device", deviceId,
                "--app-bundle-id", appBundleId,
                "--allow-placeholder", allowPlaceholder ? "true" : "false",
                "--width", String(width),
                "--height", String(height),
                "--scale", String(scale),
                "--destination", destination
            ])
        }

        static func displays(_ deviceId: String, flags: [Flag] = []) -> Command {
            Command(["device", "info", "displays", "--device", deviceId] + flags.flatMap(\.arguments))
        }

        static func lockState(_ deviceId: String, flags: [Flag] = []) -> Command {
            Command(["device", "info", "lockState", "--device", deviceId] + flags.flatMap(\.arguments))
        }

        static func openURL(_ deviceId: String, url: String, appBundleId: String? = nil, options: [Launch.Option] = []) -> Command {
            if let appBundleId, appBundleId.isNotEmpty {
                return launch(deviceId, appBundleId: appBundleId, options: [.payloadURL(url.appLaunchDeepLinkTarget)] + options)
            }

            return Command(["device", "process", "launch", "--device", deviceId, "--payload-url", url, "com.apple.mobilesafari"])
        }

        static func reboot(_ deviceId: String) -> Command {
            Command(["device", "reboot", "--device", deviceId])
        }

        static func listProcesses(_ deviceId: String, flags: [Flag] = []) -> Command {
            Command(["device", "info", "processes", "--device", deviceId] + flags.flatMap(\.arguments))
        }

        static func listFiles(_ deviceId: String, domain: FileDomain, subdirectory: String? = nil, flags: [Flag] = []) -> Command {
            var arguments = ["device", "info", "files", "--device", deviceId] + domain.arguments

            if let subdirectory, subdirectory.isNotEmpty {
                arguments += ["--subdirectory", subdirectory]
            }

            return Command(arguments + flags.flatMap(\.arguments))
        }

        /// Copies items to the device.
        ///
        /// devicectl reads `destination` differently depending on the number of sources. With one source
        /// it is the final path of that item, and an existing folder at that path is replaced. With several
        /// sources it is the folder the items are merged into. Use `upload` to get this right.
        ///
        /// `--remove-existing-content` is always passed as false, and there is deliberately no way to turn
        /// it on. When true, devicectl erases the entire domain before copying, not just the destination
        /// folder. Verified with Xcode 26.2 on an app data container: re-uploading `Documents/x` with it
        /// removed the app's preferences, saved state, `tmp` contents and the rest of `Documents`.
        static func copyTo(_ deviceId: String, domain: FileDomain, sourcePaths: [String], destination: String? = nil) -> Command {
            var arguments = ["device", "copy", "to", "--device", deviceId]
            arguments += sourcePaths.flatMap { ["--source", $0] }

            if let destination, destination.isNotEmpty {
                arguments += ["--destination", destination]
            }

            arguments += domain.arguments
            arguments += ["--remove-existing-content", "false"]
            return Command(arguments)
        }

        /// Uploads items into `directory` with a single devicectl call, never replacing the folder itself.
        static func upload(_ deviceId: String, domain: FileDomain, sourceURLs: [URL], directory: String) -> Command {
            let sourcePaths = sourceURLs.map(\.path)

            if sourceURLs.count == 1, let onlySource = sourceURLs.first {
                let destination = directory.isEmpty ? onlySource.lastPathComponent : directory + "/" + onlySource.lastPathComponent
                return copyTo(deviceId, domain: domain, sourcePaths: sourcePaths, destination: destination)
            }

            // Several sources always need a destination; "." is the top level of the domain.
            return copyTo(deviceId, domain: domain, sourcePaths: sourcePaths, destination: directory.isEmpty ? "." : directory)
        }

        static func copyFrom(_ deviceId: String, domain: FileDomain, source: String, destination: String? = nil) -> Command {
            var arguments = ["device", "copy", "from", "--device", deviceId, "--source", source]

            if let destination, destination.isNotEmpty {
                arguments += ["--destination", destination]
            }

            arguments += domain.arguments
            return Command(arguments)
        }

        // MARK: Device controls

        /// Saves a PNG of the device's screen. devicectl only accepts a destination ending in `.png`.
        static func screenshot(_ deviceId: String, destination: String) -> Command {
            Command(["device", "capture", "screenshot", "--device", deviceId, "--destination", destination])
        }

        static func appearanceInfo(_ deviceId: String, flags: [Flag] = []) -> Command {
            Command(["device", "info", "appearance", "--device", deviceId] + flags.flatMap(\.arguments))
        }

        static func setAppearance(_ deviceId: String, style: UserInterfaceStyle) -> Command {
            Command(["device", "settings", "appearance", "--device", deviceId, "--mode", style.rawValue])
        }

        static func orientationInfo(_ deviceId: String, flags: [Flag] = []) -> Command {
            Command(["device", "orientation", "get", "--device", deviceId] + flags.flatMap(\.arguments))
        }

        static func setOrientation(_ deviceId: String, orientation: Orientation) -> Command {
            Command(["device", "orientation", "set", "--device", deviceId, orientation.rawValue])
        }

        static func rotate(_ deviceId: String, direction: RotationDirection) -> Command {
            Command(["device", "orientation", "rotate", "--device", deviceId, direction.rawValue])
        }

        /// Makes the device report a fixed location. The coordinates are joined to their options with
        /// "=" so that a negative value is never mistaken for another option.
        static func setLocation(_ deviceId: String, latitude: Double, longitude: Double) -> Command {
            Command(["device", "simulate", "location", "coordinate", "--device", deviceId, "--latitude=\(latitude)", "--longitude=\(longitude)"])
        }

        /// Stops simulating a location, so the device reports where it really is again.
        static func clearLocation(_ deviceId: String) -> Command {
            Command(["device", "simulate", "location", "clear", "--device", deviceId])
        }

        /// Puts what is on the Mac's clipboard onto the device's, keeping every type it can.
        static func sendPasteboard(_ deviceId: String) -> Command {
            Command(["device", "pasteboard", "transfer", "to", "--device", deviceId])
        }

        /// Puts what is on the device's clipboard onto the Mac's, replacing what was there.
        static func fetchPasteboard(_ deviceId: String) -> Command {
            Command(["device", "pasteboard", "transfer", "from", "--device", deviceId])
        }

        static func registerLoggingProfile() -> Command {
            Command(["manage", "loggingProfile", "register"])
        }

        static func sysdiagnose(_ deviceId: String, destination: String? = nil, gatherFullLogs: Bool = false) -> Command {
            var arguments = ["device", "sysdiagnose", "--device", deviceId]

            if let destination, destination.isNotEmpty {
                arguments += ["--destination", destination]
            }

            if gatherFullLogs {
                arguments.append("--gather-full-logs")
            }

            return Command(arguments)
        }

        static func postNotifications(_ deviceId: String, names: [String]) -> Command {
            var arguments = ["device", "notification", "post", "--device", deviceId]
            arguments += names.flatMap { ["--name", $0] }
            return Command(arguments)
        }

        static func observeNotifications(_ deviceId: String, names: [String], sessionTimeout: Int, timeout: Int) -> Command {
            var arguments = ["--timeout", String(timeout), "device", "notification", "observe", "--device", deviceId]
            arguments += names.flatMap { ["--name", $0] }
            arguments += ["--session-timeout", String(sessionTimeout)]
            return Command(arguments)
        }
    }

    enum List {
        case devices(DeviceFilter? = nil)
        case preferredDDI

        var arguments: [String] {
            switch self {
            case .devices(let filter):
                return ["list", "devices"] + (filter?.arguments ?? [])
            case .preferredDDI:
                return ["list", "preferred-ddi"]
            }
        }
    }

    /// Light or dark appearance.
    enum UserInterfaceStyle: String, CaseIterable, Identifiable {
        case light
        case dark

        var id: String { rawValue }
        var displayName: String { rawValue.capitalized }
    }

    /// The orientations a device can be put into.
    enum Orientation: String, CaseIterable, Identifiable {
        case portrait
        case landscapeLeft
        case portraitUpsideDown
        case landscapeRight

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .portrait: return "Portrait"
            case .landscapeLeft: return "Landscape Left"
            case .portraitUpsideDown: return "Upside Down"
            case .landscapeRight: return "Landscape Right"
            }
        }
    }

    enum RotationDirection: String {
        case left
        case right
    }

    /// A storage area that devicectl's file commands can read and write.
    struct FileDomain: Hashable {
        let type: String
        let identifier: String?

        /// The data container of an installed app. Only development builds and the Files app are readable.
        static func appDataContainer(_ bundleIdentifier: String) -> FileDomain {
            FileDomain(type: "appDataContainer", identifier: bundleIdentifier)
        }

        /// A container shared by the apps of one app group, e.g. `group.com.example.shared`.
        static func appGroupDataContainer(_ groupIdentifier: String) -> FileDomain {
            FileDomain(type: "appGroupDataContainer", identifier: groupIdentifier)
        }

        /// The device's crash reports and diagnostic logs. Read-only in practice.
        static let systemCrashLogs = FileDomain(type: "systemCrashLogs", identifier: nil)

        /// A scratch area on the device that is private to `identifier`.
        static func temporary(_ identifier: String) -> FileDomain {
            FileDomain(type: "temporary", identifier: identifier)
        }

        var arguments: [String] {
            var arguments = ["--domain-type", type]

            if let identifier, identifier.isNotEmpty {
                arguments += ["--domain-identifier", identifier]
            }

            return arguments
        }
    }

    enum Flag: Hashable {
        case json
        case verbose
        case jsonOutput(String)
        case includeAllApps
        case includeAppGroupIdentifiers
        case noRecurse

        var arguments: [String] {
            switch self {
            case .json:
                return ["--json"]
            case .verbose:
                return ["--verbose"]
            case .jsonOutput(let path):
                return ["--json-output", path]
            case .includeAllApps:
                return ["--include-all-apps"]
            case .includeAppGroupIdentifiers:
                return ["--include-app-group-identifiers"]
            case .noRecurse:
                return ["--no-recurse"]
            }
        }
    }

    enum DeviceFilter {
        case availableOnly
        case platform(Platform)
        case name(String)
        case udid(String)

        var arguments: [String] {
            switch self {
            case .availableOnly:
                return ["--available"]
            case .platform(let platform):
                return ["--platform", platform.rawValue]
            case .name(let name):
                return ["--name", name]
            case .udid(let udid):
                return ["--udid", udid]
            }
        }
    }

    struct Launch {
        // swiftlint:disable:next nesting
        enum Option {
            /// Launches the app in a suspended state, waiting for a debugger to attach
            /// (corresponds to --start-stopped flag)
            case waitForDebugger

            /// Environment variables to provide to the process
            /// (corresponds to --environment-variables flag)
            case environment([String: String])

            /// The user ID or name to run the process as
            /// (corresponds to --user flag)
            case user(String)

            /// The initial working directory for the spawned process
            /// (corresponds to --working-directory flag)
            case workingDirectory(String)

            /// A URL to pass to the application for it to open during launch
            /// (corresponds to --payload-url flag)
            case payloadURL(String)

            /// Whether to activate the application in the foreground (default: true)
            /// (corresponds to --activate/--no-activate flags)
            case activate(Bool)

            /// Terminates any already-running instances of the app prior to launch
            /// (corresponds to --terminate-existing flag)
            case terminateExisting

            /// Attaches the application to the console and waits for it to exit
            /// (corresponds to --console flag)
            case console

            /// Command-line arguments to pass to the remote application
            case arguments([String])

            var arguments: [String] {
                switch self {
                case .waitForDebugger:
                    return ["--start-stopped"]
                case .environment(let env):
                    return env.map { key, value in "--env=\(key)=\(value)" }
                case .user(let user):
                    return ["--user", user]
                case .workingDirectory(let dir):
                    return ["--working-directory", dir]
                case .payloadURL(let url):
                    return ["--payload-url", url]
                case .activate(let shouldActivate):
                    return shouldActivate ? ["--activate"] : ["--no-activate"]
                case .terminateExisting:
                    return ["--terminate-existing"]
                case .console:
                    return ["--console"]
                case .arguments(let args):
                    return args
                }
            }
        }
    }

    struct Terminate {
        // swiftlint:disable:next nesting
        enum Option {
            /// Use SIGKILL instead of SIGTERM, preventing the target process
            /// from catching the termination signal. This forces immediate termination
            /// without allowing the app to perform cleanup operations.
            case forceKill

            var arguments: [String] {
                switch self {
                case .forceKill:
                    return ["--kill"]
                }
            }
        }
    }
}
// swiftlint:enable file_length
