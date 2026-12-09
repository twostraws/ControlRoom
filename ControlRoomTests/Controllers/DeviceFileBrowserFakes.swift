//
//  DeviceFileBrowserFakes.swift
//  ControlRoomTests
//
//  Created by Claude on 12/7/26.
//

import Combine
@testable import Control_Room
import XCTest

/// What every file browser test starts from: a fake device with a few folders, and a scratch folder on this Mac.
class DeviceFileBrowserTestCase: XCTestCase {
    var device: FakeDevice!
    var browser: DeviceFileBrowser!
    var scratchDirectory: URL!

    override func setUpWithError() throws {
        device = FakeDevice()
        device.folders = [
            "": [.folder("Documents"), .folder("Library"), .folder("tmp")],
            "Documents": [.file("Documents/b.txt", size: 20), .folder("Documents/logs"), .file("Documents/a.txt", size: 300)],
            "Documents/logs": [.file("Documents/logs/today.log", size: 5)],
            "Library": [.folder("Library/Caches")]
        ]
        browser = DeviceFileBrowser()

        scratchDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceFileBrowserTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratchDirectory)
    }

    func showContainer(id: String = "device|com.example.app") {
        browser.show(device.client, id: id, title: "Example")
    }

    func makeLocalFile(_ name: String) throws -> URL {
        let url = scratchDirectory.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    func makeLocalFolder(_ name: String) throws -> URL {
        let url = scratchDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

// MARK: - Fakes

extension DeviceFileEntry {
    static func folder(_ path: String) -> DeviceFileEntry {
        DeviceFileEntry(path: path, name: URL(fileURLWithPath: path).lastPathComponent, isDirectory: true, size: 64, modified: nil)
    }

    static func file(_ path: String, size: Int) -> DeviceFileEntry {
        DeviceFileEntry(path: path, name: URL(fileURLWithPath: path).lastPathComponent, isDirectory: false, size: size, modified: nil)
    }
}

/// An in-memory stand-in for a device. Listings answer immediately unless `holdsListings` is set.
final class FakeDevice {
    var folders: [String: [DeviceFileEntry]] = [:]
    var failures: [String: String] = [:]
    var holdsListings = false

    private(set) var listedDirectories: [String] = []
    private(set) var uploads: [(urls: [URL], directory: String)] = []
    private(set) var downloads: [(paths: [String], destination: URL)] = []
    private(set) var lastCancellation: DeviceCtl.Cancellation?

    private var heldListings: [String: PassthroughSubject<[DeviceFileEntry], DeviceCtl.Error>] = [:]
    /// True for a location that can only be read, like the device's crash logs.
    var isReadOnly = false
    /// When false the client has no delete, as when afcclient isn't installed.
    var supportsDelete = true
    private(set) var deletes: [[String]] = []
    private var deleteProgress: ((Int, Int) -> Void)?
    private var deleteCompletion: ((Result<Int, DeviceCtl.Error>) -> Void)?

    private var uploadCompletion: ((Result<Void, DeviceCtl.Error>) -> Void)?
    private var downloadProgress: ((Int) -> Void)?
    private var downloadCompletion: ((Result<[URL], DeviceCtl.Error>) -> Void)?

    var client: DeviceFileClient {
        var client = clientWithoutDelete
        client.isReadOnly = isReadOnly

        if supportsDelete {
            client.delete = { [unowned self] entries, progress, completion in
                deletes.append(entries.map(\.path))
                deleteProgress = progress
                deleteCompletion = completion
                return makeCancellation()
            }
        }

        return client
    }

    private var clientWithoutDelete: DeviceFileClient {
        DeviceFileClient(
            canWriteToRoot: false,
            list: { [unowned self] directory in
                listedDirectories.append(directory)

                if holdsListings {
                    let subject = PassthroughSubject<[DeviceFileEntry], DeviceCtl.Error>()
                    heldListings[directory] = subject
                    return subject.eraseToAnyPublisher()
                }

                if let failure = failures[directory] {
                    let error = NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])
                    return Fail(error: DeviceCtl.Error.unknown(error)).eraseToAnyPublisher()
                }

                return Just(folders[directory] ?? [])
                    .setFailureType(to: DeviceCtl.Error.self)
                    .eraseToAnyPublisher()
            },
            upload: { [unowned self] urls, directory, completion in
                uploads.append((urls, directory))
                uploadCompletion = completion
                return makeCancellation()
            },
            download: { [unowned self] entries, destination, progress, completion in
                downloads.append((entries.map(\.path), destination))
                downloadProgress = progress
                downloadCompletion = completion
                return makeCancellation()
            }
        )
    }

    private func makeCancellation() -> DeviceCtl.Cancellation {
        let cancellation = DeviceCtl.Cancellation()
        lastCancellation = cancellation
        return cancellation
    }

    func finishListing(of directory: String, with entries: [DeviceFileEntry]) {
        let subject = heldListings.removeValue(forKey: directory)
        subject?.send(entries)
        subject?.send(completion: .finished)
    }

    func finishUpload(_ result: Result<Void, DeviceCtl.Error>) {
        uploadCompletion?(result)
        uploadCompletion = nil
    }

    func reportDownloadProgress(_ completedCount: Int) {
        downloadProgress?(completedCount)
    }

    func finishDownload(_ result: Result<[URL], DeviceCtl.Error>) {
        downloadCompletion?(result)
        downloadCompletion = nil
    }

    func reportDeleteProgress(removed: Int, total: Int) {
        deleteProgress?(removed, total)
    }

    func finishDelete(_ result: Result<Int, DeviceCtl.Error>) {
        deleteCompletion?(result)
        deleteCompletion = nil
    }
}
