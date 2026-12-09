//
//  DeviceFileBrowser.swift
//  ControlRoom
//
//  Created by Claude on 12/7/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import UniformTypeIdentifiers

// One class in one file, so that its private state can stay private.
// swiftlint:disable file_length

/// Drives the device file browser: one folder is loaded at a time and cached, so opening a folder
/// costs a single devicectl call however large the container is.
final class DeviceFileBrowser: ObservableObject {
    enum Availability: Equatable {
        /// Nothing is selected to browse.
        case noSelection
        /// The selection has no browsable files; the string says why.
        case unsupported(String)
        /// The first listing is still running.
        case checking
        case available
        /// The first listing failed; the string is devicectl's explanation.
        case unreadable(String)
    }

    struct Operation: Equatable {
        // swiftlint:disable:next nesting
        enum Kind {
            case upload
            case download
            case delete
        }

        let kind: Kind
        /// Items for an upload or download. For a delete, every path to remove, known once the folders have been listed.
        var totalCount: Int
        var completedCount = 0

        /// Uploads run as one devicectl call, so there is no per-item progress, and a delete has none until it knows its total.
        var isIndeterminate: Bool {
            kind == .upload || (kind == .delete && totalCount == 0)
        }

        var title: String {
            let items = "item\(totalCount == 1 ? "" : "s")"

            switch kind {
            case .upload:
                return "Uploading \(totalCount) \(items)…"
            case .download:
                return "Downloading \(min(completedCount + 1, totalCount)) of \(totalCount) \(items)…"
            case .delete:
                return totalCount == 0 ? "Working out what to delete…" : "Deleted \(completedCount) of \(totalCount) \(items)…"
            }
        }

        /// A delete can really be stopped. A transfer can't: stopping only stops waiting for it.
        var stopTitle: String {
            kind == .delete ? "Stop" : "Stop Waiting"
        }

        var stopHelp: String {
            switch kind {
            case .delete:
                return "Stops deleting. Items already removed stay removed."
            case .upload, .download:
                return "A copy that has started can’t be aborted. This stops waiting for it; the item in progress may still finish in the background."
            }
        }
    }

    /// An upload that would overwrite items already in the folder, waiting for confirmation.
    struct PendingUpload: Identifiable {
        let id = UUID()
        let urls: [URL]
        let directory: String
        let replacedNames: [String]
    }

    /// A delete waiting for confirmation.
    struct PendingDelete: Identifiable {
        let id = UUID()
        let entries: [DeviceFileEntry]
        let directory: String

        var title: String {
            entries.count == 1 ? "Delete “\(entries[0].name)”?" : "Delete \(entries.count) items?"
        }

        var message: String {
            let folderCount = entries.filter { $0.isDirectory && $0.isSymbolicLink == false }.count
            var message = "This removes \(entries.count == 1 ? "it" : "them") from the device right away and can’t be undone."

            if folderCount > 0 {
                message += " Everything inside the folder\(folderCount == 1 ? "" : "s") is deleted too."
            }

            return message
        }
    }

    struct PathComponent: Identifiable, Equatable {
        let title: String
        let path: String

        var id: String { path }
    }

    @Published private(set) var availability: Availability = .noSelection
    /// The folder being shown, relative to the top level. Empty at the top level.
    @Published private(set) var directory = ""
    /// The contents of `directory`, folders first, then in `sortOrder`.
    @Published private(set) var entries: [DeviceFileEntry] = []
    @Published private(set) var isLoading = false
    @Published private(set) var operation: Operation?
    /// Why the current folder could not be listed, if it couldn't.
    @Published private(set) var errorMessage: String?
    /// The outcome of the last upload or download.
    @Published private(set) var statusMessage: String?
    /// Where the last download was saved, for Show in Finder.
    @Published private(set) var lastDownloadedURLs: [URL] = []
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var pendingUpload: PendingUpload?
    @Published private(set) var pendingDelete: PendingDelete?

    @Published var selection = Set<DeviceFileEntry.ID>()
    @Published var sortOrder: [KeyPathComparator<DeviceFileEntry>] = [KeyPathComparator(\.name, comparator: .localizedStandard)] {
        didSet { entries = sorted(entries) }
    }

    /// Shown when the first listing fails, to say what kind of location can't be read.
    @Published private(set) var unreadableExplanation = ""

