//
//  DeviceCtlRunner.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Combine
import Foundation
import AppKit

extension DeviceCtl {
    /// Stops a running devicectl command and keeps the next one in a sequence from starting.
    /// Safe to call from any thread, and more than once.
    ///
    /// For file transfers this only stops waiting. The device service carries on with a copy that has
    /// started after devicectl exits, whether it is interrupted or terminated (verified with Xcode 26.2).
    final class Cancellation {
        private let lock = NSLock()
        private var cancelled = false
        private var currentHandle: DeviceCtlRunner.Handle?

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let handle = currentHandle
            currentHandle = nil
            lock.unlock()

            handle?.cancel()
        }

        /// Ties the command that is currently running to this cancellation. If `cancel()` was already called, the command is stopped right away.
        func track(_ handle: DeviceCtlRunner.Handle) {
            lock.lock()
            let alreadyCancelled = cancelled

            if alreadyCancelled == false {
                currentHandle = handle
            }

            lock.unlock()

            if alreadyCancelled {
                handle.cancel()
            }
        }
    }
}

extension CommandLineError {
    /// The error a command completes with when it is cancelled.
    static var cancelled: CommandLineError {
        .unknown(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: [NSLocalizedDescriptionKey: "Cancelled."]))
    }

    var isCancellation: Bool {
        guard case .unknown(let error) = self else { return false }
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }
}

/// Runs `devicectl` processes with a deadline. Both output pipes are read as data arrives, so a chatty
/// command can't fill a pipe and deadlock. Running processes are tracked so they can be stopped when
/// Control Room quits instead of being left behind.
final class DeviceCtlRunner {
    static let shared = DeviceCtlRunner()

    private let lock = NSLock()
    private var runningProcesses = Set<Process>()

