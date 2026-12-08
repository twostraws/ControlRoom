//
//  DeviceFileBrowserTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/7/26.
//

import Combine
@testable import Control_Room
import XCTest

final class DeviceFileBrowserTests: DeviceFileBrowserTestCase {
    // MARK: - Loading

    func testShowListsOnlyTheTopLevel() {
        showContainer()

        XCTAssertEqual(browser.availability, .available)
        XCTAssertEqual(browser.entries.map(\.name), ["Documents", "Library", "tmp"])
        XCTAssertEqual(device.listedDirectories, [""])
        XCTAssertFalse(browser.isLoading)
    }

    func testUnreadableContainerReportsWhy() {
        device.failures[""] = "The system failed to get a list of files."

        showContainer()

        XCTAssertEqual(browser.availability, .unreadable("The system failed to get a list of files."))
        XCTAssertTrue(browser.entries.isEmpty)
    }

    func testShowingTheSameContainerAgainKeepsItsPlace() {
        showContainer()
        browser.navigate(to: "Documents")

        showContainer()

        XCTAssertEqual(browser.directory, "Documents")
        XCTAssertEqual(device.listedDirectories, ["", "Documents"])
    }

    // MARK: - Navigation

    func testNavigationLoadsOneFolderAtATimeAndKeepsHistory() {
        showContainer()

        browser.navigate(to: "Documents")
        XCTAssertEqual(browser.directory, "Documents")
        XCTAssertEqual(browser.entries.map(\.name), ["logs", "a.txt", "b.txt"])
        XCTAssertEqual(device.listedDirectories, ["", "Documents"])
        XCTAssertTrue(browser.canGoBack)
        XCTAssertFalse(browser.canGoForward)

        browser.open(["Documents/logs"])
        XCTAssertEqual(browser.directory, "Documents/logs")
        XCTAssertEqual(browser.pathComponents.map(\.title), ["Example", "Documents", "logs"])
        XCTAssertEqual(browser.pathComponents.map(\.path), ["", "Documents", "Documents/logs"])

        browser.goBack()
        XCTAssertEqual(browser.directory, "Documents")
        XCTAssertTrue(browser.canGoForward)

        browser.goForward()
        XCTAssertEqual(browser.directory, "Documents/logs")

        browser.goUp()
        XCTAssertEqual(browser.directory, "Documents")

        browser.goUp()
        XCTAssertEqual(browser.directory, "")
        XCTAssertFalse(browser.canGoUp)
    }

    func testOpeningAFileDoesNotNavigate() {
        showContainer()
        browser.navigate(to: "Documents")

        browser.open(["Documents/a.txt"])

        XCTAssertEqual(browser.directory, "Documents")
    }

    func testRevisitingAFolderShowsItsCacheThenRefreshes() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.goBack()

        device.holdsListings = true
        browser.navigate(to: "Documents")

        XCTAssertEqual(browser.entries.map(\.name), ["logs", "a.txt", "b.txt"], "cached contents show before the reload finishes")
        XCTAssertTrue(browser.isLoading)

        device.finishListing(of: "Documents", with: [.file("Documents/new.txt", size: 1)])