    private var client: DeviceFileClient?
    private var clientID: String?
    private var rootTitle = ""
    private var cache: [String: [DeviceFileEntry]] = [:]
    private var backStack: [String] = [] {
        didSet { canGoBack = backStack.isNotEmpty }
    }
    private var forwardStack: [String] = [] {
        didSet { canGoForward = forwardStack.isNotEmpty }
    }
    private var listing: AnyCancellable?
    private var operationCancellation: DeviceCtl.Cancellation?
    /// Bumped whenever a different container is shown, so results for the previous one are dropped.
    private var generation = 0

    // MARK: - Choosing what to browse

    /// Starts browsing a container. Calling it again with the same `id` keeps the current folder and cache.
    func show(_ client: DeviceFileClient, id: String, title: String, unreadableExplanation: String = "These files can’t be read.") {
        if clientID == id, availability == .available || availability == .checking {
            rootTitle = title
            return
        }

        reset()
        self.client = client
        clientID = id
        rootTitle = title
        self.unreadableExplanation = unreadableExplanation
        availability = .checking
        reload()
    }

    /// Clears the browser. Pass a reason when the selection exists but its files can't be browsed.
    func showNothing(reason: String? = nil) {
        reset()
        availability = reason.map(Availability.unsupported) ?? .noSelection
    }

    /// Runs the first listing again after it failed.
    func retry() {
        guard client != nil else { return }

        if availability != .available {
            availability = .checking
        }

        reload()
    }

    private func reset() {
        generation += 1
        listing = nil
        client = nil
        clientID = nil
        operation = nil
        operationCancellation = nil
        cache = [:]
        backStack = []
        forwardStack = []
        directory = ""
        entries = []
        selection = []
        isLoading = false
        errorMessage = nil
        statusMessage = nil
        lastDownloadedURLs = []
        pendingUpload = nil
        pendingDelete = nil
    }
}

extension DeviceFileBrowser {
    // MARK: - Navigation

    var canGoUp: Bool { directory.isNotEmpty }

    /// The current location as a path bar: the container first, then each folder down to the current one.
    var pathComponents: [PathComponent] {
        var components = [PathComponent(title: rootTitle.isEmpty ? "Container" : rootTitle, path: "")]
        var path = ""

        for name in directory.split(separator: "/").map(String.init) {
            path = path.isEmpty ? name : path + "/" + name
            components.append(PathComponent(title: name, path: path))
        }

        return components
    }

    func navigate(to path: String) {
        guard availability == .available, path != directory else { return }

        backStack.append(directory)
        forwardStack = []
        showDirectory(path)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }

        forwardStack.append(directory)
        showDirectory(previous)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }

        backStack.append(directory)
        showDirectory(next)
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: Self.parent(of: directory))
    }

    /// Opens the selection the way a double-click does: a single folder is entered, anything else is left alone.
    func open(_ ids: Set<DeviceFileEntry.ID>) {
        guard ids.count == 1, let entry = entries.first(where: { ids.contains($0.id) }), entry.isDirectory else { return }
        navigate(to: entry.path)
    }

    /// Reloads the current folder only.
    func refresh() {
        guard availability == .available else { return }
        reload()
    }

    private func showDirectory(_ path: String) {
        directory = path
        selection = []
        errorMessage = nil
        statusMessage = nil
        lastDownloadedURLs = []
        // Show what was there last time straight away, then bring it up to date.
        entries = sorted(cache[path] ?? [])
        reload()
    }

    private func reload() {
        guard let client else { return }

        let requestedDirectory = directory
        let requestedGeneration = generation
        isLoading = true

        listing = client.list(requestedDirectory)
            .sink(receiveCompletion: { [weak self] completion in
                guard let self, self.generation == requestedGeneration, self.directory == requestedDirectory else { return }

                self.isLoading = false

                if case .failure(let error) = completion, error.isCancellation == false {
                    self.listingFailed(error)
                }
            }, receiveValue: { [weak self] loadedEntries in
                guard let self, self.generation == requestedGeneration else { return }

                self.cache[requestedDirectory] = loadedEntries

                guard self.directory == requestedDirectory else { return }

                self.entries = self.sorted(loadedEntries)
                self.selection.formIntersection(Set(loadedEntries.map(\.id)))
                self.errorMessage = nil
                self.availability = .available
            })
    }

    private func listingFailed(_ error: DeviceCtl.Error) {
        if availability == .checking {
            availability = .unreadable(error.displayMessage)
        } else {
            errorMessage = error.displayMessage
        }
    }

    private func sorted(_ entries: [DeviceFileEntry]) -> [DeviceFileEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }

            for comparator in sortOrder {
                switch comparator.compare(lhs, rhs) {
                case .orderedAscending:
                    return true
                case .orderedDescending:
                    return false
                case .orderedSame:
                    continue
                }
            }

            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func parent(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }
}

