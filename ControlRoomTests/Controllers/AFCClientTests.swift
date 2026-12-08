//
//  AFCClientTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

@testable import Control_Room
import XCTest

final class AFCClientTests: XCTestCase {
    private func file(_ path: String, isDirectory: Bool = false, isSymbolicLink: Bool = false) -> DeviceCtl.AppFile {
        DeviceCtl.AppFile(name: URL(fileURLWithPath: path).lastPathComponent, relativePath: path, isDirectory: isDirectory, size: 1, lastModDate: nil, isSymbolicLink: isSymbolicLink)
    }

    // MARK: - What may be deleted

    func testTopLevelFoldersAndOddPathsAreRefused() {
        XCTAssertNotNil(AFCClient.refusal(for: "Documents"))
        XCTAssertNotNil(AFCClient.refusal(for: "Library"))
        XCTAssertNotNil(AFCClient.refusal(for: ""))
        XCTAssertNotNil(AFCClient.refusal(for: "/Documents/a.txt"))
        XCTAssertNotNil(AFCClient.refusal(for: "Documents/a.txt/"))
        XCTAssertNotNil(AFCClient.refusal(for: "Documents//a.txt"))
        XCTAssertNotNil(AFCClient.refusal(for: "Documents/../Library/Preferences"))
        XCTAssertNotNil(AFCClient.refusal(for: "Documents/./a.txt"))

        XCTAssertNil(AFCClient.refusal(for: "Documents/a.txt"))
        XCTAssertNil(AFCClient.refusal(for: "Library/Caches/com.example/..hidden"))
    }

    // MARK: - Order of removal

    func testAFileIsRemovedOnItsOwn() {
        let item = AFCClient.Item(path: "Documents/a.txt", isFolder: false)

        XCTAssertEqual(AFCClient.removalOrder(for: item, contents: []), ["Documents/a.txt"])
    }

    func testFolderContentsComeBeforeTheFolderDeepestFirst() {
        let item = AFCClient.Item(path: "Documents/logs", isFolder: true)
        let contents = [
            file("Documents/logs/today.log"),
            file("Documents/logs/old", isDirectory: true),
            file("Documents/logs/old/2025", isDirectory: true),
            file("Documents/logs/old/2025/jan.log"),
            file("Documents/logs/old/readme.txt")
        ]

        XCTAssertEqual(AFCClient.removalOrder(for: item, contents: contents), [
            "Documents/logs/old/2025/jan.log",
            "Documents/logs/old/2025",
            "Documents/logs/old/readme.txt",
            "Documents/logs/old",
            "Documents/logs/today.log",
            "Documents/logs"
        ])
    }

    func testFoldersMissingFromTheListingAreStillRemoved() {
        let item = AFCClient.Item(path: "Documents/logs", isFolder: true)
        let contents = [file("Documents/logs/old/2025/jan.log")]

        XCTAssertEqual(AFCClient.removalOrder(for: item, contents: contents), [
            "Documents/logs/old/2025/jan.log",
            "Documents/logs/old/2025",
            "Documents/logs/old",
            "Documents/logs"
        ])
    }

    func testNothingIsRemovedThroughASymbolicLink() {
        let item = AFCClient.Item(path: "Documents/work", isFolder: true)
        let contents = [
            file("Documents/work/link", isDirectory: true, isSymbolicLink: true),
            file("Documents/work/link/precious.db"),
            file("Documents/work/link/sub", isDirectory: true),
            file("Documents/work/notes.txt")
        ]

        XCTAssertEqual(AFCClient.removalOrder(for: item, contents: contents), [
            "Documents/work/link",
            "Documents/work/notes.txt",
            "Documents/work"
        ])
    }

    func testListingEntriesOutsideTheFolderAreIgnored() {
        let item = AFCClient.Item(path: "Documents/logs", isFolder: true)
        let contents = [file("Documents/logs-archive/keep.log"), file("Documents/logs/today.log")]

        XCTAssertEqual(AFCClient.removalOrder(for: item, contents: contents), ["Documents/logs/today.log", "Documents/logs"])
    }

    // MARK: - Batching

