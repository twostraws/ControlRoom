//
//  DeviceFileClient.swift
//  ControlRoom
//
//  Created by Claude on 12/7/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import UniformTypeIdentifiers

/// One file or folder on a device.
struct DeviceFileEntry: Identifiable, Hashable {
    /// Path relative to the root of the file domain, e.g. `Documents/logs/today.txt`.
    let path: String
    let name: String
    let isDirectory: Bool
    let size: Int?
    let modified: Date?
    /// True for a symbolic link, whatever it points at.
    var isSymbolicLink = false

    var id: String { path }

    /// Folders sort before every file when sorting by size; devicectl reports a meaningless size for them.
    var sortSize: Int { isDirectory ? -1 : (size ?? -1) }
    var sortDate: Date { modified ?? .distantPast }

    var sizeText: String {
        guard isDirectory == false, let size else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var modifiedText: String {
        guard let modified else { return "—" }
        return Self.dateFormatter.string(from: modified)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

extension DeviceFileEntry {
    init(_ file: DeviceCtl.AppFile) {
        self.init(path: file.relativePath, name: file.name, isDirectory: file.isDirectory, size: file.size, modified: file.lastModDate, isSymbolicLink: file.isSymbolicLink)
    }
}

/// The device operations the file browser needs. The live version talks to devicectl; tests supply fakes.
/// Every callback and published value must arrive on the main thread.
struct DeviceFileClient {
    /// Whether items can be added at the top level. An app data container only accepts writes inside Documents, Library and tmp.
    var canWriteToRoot: Bool

    /// True for a location that can only be looked at and downloaded from, such as the device's crash logs.
    var isReadOnly = false

    /// Lists the direct children of a folder. An empty string means the top level.
    var list: (_ directory: String) -> AnyPublisher<[DeviceFileEntry], DeviceCtl.Error>

    /// Copies items from the Mac into a folder on the device. Cancelling stops waiting; it cannot abort a copy that has started.
    var upload: (_ urls: [URL], _ directory: String, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> DeviceCtl.Cancellation

    /// Copies items from the device into a folder on the Mac, reporting how many are done and finally where they were saved.
    var download: (_ entries: [DeviceFileEntry], _ destination: URL, _ progress: @escaping (Int) -> Void, _ completion: @escaping (Result<[URL], DeviceCtl.Error>) -> Void) -> DeviceCtl.Cancellation

    /// Permanently removes items, and everything inside folders, from the device. Reports paths removed
    /// out of the total. Nil when deleting isn't possible, which hides Delete: devicectl can't delete, so
    /// this needs afcclient from libimobiledevice.
    var delete: ((_ entries: [DeviceFileEntry], _ progress: @escaping (_ removed: Int, _ total: Int) -> Void, _ completion: @escaping (Result<Int, DeviceCtl.Error>) -> Void) -> DeviceCtl.Cancellation)?
}

extension DeviceFileClient {
    static func live(deviceID: String, domain: DeviceCtl.FileDomain, canWriteToRoot: Bool, isReadOnly: Bool = false) -> DeviceFileClient {
        var client = liveWithoutDelete(deviceID: deviceID, domain: domain, canWriteToRoot: canWriteToRoot)
        client.isReadOnly = isReadOnly

        // afcclient reaches an app's container by bundle identifier, and may not be installed.
        if isReadOnly == false, domain.type == "appDataContainer", let bundleIdentifier = domain.identifier, AFCClient.isAvailable {
            client.delete = { entries, progress, completion in
                let items = entries.map { AFCClient.Item(path: $0.path, isFolder: $0.isDirectory && $0.isSymbolicLink == false) }

                return AFCClient.delete(deviceUDID: deviceID, bundleIdentifier: bundleIdentifier, items: items, progress: { removed, total in
                    DispatchQueue.main.async { progress(removed, total) }
                }, completion: { result in
                    DispatchQueue.main.async { completion(result) }
                })
            }
        }

        return client
    }

    private static func liveWithoutDelete(deviceID: String, domain: DeviceCtl.FileDomain, canWriteToRoot: Bool) -> DeviceFileClient {
        DeviceFileClient(
            canWriteToRoot: canWriteToRoot,
            list: { directory in
                DeviceCtl.listFiles(deviceID, domain: domain, subdirectory: directory)
                    .map { files in files.filter { $0.relativePath.isNotEmpty }.map(DeviceFileEntry.init) }
                    .receive(on: DispatchQueue.main)
                    .eraseToAnyPublisher()
            },
            upload: { urls, directory, completion in
                DeviceCtl.uploadItems(deviceID, domain: domain, sourceURLs: urls, directory: directory) { result in
                    DispatchQueue.main.async { completion(result) }
                }
            },
            download: { entries, destination, progress, completion in
                let items = entries.map { DeviceCtl.DownloadItem(path: $0.path, isDirectory: $0.isDirectory) }

                return DeviceCtl.downloadItems(deviceID, domain: domain, items: items, destinationDirectory: destination, progress: { completedCount in
                    DispatchQueue.main.async { progress(completedCount) }
                }, completion: { result in
                    DispatchQueue.main.async { completion(result) }
                })
            }
        )
    }
}
