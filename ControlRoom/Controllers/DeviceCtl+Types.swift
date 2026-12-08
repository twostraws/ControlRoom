//
//  DeviceCtl+Types.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Foundation

// swiftlint:disable nesting
extension DeviceCtl {
    enum Platform: String, CaseIterable, Codable {
        case iOS = "ios"
        case tvOS = "tvos"
        case watchOS = "watchos"
        case visionOS = "visionos"
        case macOS = "macos"
        case unknown
    }

    struct DeviceList: Decodable, Equatable {
        let devices: [Device]

        private enum RootKeys: String, CodingKey { case result }
        private enum ResultKeys: String, CodingKey { case devices }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: RootKeys.self)
            let result = try root.nestedContainer(keyedBy: ResultKeys.self, forKey: .result)
            devices = try result.decode([Device].self, forKey: .devices)
        }
    }

    struct Device: Decodable, Equatable, Identifiable {
        let udid: String
        let name: String
        let platform: Platform?
        let osVersion: String?
        let marketingName: String?
        let bootState: String?
        let pairingState: String?
        let transportType: String?
        let connectionState: ConnectionState?
        let isPaired: Bool?
        let isConnected: Bool?
        let connectionType: String?
        /// devicectl's `reality` value: "physical" or "simulated". Xcode 26 lists simulators here too.
        let reality: String?
        /// devicectl's `deviceType` value, such as "iPad" or "iPhone". The platform is "iOS" for both.
        let deviceType: String?

        var id: String { udid }

        var isSimulator: Bool { reality?.lowercased() == "simulated" }

        /// The name of the operating system as Apple brands it for this kind of device.
        var osName: String {
            switch deviceType?.lowercased() {
            case "ipad": return "iPadOS"
            case "iphone", "ipod": return "iOS"
            default: break
            }

            switch platform {
            case .tvOS?: return "tvOS"
            case .watchOS?: return "watchOS"
            case .visionOS?: return "visionOS"
            case .macOS?: return "macOS"
            default: return "iOS"
            }
        }

        /// The operating system and its version, e.g. "iPadOS 27.2.1". Nil when the version is unknown.
        var osDescription: String? {
            osVersion.map { "\(osName) \($0)" }
        }

        /// The SF Symbol that pictures this kind of device.
        var symbolName: String {
            switch deviceType?.lowercased() {
            case "ipad": return "ipad"
            case "iphone": return "iphone"
            case "ipod": return "ipodtouch"
            case "appletv": return "appletv"
            case "applewatch": return "applewatch"
            case "applevision", "realitydevice": return "visionpro"
            case "mac": return "laptopcomputer"
            default: break
            }

            switch platform {
            case .iOS?: return "iphone"
            case .tvOS?: return "appletv"
            case .watchOS?: return "applewatch"
            case .visionOS?: return "visionpro"
            case .macOS?: return "laptopcomputer"
            default: return "questionmark.circle"
            }
        }

        init(udid: String,
             name: String,
             platform: Platform?,
             osVersion: String?,
             marketingName: String?,
             bootState: String?,
             pairingState: String?,
             transportType: String?,
             connectionState: ConnectionState?,
             isPaired: Bool?,
             isConnected: Bool?,
             connectionType: String?,
             reality: String? = "physical",
             deviceType: String? = nil) {
            self.udid = udid
            self.name = name
            self.platform = platform
            self.osVersion = osVersion
            self.marketingName = marketingName
            self.bootState = bootState
            self.pairingState = pairingState
            self.transportType = transportType
            self.connectionState = connectionState
            self.isPaired = isPaired
            self.isConnected = isConnected
            self.connectionType = connectionType
            self.reality = reality
            self.deviceType = deviceType
        }

        private enum CodingKeys: String, CodingKey {
            case identifier
            case hardwareProperties
            case deviceProperties
            case connectionProperties
        }

        private enum HardwareKeys: String, CodingKey { case udid, platform, marketingName, reality, deviceType }
        private enum DevicePropsKeys: String, CodingKey { case name, osVersionNumber, bootState }
        private enum ConnectionPropsKeys: String, CodingKey { case pairingState, tunnelState, transportType }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)

            let hardware = try container.nestedContainer(keyedBy: HardwareKeys.self, forKey: .hardwareProperties)
            udid = try hardware.decode(String.self, forKey: .udid)
            let platformString = try? hardware.decode(String.self, forKey: .platform)
            platform = platformString.flatMap { Platform(rawValue: $0.lowercased()) }
            marketingName = try? hardware.decode(String.self, forKey: .marketingName)
            reality = try? hardware.decode(String.self, forKey: .reality)
            deviceType = try? hardware.decode(String.self, forKey: .deviceType)

            let deviceProps = try container.nestedContainer(keyedBy: DevicePropsKeys.self, forKey: .deviceProperties)
            name = (try? deviceProps.decode(String.self, forKey: .name)) ?? "Unknown"
            osVersion = try? deviceProps.decode(String.self, forKey: .osVersionNumber)
            bootState = try? deviceProps.decode(String.self, forKey: .bootState)

            if let connectionProps = try? container.nestedContainer(keyedBy: ConnectionPropsKeys.self, forKey: .connectionProperties) {
                pairingState = try? connectionProps.decode(String.self, forKey: .pairingState)
                let tunnelState = try? connectionProps.decode(String.self, forKey: .tunnelState)
                transportType = try? connectionProps.decode(String.self, forKey: .transportType)
                connectionType = transportType

                if tunnelState?.lowercased() == "connected" {
                    connectionState = .connected
                    isConnected = true
                } else if pairingState?.lowercased() == "paired" {
                    connectionState = .paired
                    isConnected = false
                } else {
                    connectionState = .disconnected
                    isConnected = false
                }
                isPaired = pairingState?.lowercased() == "paired"
            } else {
                pairingState = nil
                transportType = nil
                connectionType = nil
                connectionState = .unknown
                isPaired = nil
                isConnected = nil
            }
        }
    }

    enum ConnectionState: String, Decodable {
        case connected
        case disconnected
        case paired
        case unknown
    }

    /// The `result` object that every devicectl JSON output wraps its payload in.
    struct ResultEnvelope<Payload: Decodable>: Decodable {
        let result: Payload
    }

    /// The payload of `devicectl device info processes`.
    struct RunningProcesses: Decodable {
        let runningProcesses: [Process]
    }

    /// The parts of `devicectl device info appearance` that Control Room shows.
    struct AppearanceInfo: Decodable, Equatable {
        let userInterfaceStyle: String?
        let textSize: String?

        var style: UserInterfaceStyle? {
            userInterfaceStyle.flatMap { UserInterfaceStyle(rawValue: $0.lowercased()) }
        }
    }

    /// The result of `devicectl device orientation get`.
    struct OrientationInfo: Decodable, Equatable {
        /// The reported orientation, which can also be `faceUp` or `faceDown` for a device lying flat.
        let deviceOrientation: String?
        /// The orientation ignoring face up and face down, which is the one that decides how the screen is drawn.
        let deviceOrientationNonFlat: String?
        let deviceIsOrientationLocked: Bool?

        var orientation: Orientation? {
            (deviceOrientationNonFlat ?? deviceOrientation).flatMap(Orientation.init(rawValue:))
        }
    }

    struct RuntimeList: Decodable, Equatable {
        let runtimes: [Runtime]
    }

    struct Runtime: Decodable, Equatable, Identifiable {
        let identifier: String
        let name: String
        let version: String
        let isAvailable: Bool?

        var id: String { identifier }
    }
}

extension DeviceCtl.Device {
    static let preview = DeviceCtl.Device(
        udid: "0000-1111",
        name: "Sample iPhone",
        platform: .iOS,
        osVersion: "18.5",
        marketingName: "iPhone 15",
        bootState: "booted",
        pairingState: "paired",
        transportType: "wired",
        connectionState: .connected,
        isPaired: true,
        isConnected: true,
        connectionType: "wired"
    )
}
// swiftlint:enable nesting
