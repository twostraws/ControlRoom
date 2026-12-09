//
//  AFCClient.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import Foundation

/// Deletes files on a physical device with `afcclient` from libimobiledevice.
///
/// devicectl has no delete command, and its only route to removing files (`copy to` with
/// `--remove-existing-content true`) erases the whole app data container. afcclient removes exactly
/// the path it is given. It is optional: it comes from Homebrew (`brew install libimobiledevice`),
/// not from Xcode, so callers must check `isAvailable`.
///
/// Things learned about afcclient 1.4.0 that this code works around:
/// - It exits with status 0 when a command fails and prints `Error: …` instead.
/// - `rm` refuses a folder that still has anything in it, and there is no recursive option.
/// - Commands sent over standard input run in one connection, which is far faster than one process per
///   path (about 1.3 seconds each), but its tokenizer mishandles quotes and backslashes, and it never
///   exits unless the input ends with `quit`.
/// - It waits forever, silently, when it can't reach the device.
enum AFCClient {
    typealias Error = CommandLineError

    /// Where Homebrew (Apple silicon, then Intel) and MacPorts install afcclient.
    static let candidatePaths = ["/opt/homebrew/bin/afcclient", "/usr/local/bin/afcclient", "/opt/local/bin/afcclient"]

    static var executablePath: String? {
        candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isAvailable: Bool { executablePath != nil }

    /// One item picked for deletion.
    struct Item: Equatable {
        /// Path relative to the root of the app data container, e.g. `Documents/logs`.
        let path: String
        /// True for a real folder, whose contents have to be removed first. False for files and symbolic links.
        let isFolder: Bool
    }

    /// One afcclient invocation.
    enum Step: Equatable {
        /// Several removals sent over standard input in a single connection.
        case batch([String])
        /// One removal passed as arguments, for paths the batch tokenizer can't take.
        case single(String)
    }

    // MARK: - Deleting

    /// Deletes the items and everything inside them. Everything to remove is worked out before anything
    /// is removed, so a failed listing deletes nothing. `progress` reports paths removed out of the total;
    /// the result is the number of paths removed. Both callbacks arrive on a background queue.
    ///
    /// Unlike a file transfer, cancelling really stops the work: removals that have not run yet don't run.
    @discardableResult
    static func delete(
        deviceUDID: String,
        bundleIdentifier: String,
        items: [Item],
        progress: @escaping (_ removed: Int, _ total: Int) -> Void,
        completion: @escaping (Result<Int, Error>) -> Void
    ) -> DeviceCtl.Cancellation {
        let cancellation = DeviceCtl.Cancellation()

        DispatchQueue.global(qos: .userInitiated).async {
            completion(deleteNow(deviceUDID: deviceUDID, bundleIdentifier: bundleIdentifier, items: items, cancellation: cancellation, progress: progress))
        }

        return cancellation
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func deleteNow(deviceUDID: String, bundleIdentifier: String, items: [Item], cancellation: DeviceCtl.Cancellation, progress: (Int, Int) -> Void) -> Result<Int, Error> {
        guard let executablePath else {
            return .failure(failure("afcclient is not installed. Install it with “brew install libimobiledevice”."))
        }

        for item in items {
            if let refusal = refusal(for: item.path) {
                return .failure(failure("Can’t delete “\(item.path)”: \(refusal)"))
            }
        }

        let domain = DeviceCtl.FileDomain.appDataContainer(bundleIdentifier)
        var paths: [String] = []

        for item in items {
            guard cancellation.isCancelled == false else { return .failure(.cancelled) }

            var contents: [DeviceCtl.AppFile] = []

            if item.isFolder {
                switch DeviceCtl.listFilesNow(deviceUDID, domain: domain, subdirectory: item.path, recursive: true, cancellation: cancellation) {
                case .success(let files):
                    contents = files
                case .failure(let error):
                    return .failure(error)
                }
            }

            paths += removalOrder(for: item, contents: contents)
        }

        let total = paths.count
        var removed = 0
        progress(removed, total)

        let baseArguments = ["-u", deviceUDID, "--container", bundleIdentifier]

        for step in steps(for: paths) {
            guard cancellation.isCancelled == false else { return .failure(.cancelled) }

            let result: Result<Data, Error>
            let count: Int

            switch step {
            case .batch(let batch):
                count = batch.count
                let input = Data(batchInput(for: batch).utf8)
                result = DeviceCtlRunner.shared.runAndWait(executablePath, arguments: baseArguments, environmentOverrides: nil, timeout: 45, input: input, mergesErrorOutput: true, cancellation: cancellation)
            case .single(let path):
                count = 1
                result = DeviceCtlRunner.shared.runAndWait(executablePath, arguments: baseArguments + ["rm", "/" + path], environmentOverrides: nil, timeout: 30, mergesErrorOutput: true, cancellation: cancellation)
            }

            switch result {
            case .failure(let error):
                if error.isCancellation {
                    return .failure(error)
                }

                return .failure(failure(explain(error), removed: removed, total: total))
            case .success(let data):
                let failures = failures(inOutput: String(decoding: data, as: UTF8.self))

                if let first = failures.first {
                    let others = failures.count > 1 ? " (and \(failures.count - 1) more)" : ""
                    return .failure(failure(explain(first) + others, removed: removed, total: total))
                }
            }

            removed += count
            progress(removed, total)
        }

        return .success(total)
    }

    // MARK: - Planning

    /// Why `path` must not be deleted, or nil when it may be.
    static func refusal(for path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)

        if path.isEmpty || components.contains(where: \.isEmpty) || components.contains(".") || components.contains("..") {
            return "it is not a plain path inside the app’s container."
        }

        if components.count < 2 {
            return "the top-level folders of an app’s container can’t be deleted."
        }

        return nil
    }

    /// The paths to remove for one item, in an order afcclient can carry out: everything inside a folder
    /// comes before the folder, deepest first. `contents` is the recursive listing of the item.
    ///
    /// Nothing is ever removed through a symbolic link: the link itself is removed, and whatever a
    /// listing reports beneath it is left alone.
    static func removalOrder(for item: Item, contents: [DeviceCtl.AppFile]) -> [String] {
        guard item.isFolder else { return [item.path] }

        let prefix = item.path + "/"
        let inside = contents.filter { $0.relativePath.hasPrefix(prefix) }
        let linkPrefixes = inside.filter(\.isSymbolicLink).map { $0.relativePath + "/" }
        var paths = Set<String>()

        for file in inside where linkPrefixes.contains(where: { file.relativePath.hasPrefix($0) }) == false {
            // Include the folders on the way down too, in case a listing only names the files.
            var path = file.relativePath

            while path.count > item.path.count, paths.insert(path).inserted {
                path = String(path[..<(path.lastIndex(of: "/") ?? path.startIndex)])
            }
        }

        let ordered = paths.sorted { lhs, rhs in
            let lhsDepth = lhs.filter { $0 == "/" }.count
            let rhsDepth = rhs.filter { $0 == "/" }.count
            return lhsDepth == rhsDepth ? lhs < rhs : lhsDepth > rhsDepth
        }

        return ordered + [item.path]
    }

    /// Whether a path can be sent in a batch. Only plain printable ASCII without quotes or backslashes
    /// is known to survive afcclient's tokenizer; anything else goes through as arguments instead.
    static func isBatchSafe(_ path: String) -> Bool {
        path.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value <= 0x7E && scalar != "\"" && scalar != "'" && scalar != "\\"
        }
    }