    private init() {
        // Writing to the standard input of a command that has already exited must not kill the app.
        signal(SIGPIPE, SIG_IGN)

        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.terminateAll()
        }
    }

    /// A running command. `cancel()` stops the process and completes the command with `CommandLineError.cancelled`.
    final class Handle {
        private let lock = NSLock()
        private var cancelAction: (() -> Void)?

        fileprivate func setCancelAction(_ action: @escaping () -> Void) {
            lock.lock()
            cancelAction = action
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            let action = cancelAction
            cancelAction = nil
            lock.unlock()

            action?()
        }
    }

    /// Starts the command and calls `completion` once, on a background queue, when it exits, times out or is cancelled.
    ///
    /// `input` is written to the command's standard input, which is then closed. With `mergesErrorOutput`
    /// the command's error output is captured together with its standard output, in the order written.
    @discardableResult
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    func run(
        _ launchPath: String,
        arguments: [String],
        environmentOverrides: [String: String]?,
        timeout: TimeInterval?,
        input: Data? = nil,
        mergesErrorOutput: Bool = false,
        completion: @escaping (Result<Data, CommandLineError>) -> Void
    ) -> Handle {
        let handle = Handle()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: launchPath)
        task.arguments = arguments

        let stdin = input == nil ? nil : Pipe()

        if let stdin {
            task.standardInput = stdin
        } else {
            task.standardInput = FileHandle.nullDevice
        }

        var environment = ProcessInfo.processInfo.environment

        // An app launched from Finder has no locale set, and devicectl then prints "couldn?t" for "couldn’t".
        if environment["LANG"] == nil, environment["LC_ALL"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }

        if let environmentOverrides {
            environment.merge(environmentOverrides) { _, new in new }
        }

        task.environment = environment

        let stdout = Pipe()
        let stderr = Pipe()
        task.standardOutput = stdout
        task.standardError = mergesErrorOutput ? stdout : stderr

        let output = OutputCollector()
        let group = DispatchGroup()
        let streams: [(Pipe, OutputCollector.Stream)] = mergesErrorOutput ? [(stdout, .stdout)] : [(stdout, .stdout), (stderr, .stderr)]

        for (pipe, stream) in streams {
            group.enter()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData

                if data.isEmpty {
                    handle.readabilityHandler = nil
                    if output.close(stream) {
                        group.leave()
                    }
                } else {
                    output.append(data, to: stream)
                }
            }
        }

        group.enter()
        task.terminationHandler = { _ in group.leave() }

        do {
            try task.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            _ = output.finish()
            completion(.failure(.unknown(error)))
            return handle
        }

        track(task)

        if let stdin, let input {
            DispatchQueue.global(qos: .utility).async {
                // Throws instead of crashing if the command has already exited.
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
        }

        handle.setCancelAction { [self] in
            guard output.finish() else { return }

            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            stop(task)
            untrack(task)
            completion(.failure(.cancelled))
        }

        group.notify(queue: .global(qos: .userInitiated)) { [self] in
            guard output.finish() else { return }
            untrack(task)

            if task.terminationStatus == 0 {
                completion(.success(output.data(for: .stdout)))
            } else {
                completion(.failure(Self.failure(status: task.terminationStatus, stderr: output.data(for: .stderr), stdout: output.data(for: .stdout))))
            }
        }

        guard let timeout else { return handle }

        // Same priority as the queues that block on a command, so a waiting thread is never held up by a lower-priority one.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { [self] in
            guard output.finish() else { return }

            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            stop(task)
            untrack(task)

            let seconds = Int(timeout)
            let toolName = launchPath.hasSuffix("/xcrun") ? (arguments.first ?? "xcrun") : URL(fileURLWithPath: launchPath).lastPathComponent
            let message = "\(toolName) did not respond within \(seconds) seconds and was stopped. Check that the device is unlocked, connected and trusts this Mac."
            completion(.failure(.unknown(NSError(domain: "DeviceCtl", code: Int(ETIMEDOUT), userInfo: [NSLocalizedDescriptionKey: message]))))
        }

        return handle
    }

    /// Blocking variant for code that is already on a background queue. Never call this on the main thread.
    func runAndWait(
        _ launchPath: String,
        arguments: [String],
        environmentOverrides: [String: String]?,
        timeout: TimeInterval?,
        input: Data? = nil,
        mergesErrorOutput: Bool = false,
        cancellation: DeviceCtl.Cancellation? = nil
    ) -> Result<Data, CommandLineError> {
        let finished = DispatchSemaphore(value: 0)
        var result: Result<Data, CommandLineError> = .failure(.missingOutput)

        let handle = run(launchPath, arguments: arguments, environmentOverrides: environmentOverrides, timeout: timeout, input: input, mergesErrorOutput: mergesErrorOutput) {
            result = $0
            finished.signal()
        }

        cancellation?.track(handle)
        finished.wait()
        return result
    }

    /// Stops every devicectl process that is still running. Called when the app quits.
    func terminateAll() {
        lock.lock()
        let processes = runningProcesses
        runningProcesses.removeAll()
        lock.unlock()

        processes.forEach { $0.terminate() }
    }

    private func stop(_ task: Process) {
        guard task.isRunning else { return }
        task.terminate()

        let pid = task.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            if task.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    private func track(_ task: Process) {
        lock.lock()
        runningProcesses.insert(task)
        lock.unlock()
    }

    private func untrack(_ task: Process) {
        lock.lock()
        runningProcesses.remove(task)
        lock.unlock()
    }

    /// Turns a non-zero exit into an error whose description is devicectl's own error line.
    private static func failure(status: Int32, stderr: Data, stdout: Data) -> CommandLineError {
        let output = stderr.isEmpty ? stdout : stderr
        let text = String(data: output, encoding: .utf8) ?? ""
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.isEmpty == false }
            .map { $0.hasPrefix("ERROR: ") ? String($0.dropFirst("ERROR: ".count)) : $0 }

        // devicectl often leads with Cocoa's generic "The operation couldn’t be completed." and puts the real reason below it.
        let debugPrefix = "NSDebugDescription = "
        let debugDescription = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix(debugPrefix) }
            .map { String($0.dropFirst(debugPrefix.count)) }

        let isGeneric = firstLine?.hasPrefix("The operation couldn") ?? true
        let description = (isGeneric ? debugDescription : nil) ?? firstLine ?? "devicectl failed with exit status \(status)."
        return .unknown(NSError(domain: "DeviceCtl", code: Int(status), userInfo: [NSLocalizedDescriptionKey: description]))
    }
}

/// Thread-safe output buffers for one devicectl run, plus a flag so its completion fires only once.
private final class OutputCollector {
    enum Stream {
        case stdout
        case stderr
    }

    private let lock = NSLock()
    private var buffers: [Stream: Data] = [.stdout: Data(), .stderr: Data()]
    private var closedStreams = Set<Stream>()
    private var isFinished = false

    func append(_ data: Data, to stream: Stream) {
        lock.lock()
        buffers[stream, default: Data()].append(data)
        lock.unlock()
    }

    /// Returns true the first time a stream reaches end-of-file.
    func close(_ stream: Stream) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return closedStreams.insert(stream).inserted
    }

    /// Returns true for the first caller only: either normal completion or the timeout wins.
    func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard isFinished == false else { return false }
        isFinished = true
        return true
    }

    func data(for stream: Stream) -> Data {
        lock.lock()
        defer { lock.unlock() }
        return buffers[stream] ?? Data()
    }
}