extension DeviceFileBrowser {
    // MARK: - Uploading

    var canUpload: Bool {
        availability == .available && operation == nil && uploadBlockedReason == nil
    }

    /// Why nothing can be added to the current folder, if it can't.
    var uploadBlockedReason: String? {
        guard let client else { return nil }

        if client.isReadOnly {
            return "This location is read-only."
        }

        guard directory.isEmpty, client.canWriteToRoot == false else { return nil }
        return "The top level is read-only. Open Documents, Library or tmp to add files."
    }

    /// Uploads into the current folder. Asks first if that would replace anything, and refuses when a
    /// file would land on a folder of the same name or the other way round, because devicectl replaces
    /// the existing item wholesale in that case.
    func upload(_ urls: [URL]) {
        guard urls.isNotEmpty, availability == .available, operation == nil else { return }

        if let uploadBlockedReason {
            statusMessage = uploadBlockedReason
            return
        }

        let names = urls.map(\.lastPathComponent)
        let repeatedNames = Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()

        guard repeatedNames.isEmpty else {
            statusMessage = "Can’t upload two items with the same name at once: \(repeatedNames.joined(separator: ", "))."
            return
        }

        let existingEntries = Dictionary((cache[directory] ?? []).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var mismatchedNames: [String] = []
        var replacedNames: [String] = []

        for url in urls {
            guard let existing = existingEntries[url.lastPathComponent] else { continue }

            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false

            if existing.isDirectory == isDirectory {
                replacedNames.append(existing.name)
            } else {
                mismatchedNames.append(existing.name)
            }
        }

        guard mismatchedNames.isEmpty else {
            statusMessage = "Can’t upload \(mismatchedNames.joined(separator: ", ")): a file and a folder can’t swap places. Rename it on the Mac first."
            return
        }

        if replacedNames.isEmpty {
            startUpload(urls, into: directory)
        } else {
            pendingUpload = PendingUpload(urls: urls, directory: directory, replacedNames: replacedNames)
        }
    }

    func confirmPendingUpload() {
        guard let pending = pendingUpload else { return }

        pendingUpload = nil

        guard operation == nil, client != nil else { return }
        startUpload(pending.urls, into: pending.directory)
    }

    func cancelPendingUpload() {
        pendingUpload = nil
    }

    private func startUpload(_ urls: [URL], into targetDirectory: String) {
        guard let client else { return }

        let requestedGeneration = generation
        let count = urls.count

        statusMessage = nil
        lastDownloadedURLs = []
        operation = Operation(kind: .upload, totalCount: count)

        operationCancellation = client.upload(urls, targetDirectory) { [weak self] result in
            guard let self, self.generation == requestedGeneration else { return }

            self.operation = nil
            self.operationCancellation = nil

            switch result {
            case .success:
                self.statusMessage = "Uploaded \(count) item\(count == 1 ? "" : "s")."
            case .failure(let error):
                self.statusMessage = error.isCancellation ? "Stopped waiting. The upload may still finish on the device." : "Upload failed: \(error.displayMessage)"
            }

            // Reload even after a failure: part of the upload may have landed.
            self.cache[targetDirectory] = nil

            if self.directory == targetDirectory {
                self.reload()
            }
        }
    }

    // MARK: - Downloading

    func canDownload(_ ids: Set<DeviceFileEntry.ID>) -> Bool {
        availability == .available && operation == nil && ids.isNotEmpty
    }

    /// Saves the given entries of the current folder into a folder on the Mac.
    func download(_ ids: Set<DeviceFileEntry.ID>, to destination: URL) {
        guard let client, canDownload(ids) else { return }

        let selectedEntries = entries.filter { ids.contains($0.id) }
        guard selectedEntries.isNotEmpty else { return }

        let requestedGeneration = generation
        let count = selectedEntries.count

        statusMessage = nil
        lastDownloadedURLs = []
        operation = Operation(kind: .download, totalCount: count)

        operationCancellation = client.download(selectedEntries, destination, { [weak self] completedCount in
            guard let self, self.generation == requestedGeneration else { return }
            self.operation?.completedCount = completedCount
        }, { [weak self] result in
            guard let self, self.generation == requestedGeneration else { return }

            self.operation = nil
            self.operationCancellation = nil

            switch result {
            case .success(let urls):
                self.lastDownloadedURLs = urls
                self.statusMessage = "Downloaded \(count) item\(count == 1 ? "" : "s") to \(destination.lastPathComponent)."
            case .failure(let error):
                self.statusMessage = error.isCancellation ? "Stopped waiting. The item being copied may still finish." : "Download failed: \(error.displayMessage)"
            }
        })
    }

    /// Stops the running operation and starts no further items.
    ///
    /// For an upload or download this is not a true cancel: once a copy has started, the device service
    /// finishes it even after devicectl is stopped (verified with Xcode 26.2), so the item in flight may
    /// still arrive. A delete does stop: removals that have not run yet don't run.
    func stopWaiting() {
        operationCancellation?.cancel()
    }

    // MARK: - Deleting

    /// Whether this container supports deleting at all. False hides Delete.
    var supportsDelete: Bool { client?.delete != nil }

    func canDelete(_ ids: Set<DeviceFileEntry.ID>) -> Bool {
        guard let client, client.delete != nil else { return false }
        return availability == .available && operation == nil && ids.isNotEmpty && (directory.isNotEmpty || client.canWriteToRoot)
    }

    /// Asks for confirmation before deleting the given entries of the current folder. Nothing is removed until `confirmPendingDelete()`.
    func requestDelete(_ ids: Set<DeviceFileEntry.ID>) {
        guard canDelete(ids) else { return }

        let selectedEntries = entries.filter { ids.contains($0.id) }
        guard selectedEntries.isNotEmpty else { return }

        pendingDelete = PendingDelete(entries: selectedEntries, directory: directory)
    }

    func cancelPendingDelete() {
        pendingDelete = nil
    }

    func confirmPendingDelete() {
        guard let pending = pendingDelete else { return }

        pendingDelete = nil

        guard let delete = client?.delete, operation == nil else { return }

        let requestedGeneration = generation
        let count = pending.entries.count

        statusMessage = nil
        lastDownloadedURLs = []
        operation = Operation(kind: .delete, totalCount: 0)

        operationCancellation = delete(pending.entries, { [weak self] removed, total in
            guard let self, self.generation == requestedGeneration else { return }
            self.operation?.totalCount = total
            self.operation?.completedCount = removed
        }, { [weak self] result in
            guard let self, self.generation == requestedGeneration else { return }

            self.operation = nil
            self.operationCancellation = nil

            switch result {
            case .success:
                self.statusMessage = "Deleted \(count) item\(count == 1 ? "" : "s")."
            case .failure(let error):
                self.statusMessage = error.isCancellation ? "Delete stopped. Items already removed stay removed." : "Delete failed: \(error.displayMessage)"
            }

            // Whatever happened, some of it may be gone: forget everything known about those paths.
            self.forget(pending.entries.map(\.path))
            self.cache[pending.directory] = nil

            if self.directory == pending.directory {
                self.reload()
            }
        })
    }

    /// Drops cached listings and navigation history for paths that were deleted, and everything below them.
    private func forget(_ paths: [String]) {
        func isGone(_ candidate: String) -> Bool {
            paths.contains { candidate == $0 || candidate.hasPrefix($0 + "/") }
        }

        cache = cache.filter { isGone($0.key) == false }
        backStack.removeAll(where: isGone)
        forwardStack.removeAll(where: isGone)
    }

    // MARK: - Dragging out

    /// Lets a row be dragged to Finder. The item is downloaded to a temporary folder only when it is dropped.
    func itemProvider(for entry: DeviceFileEntry) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = entry.name

        guard let client else { return provider }

        let contentType: UTType = entry.isDirectory ? .folder : (UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data)

        provider.registerFileRepresentation(forTypeIdentifier: contentType.identifier, fileOptions: [], visibility: .all) { completion in
            let progress = Progress(totalUnitCount: 1)
            let stagingDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("ControlRoom-drag-\(UUID().uuidString)", isDirectory: true)

            do {
                try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            } catch {
                completion(nil, false, error)
                return progress
            }

            DispatchQueue.main.async {
                let cancellation = client.download([entry], stagingDirectory, { _ in }, { result in
                    switch result {
                    case .success(let urls):
                        progress.completedUnitCount = 1
                        completion(urls.first, false, nil)
                    case .failure(let error):
                        completion(nil, false, error)
                    }

                    // The receiver copies the file while `completion` runs; tidy up a little later to be safe.
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 300) {
                        try? FileManager.default.removeItem(at: stagingDirectory)
                    }
                })

                progress.cancellationHandler = { cancellation.cancel() }
            }

            return progress
        }

        return provider
    }
}
// swiftlint:enable file_length