    /// Groups paths into afcclient invocations without changing their order.
    static func steps(for paths: [String], batchSize: Int = 200) -> [Step] {
        var steps: [Step] = []
        var batch: [String] = []

        func flush() {
            if batch.isNotEmpty {
                steps.append(.batch(batch))
                batch = []
            }
        }

        for path in paths {
            if isBatchSafe(path) {
                batch.append(path)

                if batch.count == batchSize {
                    flush()
                }
            } else {
                flush()
                steps.append(.single(path))
            }
        }

        flush()
        return steps
    }

    /// The standard input for a batch. It has to end with `quit`, or afcclient never exits.
    static func batchInput(for paths: [String]) -> String {
        (paths.map { "rm \"/\($0)\"" } + ["quit"]).joined(separator: "\n") + "\n"
    }

    /// The failures afcclient reported in its output, without the prompt and its color codes. A path
    /// that was already gone is not a failure.
    static func failures(inOutput output: String) -> [String] {
        output
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> String? in
                guard let marker = line.range(of: "error: ", options: .caseInsensitive) else { return nil }
                return line[marker.upperBound...].trimmingCharacters(in: .whitespaces)
            }
            .filter { $0.hasSuffix("Not found (8)") == false }
    }

    // MARK: - Errors

    private static func explain(_ message: String) -> String {
        if message.contains("InstallationLookupFailed") || message.contains("ApplicationLookupFailed") {
            return "afcclient can’t open this app’s container. It only works with development builds."
        }

        return message
    }

    private static func explain(_ error: Error) -> String {
        if case .unknown(let underlying) = error, (underlying as NSError).code == Int(ETIMEDOUT) {
            return "afcclient didn’t respond. Deleting needs the device unlocked and connected by cable."
        }

        return explain(error.displayMessage)
    }

    private static func failure(_ message: String, removed: Int = 0, total: Int = 0) -> Error {
        let prefix = removed > 0 ? "Removed \(removed) of \(total) items, then stopped. " : ""
        return .unknown(NSError(domain: "AFCClient", code: 1, userInfo: [NSLocalizedDescriptionKey: prefix + message]))
    }
}
