//
//  DeviceCtl+AppTypes.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Foundation

// swiftlint:disable nesting
extension DeviceCtl {
    /// The response from `devicectl device info apps --json-output`
    struct ApplicationsList: Decodable {
        let apps: [AppInfo]  // It's an array, not a dictionary!

        init(apps: [AppInfo]) {
            self.apps = apps
        }

        private enum RootKeys: String, CodingKey { case result }
        private enum ResultKeys: String, CodingKey { case apps }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: RootKeys.self)
            let result = try root.nestedContainer(keyedBy: ResultKeys.self, forKey: .result)
            apps = try result.decode([AppInfo].self, forKey: .apps)
        }
    }

    /// Application info as returned by devicectl
    struct AppInfo: Decodable {
        let bundleIdentifier: String
        let name: String
        let url: String
        let version: String?
        let bundleVersion: String?
        let builtByDeveloper: Bool
        let defaultApp: Bool
        let removable: Bool
        /// The app groups the app belongs to. Only present when devicectl was asked for them.
        let appGroupIdentifiers: [String]?

        // Computed property to convert to ApplicationType
        var type: ApplicationType {
            builtByDeveloper ? .user : .system
        }

        private enum CodingKeys: String, CodingKey {
            case bundleIdentifier
            case name
            case url
            case version
            case bundleVersion
            case builtByDeveloper
            case defaultApp
            case removable
            case appGroupIdentifiers
        }
    }

    /// An app group on a device, and the apps that share it.
    struct AppGroup: Identifiable, Equatable {
        let identifier: String
        /// The names of the apps that belong to the group, in alphabetical order.
        let appNames: [String]
        /// The bundle identifiers of those apps.
        let bundleIdentifiers: [String]

        var id: String { identifier }

        /// Every group the given apps belong to, each listed once, in alphabetical order.
        static func groups(from apps: [AppInfo]) -> [AppGroup] {
            var members: [String: [AppInfo]] = [:]

            for app in apps {
                for identifier in app.appGroupIdentifiers ?? [] {
                    members[identifier, default: []].append(app)
                }
            }

            return members.keys.sorted().map { identifier in
                let sharing = (members[identifier] ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return AppGroup(identifier: identifier, appNames: sharing.map(\.name), bundleIdentifiers: sharing.map(\.bundleIdentifier))
            }
        }
    }

    /// The response from `devicectl device info processes --json-output`
    struct ProcessesList: Decodable {
        let processes: [Process]

        init(processes: [Process]) {
            self.processes = processes
        }

        private enum RootKeys: String, CodingKey { case result }
        private enum ResultKeys: String, CodingKey { case runningProcesses }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: RootKeys.self)
            let result = try root.nestedContainer(keyedBy: ResultKeys.self, forKey: .result)
            processes = try result.decode([Process].self, forKey: .runningProcesses)
        }
    }

    /// Information about a running process on the device
    struct Process: Decodable {
        /// The path to the executable file
        let executable: String

        /// The process identifier (PID)
        let processIdentifier: Int

        private enum CodingKeys: String, CodingKey {
            case executable
            case processIdentifier
        }
    }

    struct ApplicationFilesList: Decodable {
        let appFiles: [AppFile]

        init(appFiles: [AppFile]) {
            self.appFiles = appFiles
        }

        private enum RootKeys: String, CodingKey { case result }
        private enum ResultKeys: String, CodingKey {
            case appFiles
            case files
        }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: RootKeys.self)
            let result = try root.nestedContainer(keyedBy: ResultKeys.self, forKey: .result)
            if let decodedFiles = try result.decodeIfPresent([AppFile].self, forKey: .files) {
                appFiles = decodedFiles
            } else {
                appFiles = try result.decode([AppFile].self, forKey: .appFiles)
            }
        }
    }

    struct AppFile: Decodable {
        let name: String
        let relativePath: String
        let isDirectory: Bool
        let size: Int?
        let lastModDate: Date?
        /// True for a symbolic link, whatever it points at.
        let isSymbolicLink: Bool

        private enum CodingKeys: String, CodingKey {
            case name
            case relativePath
            case metadata
            case resources
            case isDirectory
            case size
            case lastModDate
        }

        private enum MetadataKeys: String, CodingKey {
            case size
            case lastModDate
        }

        private enum ResourcesKeys: String, CodingKey {
            case isDirectory
            case isSymbolicLink
        }

        init(name: String, relativePath: String, isDirectory: Bool, size: Int?, lastModDate: Date?, isSymbolicLink: Bool = false) {
            self.name = name
            self.relativePath = relativePath
            self.isDirectory = isDirectory
            self.size = size
            self.lastModDate = lastModDate
            self.isSymbolicLink = isSymbolicLink
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let decodedRelativePath = (try? container.decode(String.self, forKey: .relativePath))
                ?? (try? container.decode(String.self, forKey: .name))
                ?? ""
            relativePath = decodedRelativePath

            let decodedName = (try? container.decode(String.self, forKey: .name)) ?? decodedRelativePath
            name = URL(fileURLWithPath: decodedName).lastPathComponent

            if let resources = try? container.nestedContainer(keyedBy: ResourcesKeys.self, forKey: .resources) {
                isDirectory = (try? resources.decode(Bool.self, forKey: .isDirectory)) ?? false
                isSymbolicLink = (try? resources.decode(Bool.self, forKey: .isSymbolicLink)) ?? false
            } else {
                isDirectory = (try? container.decode(Bool.self, forKey: .isDirectory)) ?? false
                isSymbolicLink = false
            }

            let metadata = try? container.nestedContainer(keyedBy: MetadataKeys.self, forKey: .metadata)

            if let decodedSize = try? metadata?.decode(Int.self, forKey: .size) {
                size = decodedSize
            } else if let decodedSize = try? metadata?.decode(String.self, forKey: .size), let parsedSize = Int(decodedSize) {
                size = parsedSize
            } else if let decodedSize = try? container.decode(Int.self, forKey: .size) {
                size = decodedSize
            } else if let decodedSize = try? container.decode(String.self, forKey: .size), let parsedSize = Int(decodedSize) {
                size = parsedSize
            } else {
                size = nil
            }

            if let timestamp = try? metadata?.decode(Double.self, forKey: .lastModDate) {
                lastModDate = Date(timeIntervalSince1970: timestamp)
            } else if let dateString = try? metadata?.decode(String.self, forKey: .lastModDate) {
                lastModDate = Self.date(from: dateString)
            } else if let timestamp = try? container.decode(Double.self, forKey: .lastModDate) {
                lastModDate = Date(timeIntervalSince1970: timestamp)
            } else if let dateString = try? container.decode(String.self, forKey: .lastModDate) {
                lastModDate = Self.date(from: dateString)
            } else {
                lastModDate = nil
            }
        }

        /// Returns the same file with its path moved below `directory`, for listings that devicectl reports relative to a subdirectory.
        func relocated(under directory: String) -> AppFile {
            guard directory.isNotEmpty else { return self }
            return AppFile(name: name, relativePath: directory + "/" + relativePath, isDirectory: isDirectory, size: size, lastModDate: lastModDate, isSymbolicLink: isSymbolicLink)
        }

        private static func date(from string: String) -> Date? {
            let iso8601WithFractionalSeconds = ISO8601DateFormatter()
            iso8601WithFractionalSeconds.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

            let iso8601 = ISO8601DateFormatter()
            iso8601.formatOptions = [.withInternetDateTime]

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"

            return iso8601WithFractionalSeconds.date(from: string)
                ?? iso8601.date(from: string)
                ?? formatter.date(from: string)
        }
    }
}

