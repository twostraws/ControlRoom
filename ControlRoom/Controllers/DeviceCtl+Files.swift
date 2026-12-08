//
//  DeviceCtl+Files.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import AppKit

extension DeviceCtl {
    /// Lists one folder of a file domain or, with `recursive`, everything below it.
    ///
    /// devicectl reports paths relative to the folder that was listed. The paths returned here are
    /// always relative to the domain root, so they can be passed straight back to other file commands.
    static func listFiles(_ deviceId: String, domain: FileDomain, subdirectory: String = "", recursive: Bool = false) -> AnyPublisher<[AppFile], DeviceCtl.Error> {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-files-\(UUID().uuidString).json")
        let directory = normalizeRemotePath(subdirectory) ?? ""
        var flags: [Flag] = [.jsonOutput(outputURL.path)]

        if recursive == false {
            flags.append(.noRecurse)
        }

        let list: AnyPublisher<ApplicationFilesList, DeviceCtl.Error> = executeJSONOutput(.listFiles(deviceId, domain: domain, subdirectory: directory, flags: flags), outputURL: outputURL)

        return list
            .map { $0.appFiles.map { $0.relocated(under: directory) } }
            .eraseToAnyPublisher()
    }

    /// Uploads files and folders into `directory` with one devicectl call. Items with the same name are
    /// overwritten (files) or merged into (folders). `completion` is called on a background queue.
    @discardableResult
    static func uploadItems(_ deviceId: String, domain: FileDomain, sourceURLs: [URL], directory: String, completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Cancellation {
        let cancellation = Cancellation()

        guard sourceURLs.isNotEmpty else {
            completion(.success(()))
            return cancellation
        }

        let command = Command.upload(deviceId, domain: domain, sourceURLs: sourceURLs, directory: normalizeRemotePath(directory) ?? "")
        let handle = DeviceCtlRunner.shared.run(launchPath, arguments: command.arguments, environmentOverrides: command.environmentOverrides, timeout: defaultTimeout(for: command)) { result in
            completion(result.map { _ in () })
        }

        cancellation.track(handle)
        return cancellation
    }

    /// An item to download: its path in the domain and whether it is a folder.
    typealias DownloadItem = (path: String, isDirectory: Bool)

    /// Downloads files and folders into `destinationDirectory`, one devicectl call per item because
    /// `copy from` accepts a single source. Nothing on the Mac is overwritten: an item whose name is
    /// taken is saved as "name 2", "name 3" and so on. `progress` reports how many items are done.
    /// Both callbacks are called on a background queue.
    @discardableResult
    // swiftlint:disable:next function_parameter_count
    static func downloadItems(
        _ deviceId: String,
        domain: FileDomain,
        items: [DownloadItem],
        destinationDirectory: URL,
        progress: @escaping (Int) -> Void,
        completion: @escaping (Result<[URL], DeviceCtl.Error>) -> Void
    ) -> Cancellation {
        let cancellation = Cancellation()

        DispatchQueue.global(qos: .userInitiated).async {
            var downloadedURLs: [URL] = []

            for (index, item) in items.enumerated() {
                guard cancellation.isCancelled == false else {
                    completion(.failure(.cancelled))
                    return
                }

                let name = URL(fileURLWithPath: item.path).lastPathComponent
                let destinationURL = availableURL(forItemNamed: name, in: destinationDirectory)
                var result = runFileCommand(.copyFrom(deviceId, domain: domain, source: item.path, destination: destinationURL.path), cancellation: cancellation)

                // devicectl fails to copy a folder with nothing in it ("no such file"). Make the empty folder here instead.
                if case .failure(let error) = result, error.isCancellation == false, item.isDirectory, folderIsEmpty(deviceId, domain: domain, path: item.path) {
                    do {
                        try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
                        result = .success(Data())
                    } catch {
                        result = .failure(.unknown(error))
                    }
                }

                switch result {
                case .success:
                    downloadedURLs.append(destinationURL)
                    progress(index + 1)
                case .failure(let error):
                    completion(.failure(error))
                    return
                }
            }

            completion(.success(downloadedURLs))
        }

        return cancellation
    }

    /// Whether the folder at `path` lists successfully and has nothing in it. Only meaningful for a path
    /// known to be a folder: devicectl also returns an empty listing when asked to list a file.
    private static func folderIsEmpty(_ deviceId: String, domain: FileDomain, path: String) -> Bool {
        guard case .success(let files) = listFilesNow(deviceId, domain: domain, subdirectory: path, recursive: false) else {
            return false
        }

        return files.isEmpty
    }

    /// Lists a folder and blocks until the listing is in. For code that is already on a background queue;
    /// never call it on the main thread. Paths in the result are relative to the domain root.
    static func listFilesNow(_ deviceId: String, domain: FileDomain, subdirectory: String, recursive: Bool, cancellation: Cancellation? = nil) -> Result<[AppFile], DeviceCtl.Error> {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("devicectl-files-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let directory = normalizeRemotePath(subdirectory) ?? ""
        var flags: [Flag] = [.jsonOutput(outputURL.path)]

        if recursive == false {
            flags.append(.noRecurse)
        }

        switch runFileCommand(.listFiles(deviceId, domain: domain, subdirectory: directory, flags: flags), cancellation: cancellation) {
        case .success:
            do {
                let list = try JSONDecoder().decode(ApplicationFilesList.self, from: Data(contentsOf: outputURL))
                return .success(list.appFiles.map { $0.relocated(under: directory) })
            } catch {
                return .failure(.unknown(error))
            }
        case .failure(let error):
            return .failure(error)
        }
    }

    /// Returns a URL in `directory` that nothing occupies yet, adding " 2", " 3"… before the extension when needed.
    static func availableURL(forItemNamed name: String, in directory: URL) -> URL {
        let fileManager = FileManager.default
        let preferredURL = directory.appendingPathComponent(name)

        guard fileManager.fileExists(atPath: preferredURL.path) else {
            return preferredURL
        }

        let pathExtension = preferredURL.pathExtension
        let baseName = preferredURL.deletingPathExtension().lastPathComponent

        for suffix in 2...10_000 {
            let candidateName = pathExtension.isEmpty ? "\(baseName) \(suffix)" : "\(baseName) \(suffix).\(pathExtension)"
            let candidateURL = directory.appendingPathComponent(candidateName)

            if fileManager.fileExists(atPath: candidateURL.path) == false {
                return candidateURL
            }
        }

        return directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }
}
