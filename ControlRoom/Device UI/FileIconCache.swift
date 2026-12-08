//
//  FileIconCache.swift
//  ControlRoom
//
//  Created by Claude on 12/7/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit
import UniformTypeIdentifiers

/// Finder's icon for each kind of file, looked up once per file extension.
enum FileIconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(for entry: DeviceFileEntry) -> NSImage {
        let key = entry.isDirectory ? "/" : (entry.name as NSString).pathExtension.lowercased()

        if let icon = icons[key] {
            return icon
        }

        let contentType: UTType = entry.isDirectory ? .folder : (UTType(filenameExtension: key) ?? .data)
        let icon = NSWorkspace.shared.icon(for: contentType)
        icons[key] = icon
        return icon
    }
}