    func testOnlyPlainNamesGoInABatch() {
        XCTAssertTrue(AFCClient.isBatchSafe("Documents/dir with space/file (1).txt"))
        XCTAssertFalse(AFCClient.isBatchSafe("Documents/it's.txt"))
        XCTAssertFalse(AFCClient.isBatchSafe("Documents/\"quoted\".txt"))
        XCTAssertFalse(AFCClient.isBatchSafe("Documents/back\\slash.txt"))
        XCTAssertFalse(AFCClient.isBatchSafe("Documents/café.pdf"))
        XCTAssertFalse(AFCClient.isBatchSafe("Documents/line\nbreak.txt"))
    }

    func testStepsKeepTheOrderAndIsolatePathsABatchCannotTake() {
        let paths = ["Documents/d/a.txt", "Documents/d/b.txt", "Documents/d/it's.txt", "Documents/d/c.txt", "Documents/d"]

        XCTAssertEqual(AFCClient.steps(for: paths), [
            .batch(["Documents/d/a.txt", "Documents/d/b.txt"]),
            .single("Documents/d/it's.txt"),
            .batch(["Documents/d/c.txt", "Documents/d"])
        ])
    }

    func testLargeRunsAreSplitIntoSeveralBatches() {
        let paths = (1...5).map { "Documents/d/\($0).txt" }

        XCTAssertEqual(AFCClient.steps(for: paths, batchSize: 2), [
            .batch(["Documents/d/1.txt", "Documents/d/2.txt"]),
            .batch(["Documents/d/3.txt", "Documents/d/4.txt"]),
            .batch(["Documents/d/5.txt"])
        ])
    }

    func testBatchInputQuotesPathsAndEndsWithQuit() {
        // Without the final quit, afcclient never exits.
        XCTAssertEqual(AFCClient.batchInput(for: ["Documents/dir with space/a.txt", "Documents/b.txt"]), """
        rm "/Documents/dir with space/a.txt"
        rm "/Documents/b.txt"
        quit

        """)
    }

    // MARK: - Reading afcclient's output

    func testFailuresAreReadFromOutputBecauseTheExitStatusIsAlwaysZero() {
        let prompt = "\u{1B}[0;30m\u{1B}[47mafc:\u{1B}[m\u{1B}[1;33m\u{1B}[44m/\u{1B}[m > "
        let output = prompt + "Error: Failed to remove '/Documents/d': Directory not empty (33)\n" + prompt + prompt + "Error: Failed to remove '/SystemData': Permission denied (10)\n" + prompt

        XCTAssertEqual(AFCClient.failures(inOutput: output), [
            "Failed to remove '/Documents/d': Directory not empty (33)",
            "Failed to remove '/SystemData': Permission denied (10)"
        ])
    }

    func testAnItemThatWasAlreadyGoneIsNotAFailure() {
        XCTAssertEqual(AFCClient.failures(inOutput: "Error: Failed to remove '/Documents/nope.txt': Not found (8)\n"), [])
    }

    func testLookupFailuresAreReported() {
        XCTAssertEqual(AFCClient.failures(inOutput: "ERROR: InstallationLookupFailed\nThe App 'x' is either not present on the device…\n"), ["InstallationLookupFailed"])
    }

    func testCleanOutputHasNoFailures() {
        XCTAssertEqual(AFCClient.failures(inOutput: "\u{1B}[0;30mafc:\u{1B}[m > \u{1B}[0;30mafc:\u{1B}[m > "), [])
    }

    // MARK: - Runner features afcclient needs

    func testRunnerFeedsStandardInput() {
        let result = DeviceCtlRunner.shared.runAndWait("/bin/cat", arguments: [], environmentOverrides: nil, timeout: 20, input: Data("rm \"/a\"\nquit\n".utf8))

        guard case .success(let data) = result else {
            return XCTFail("Expected success, got \(result)")
        }
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "rm \"/a\"\nquit\n")
    }

    func testRunnerSurvivesACommandThatExitsWithoutReadingItsInput() {
        let result = DeviceCtlRunner.shared.runAndWait("/usr/bin/true", arguments: [], environmentOverrides: nil, timeout: 20, input: Data(repeating: 0x61, count: 500_000))

        guard case .success = result else {
            return XCTFail("Expected success, got \(result)")
        }
    }

    func testRunnerCanCaptureErrorOutputWithStandardOutput() {
        let result = DeviceCtlRunner.shared.runAndWait("/bin/sh", arguments: ["-c", "echo out; echo err 1>&2"], environmentOverrides: nil, timeout: 20, mergesErrorOutput: true)

        guard case .success(let data) = result else {
            return XCTFail("Expected success, got \(result)")
        }
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "out\nerr\n")
    }
}