        XCTAssertEqual(browser.entries.map(\.name), ["new.txt"])
        XCTAssertFalse(browser.isLoading)
    }

    func testListingOfAFolderThatWasLeftIsDropped() {
        showContainer()
        device.holdsListings = true

        browser.navigate(to: "Documents")
        browser.navigate(to: "Library")
        device.finishListing(of: "Documents", with: [.file("Documents/late.txt", size: 1)])

        XCTAssertEqual(browser.directory, "Library")
        XCTAssertTrue(browser.entries.isEmpty)

        device.finishListing(of: "Library", with: [.folder("Library/Caches")])

        XCTAssertEqual(browser.entries.map(\.name), ["Caches"])
    }

    func testFailedFolderListingKeepsBrowserUsable() {
        showContainer()
        device.failures["Library"] = "The device is locked."

        browser.navigate(to: "Library")

        XCTAssertEqual(browser.availability, .available)
        XCTAssertEqual(browser.errorMessage, "The device is locked.")

        browser.goBack()
        XCTAssertNil(browser.errorMessage)
        XCTAssertEqual(browser.entries.map(\.name), ["Documents", "Library", "tmp"])
    }

    // MARK: - Sorting and selection

    func testSortingKeepsFoldersFirst() {
        showContainer()
        browser.navigate(to: "Documents")

        browser.sortOrder = [KeyPathComparator(\DeviceFileEntry.sortSize, order: .reverse)]
        XCTAssertEqual(browser.entries.map(\.name), ["logs", "a.txt", "b.txt"])

        browser.sortOrder = [KeyPathComparator(\DeviceFileEntry.sortSize, order: .forward)]
        XCTAssertEqual(browser.entries.map(\.name), ["logs", "b.txt", "a.txt"])
    }

    func testRefreshDropsSelectionOfItemsThatAreGone() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.selection = ["Documents/a.txt", "Documents/b.txt"]

        device.folders["Documents"] = [.file("Documents/a.txt", size: 300)]
        browser.refresh()

        XCTAssertEqual(browser.selection, ["Documents/a.txt"])
    }

    // MARK: - Uploading

    func testUploadIsBlockedAtTheReadOnlyTopLevel() throws {
        showContainer()

        XCTAssertFalse(browser.canUpload)
        browser.upload([try makeLocalFile("new.txt")])

        XCTAssertTrue(device.uploads.isEmpty)
        XCTAssertNotNil(browser.statusMessage)
    }

    func testNothingCanBeUploadedToAReadOnlyLocation() throws {
        device.isReadOnly = true
        showContainer()
        browser.navigate(to: "Documents")

        XCTAssertFalse(browser.canUpload)
        XCTAssertEqual(browser.uploadBlockedReason, "This location is read-only.")

        browser.upload([try makeLocalFile("new.txt")])
        XCTAssertTrue(device.uploads.isEmpty)
    }

    func testUnreadableLocationExplainsWhatItIs() {
        device.failures[""] = "The system failed to get a list of files."

        browser.show(device.client, id: "device|crashlogs", title: "Crash Logs", unreadableExplanation: "Can’t read the device’s crash logs.")

        XCTAssertEqual(browser.availability, .unreadable("The system failed to get a list of files."))
        XCTAssertEqual(browser.unreadableExplanation, "Can’t read the device’s crash logs.")
    }

    func testUploadSendsEverythingInOneCallAndReloadsTheFolder() throws {
        showContainer()
        browser.navigate(to: "Documents")
        let urls = [try makeLocalFile("one.txt"), try makeLocalFile("two.txt"), try makeLocalFolder("charts")]

        browser.upload(urls)

        XCTAssertEqual(device.uploads.count, 1)
        XCTAssertEqual(device.uploads.first?.urls, urls)
        XCTAssertEqual(device.uploads.first?.directory, "Documents")
        XCTAssertEqual(browser.operation?.title, "Uploading 3 items…")
        XCTAssertFalse(browser.canUpload, "one operation at a time")

        device.folders["Documents"]?.append(.file("Documents/one.txt", size: 1))
        device.finishUpload(.success(()))

        XCTAssertNil(browser.operation)
        XCTAssertEqual(browser.statusMessage, "Uploaded 3 items.")
        XCTAssertEqual(device.listedDirectories.suffix(1), ["Documents"])
        XCTAssertTrue(browser.entries.contains { $0.name == "one.txt" })
    }

    func testUploadAsksBeforeReplacingAnExistingFile() throws {
        showContainer()
        browser.navigate(to: "Documents")

        browser.upload([try makeLocalFile("a.txt"), try makeLocalFile("fresh.txt")])

        XCTAssertTrue(device.uploads.isEmpty, "nothing is sent until the replacement is confirmed")
        XCTAssertEqual(browser.pendingUpload?.replacedNames, ["a.txt"])

        browser.confirmPendingUpload()

        XCTAssertNil(browser.pendingUpload)
        XCTAssertEqual(device.uploads.count, 1)
    }

    func testCancellingTheReplacementSendsNothing() throws {
        showContainer()
        browser.navigate(to: "Documents")

        browser.upload([try makeLocalFile("a.txt")])
        browser.cancelPendingUpload()

        XCTAssertNil(browser.pendingUpload)
        XCTAssertTrue(device.uploads.isEmpty)
    }

    func testUploadRefusesAFileThatWouldReplaceAFolder() throws {
        showContainer()
        browser.navigate(to: "Documents")

        browser.upload([try makeLocalFile("logs")])

        XCTAssertTrue(device.uploads.isEmpty)
        XCTAssertNil(browser.pendingUpload)
        XCTAssertEqual(browser.statusMessage?.contains("logs"), true)
    }

    func testFailedUploadIsReported() throws {
        showContainer()
        browser.navigate(to: "Documents")

        browser.upload([try makeLocalFile("one.txt")])
        device.finishUpload(.failure(.unknown(NSError(domain: "DeviceCtl", code: 1, userInfo: [NSLocalizedDescriptionKey: "No space left."]))))

        XCTAssertNil(browser.operation)
        XCTAssertEqual(browser.statusMessage, "Upload failed: No space left.")
    }

    // MARK: - Downloading

    func testDownloadReportsProgressAndWhereItemsWent() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.selection = ["Documents/a.txt", "Documents/logs"]

        browser.download(browser.selection, to: scratchDirectory)

        XCTAssertEqual(device.downloads.first?.paths, ["Documents/logs", "Documents/a.txt"], "in the order shown")
        XCTAssertEqual(browser.operation?.title, "Downloading 1 of 2 items…")

        device.reportDownloadProgress(1)
        XCTAssertEqual(browser.operation?.title, "Downloading 2 of 2 items…")

        let savedURLs = [scratchDirectory.appendingPathComponent("logs"), scratchDirectory.appendingPathComponent("a.txt")]
        device.finishDownload(.success(savedURLs))

        XCTAssertNil(browser.operation)
        XCTAssertEqual(browser.lastDownloadedURLs, savedURLs)
        XCTAssertEqual(browser.statusMessage, "Downloaded 2 items to \(scratchDirectory.lastPathComponent).")
    }

    func testStopWaitingReleasesTheBrowserAndSaysTheCopyMayFinish() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.download(["Documents/a.txt"], to: scratchDirectory)

        browser.stopWaiting()
        XCTAssertEqual(device.lastCancellation?.isCancelled, true)

        device.finishDownload(.failure(.cancelled))
        XCTAssertNil(browser.operation)
        XCTAssertEqual(browser.statusMessage, "Stopped waiting. The item being copied may still finish.")
    }
}