extension DeviceCtl.Process {
    /// Extracts the application container ID from the executable path
    /// e.g., "file:///private/var/containers/Bundle/Application/11111111-2222-3333-4444-555555555555/Calculator.app/Calculator"
    /// returns "11111111-2222-3333-4444-555555555555"
    var appContainerId: String? {
        let path = executable
        guard path.contains("/Application/") else { return nil }

        let components = path.components(separatedBy: "/Application/")
        guard components.count > 1 else { return nil }

        let afterApplication = components[1]
        let containerId = afterApplication.components(separatedBy: "/").first
        return containerId
    }
}

extension DeviceCtl.AppInfo {
    /// Extracts the application container ID from the app URL
    /// e.g., "file:///private/var/containers/Bundle/Application/11111111-2222-3333-4444-555555555555/Calculator.app/"
    /// returns "11111111-2222-3333-4444-555555555555"
    var appContainerId: String? {
        let path = url
        guard path.contains("/Application/") else { return nil }

        let components = path.components(separatedBy: "/Application/")
        guard components.count > 1 else { return nil }

        let afterApplication = components[1]
        let containerId = afterApplication.components(separatedBy: "/").first
        return containerId
    }
}

// Keep the old typealias for SimCtl compatibility but reference the new namespace
typealias ApplicationsList = [String: SimCtl.Application]
// swiftlint:enable nesting
