//
//  DeviceFileBrowserDeleteTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/7/26.
//

import Combine
@testable import Control_Room
import XCTest

final class DeviceFileBrowserDeleteTests: DeviceFileBrowserTestCase {
    // MARK: - Deleting

    func testDeleteIsUnavailableWhenTheClientCannotDelete() {
        device.supportsDelete = false
        showContainer()
        browser.navigate(to: "Documents")

        XCTAssertFalse(browser.supportsDelete)
        XCTAssertFalse(browser.canDelete(["Documents/a.txt"]))

        browser.requestDelete(["Documents/a.txt"])
        XCTAssertNil(browser.pendingDelete)
    }

    func testTopLevelFoldersCannotBeDeleted() {
        showContainer()

        XCTAssertTrue(browser.supportsDelete)
        XCTAssertFalse(browser.canDelete(["Documents"]))

        browser.requestDelete(["Documents"])
        XCTAssertNil(browser.pendingDelete)
        XCTAssertTrue(device.deletes.isEmpty)
    }

    func testDeleteRemovesNothingUntilItIsConfirmed() {
        showContainer()
        browser.navigate(to: "Documents")

        browser.requestDelete(["Documents/a.txt", "Documents/logs"])

        XCTAssertTrue(device.deletes.isEmpty)
        XCTAssertEqual(browser.pendingDelete?.entries.map(\.name), ["logs", "a.txt"])
        XCTAssertEqual(browser.pendingDelete?.title, "Delete 2 items?")
        XCTAssertEqual(browser.pendingDelete?.message, "This removes them from the device right away and can’t be undone. Everything inside the folder is deleted too.")

        browser.cancelPendingDelete()

        XCTAssertNil(browser.pendingDelete)
        XCTAssertTrue(device.deletes.isEmpty)
    }

    func testConfirmedDeleteReportsProgressThenReloadsTheFolder() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.requestDelete(["Documents/a.txt", "Documents/logs"])
        XCTAssertEqual(browser.pendingDelete?.directory, "Documents")

        browser.confirmPendingDelete()

        XCTAssertNil(browser.pendingDelete)
        XCTAssertEqual(device.deletes, [["Documents/logs", "Documents/a.txt"]])
        XCTAssertEqual(browser.operation?.title, "Working out what to delete…")
        XCTAssertEqual(browser.operation?.isIndeterminate, true)
        XCTAssertEqual(browser.operation?.stopTitle, "Stop")
        XCTAssertFalse(browser.canDelete(["Documents/b.txt"]), "one operation at a time")

        device.reportDeleteProgress(removed: 1, total: 3)
        XCTAssertEqual(browser.operation?.title, "Deleted 1 of 3 items…")
        XCTAssertEqual(browser.operation?.isIndeterminate, false)

        device.folders["Documents"] = [.file("Documents/b.txt", size: 20)]
        device.finishDelete(.success(3))

        XCTAssertNil(browser.operation)
        XCTAssertEqual(browser.statusMessage, "Deleted 2 items.")
        XCTAssertEqual(browser.entries.map(\.name), ["b.txt"])
        XCTAssertEqual(device.listedDirectories.suffix(1), ["Documents"])
    }

    func testDeletingOneFileNamesItInTheConfirmation() {
        showContainer()
        browser.navigate(to: "Documents")

        browser.requestDelete(["Documents/a.txt"])

        XCTAssertEqual(browser.pendingDelete?.title, "Delete “a.txt”?")
        XCTAssertEqual(browser.pendingDelete?.message, "This removes it from the device right away and can’t be undone.")
    }

    func testDeletedFoldersAreForgottenFromCacheAndHistory() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.navigate(to: "Documents/logs")
        browser.goBack()
        XCTAssertTrue(browser.canGoForward)

        browser.requestDelete(["Documents/logs"])
        browser.confirmPendingDelete()
        device.folders["Documents"] = [.file("Documents/a.txt", size: 300), .file("Documents/b.txt", size: 20)]
        device.folders["Documents/logs"] = nil
        device.finishDelete(.success(2))

        XCTAssertFalse(browser.canGoForward, "there is no going forward into a folder that was deleted")
        XCTAssertEqual(browser.entries.map(\.name), ["a.txt", "b.txt"])

        browser.goBack()
        XCTAssertEqual(browser.directory, "", "history before the deleted folder is intact")
    }

    func testFailedDeleteSaysWhyAndStillReloads() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.requestDelete(["Documents/a.txt"])
        browser.confirmPendingDelete()
        let listingsBefore = device.listedDirectories.count

        device.finishDelete(.failure(.unknown(NSError(domain: "AFCClient", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to remove '/Documents/a.txt': Permission denied (10)"]))))

        XCTAssertNil(browser.operation)
        XCTAssertEqual(browser.statusMessage, "Delete failed: Failed to remove '/Documents/a.txt': Permission denied (10)")
        XCTAssertEqual(device.listedDirectories.count, listingsBefore + 1)
    }

    func testStoppedDeleteSaysRemovedItemsStayRemoved() {
        showContainer()
        browser.navigate(to: "Documents")
        browser.requestDelete(["Documents/logs"])
        browser.confirmPendingDelete()

        browser.stopWaiting()
        XCTAssertEqual(device.lastCancellation?.isCancelled, true)

        device.finishDelete(.failure(.cancelled))
        XCTAssertEqual(browser.statusMessage, "Delete stopped. Items already removed stay removed.")
    }

    func testResultsForAContainerThatWasLeftAreDropped() throws {
        showContainer(id: "device|com.example.first")
        browser.navigate(to: "Documents")
        browser.upload([try makeLocalFile("one.txt")])

        showContainer(id: "device|com.example.second")
        device.finishUpload(.success(()))

        XCTAssertEqual(browser.directory, "")
        XCTAssertNil(browser.operation)
        XCTAssertNil(browser.statusMessage)
    }
}
