//
//  DeviceCtl+Parsing.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import AppKit

extension DeviceCtl {
    static func normalizeRemotePath(_ path: String) -> String? {
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/").union(.whitespacesAndNewlines))
        return trimmedPath.isEmpty ? nil : trimmedPath
    }

    static func parseDisplaySummary(from json: Any) -> String? {
        let displayNode = findValue(in: json) { key in
            let normalizedKey = key.lowercased()
            return normalizedKey == "displays" || normalizedKey.contains("display")
        }

        if let displays = displayNode as? [Any], let firstDisplay = displays.first {
            return formatDisplay(firstDisplay)
        }

        return formatDisplay(json)
    }

    private static func formatDisplay(_ value: Any) -> String? {
        let width = integerValue(findValue(in: value) { $0.lowercased().contains("width") })
        let height = integerValue(findValue(in: value) { $0.lowercased().contains("height") })
        let scaleNumber = numberValue(findValue(in: value) { $0.lowercased() == "scale" || $0.lowercased().contains("scalefactor") })

        var parts: [String] = []

        if let width, let height {
            parts.append("\(width) × \(height)")
        }

        if let scaleNumber {
            let scaleText = scaleNumber == floor(scaleNumber) ? String(Int(scaleNumber)) : String(scaleNumber)
            parts.append("@\(scaleText)x")
        }

        if parts.isNotEmpty {
            return parts.joined(separator: " ")
        }

        return stringValue(findValue(in: value) { $0.lowercased().contains("display") })
    }

    static func parseLockState(from json: Any) -> String? {
        if let isLocked = boolValue(findValue(in: json) { key in
            let normalizedKey = key.lowercased()
            return normalizedKey == "islocked" || normalizedKey == "locked"
        }) {
            return isLocked ? "Locked" : "Unlocked"
        }

        if let lockString = stringValue(findValue(in: json) { $0.lowercased().contains("lock") }) {
            return lockString.replacingOccurrences(of: "_", with: " ").capitalized
        }

        return nil
    }

    private static func findValue(in value: Any, matchingKey: (String) -> Bool) -> Any? {
        if let dictionary = value as? [String: Any] {
            for (key, nestedValue) in dictionary {
                if matchingKey(key) {
                    return nestedValue
                }

                if let result = findValue(in: nestedValue, matchingKey: matchingKey) {
                    return result
                }
            }
        }

        if let array = value as? [Any] {
            for nestedValue in array {
                if let result = findValue(in: nestedValue, matchingKey: matchingKey) {
                    return result
                }
            }
        }

        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let string as String:
            return string
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }

    private static func integerValue(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            return number.intValue
        case let string as String:
            return Int(string)
        default:
            return nil
        }
    }

    private static func numberValue(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber:
            return number.doubleValue
        case let string as String:
            return Double(string)
        default:
            return nil
        }
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        switch value {
        case let bool as Bool:
            return bool
        case let number as NSNumber:
            return number.boolValue
        case let string as String:
            switch string.lowercased() {
            case "true", "yes", "locked", "on":
                return true
            case "false", "no", "unlocked", "off":
                return false
            default:
                return nil
            }
        default:
            return nil
        }
    }
}
