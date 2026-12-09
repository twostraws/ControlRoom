//
//  DeviceCtlSubCommandsTests.swift
//  ControlRoomTests
//
//  Created by GitHub Copilot on 1/28/26.
//

@testable import Control_Room
import XCTest

final class DeviceCtlSubCommandsTests: XCTestCase {
    func testListingAppsCanAskForTheirAppGroups() {
        let command: DeviceCtl.Command = .listApps("DEVICE-ID", flags: [.jsonOutput("/tmp/apps.json"), .includeAllApps, .includeAppGroupIdentifiers])

        XCTAssertEqual(
            command.arguments,
            ["devicectl", "device", "info", "apps", "--device", "DEVICE-ID", "--json-output", "/tmp/apps.json", "--include-all-apps", "--include-app-group-identifiers"]
        )
    }

    func testListDevicesWithJSONOutputFlag() throws {
        let command: DeviceCtl.Command = .list(.devices(), flags: [.jsonOutput("/tmp/out.json")])
        XCTAssertEqual(command.arguments, ["devicectl", "list", "devices", "--json-output", "/tmp/out.json"])
    }

    func testLaunchPlacesOptionsBeforeBundleIdentifier() throws {
      let command: DeviceCtl.Command = .launch(
        "DEVICE-ID",
        appBundleId: "com.example.app",
        options: [.payloadURL("exampleapp://route?plan_id=AUTO1"), .terminateExisting]
      )

      XCTAssertEqual(
        command.arguments,
        [
          "devicectl",
          "device",
          "process",
          "launch",
          "--device",
          "DEVICE-ID",
          "--payload-url",
          "exampleapp://route?plan_id=AUTO1",
          "--terminate-existing",
          "com.example.app"
        ]
      )
    }

    func testDeviceListDecoding() throws {
        let json = """
        {
          "result": {
            "devices": [
              {
                "hardwareProperties": { "udid": "1111-2222", "platform": "ios" },
                "deviceProperties": { "name": "John's iPhone", "osVersionNumber": "17.2" },
                "connectionProperties": { "pairingState": "paired", "tunnelState": "connected", "transportType": "wired" }
              },
              {
                "hardwareProperties": { "udid": "3333-4444", "platform": "tvos" },
                "deviceProperties": { "name": "Apple TV", "osVersionNumber": "17.1" },
                "connectionProperties": { "pairingState": "paired", "tunnelState": "unavailable", "transportType": "wifi" }
              },
              {
                "hardwareProperties": { "udid": "5555-6666", "platform": "ios" },
                "deviceProperties": { "name": "New iPad" },
                "connectionProperties": { "pairingState": "unpaired", "tunnelState": "unavailable" }
              }
            ]
          }
        }
        """

        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(DeviceCtl.DeviceList.self, from: data)

        XCTAssertEqual(decoded.devices.count, 3)
        XCTAssertEqual(decoded.devices[0].name, "John's iPhone")
        XCTAssertEqual(decoded.devices[0].platform, .iOS)
        XCTAssertEqual(decoded.devices[0].connectionState, .connected)
        XCTAssertEqual(decoded.devices[1].platform, .tvOS)
        // Paired but not reachable right now is its own state, shown as "Paired" in the device list.
        XCTAssertEqual(decoded.devices[1].connectionState, .paired)
        XCTAssertEqual(decoded.devices[1].isPaired, true)
        XCTAssertEqual(decoded.devices[1].isConnected, false)
        // Only a device that isn't paired at all counts as disconnected.
        XCTAssertEqual(decoded.devices[2].connectionState, .disconnected)
        XCTAssertEqual(decoded.devices[2].isPaired, false)
    }

      func testOpenURLForAppUnwrapsWrappedDeepLinkTarget() throws {
        let wrappedURL = "https://example.com/launch?URL=exampleapp://registration?name=TEST_USER&company=Example%20Company&authToken=00000000-0000-0000-0000-000000000000&server=https%3A%2F%2Fapi.example.com%2Fsync%2F"

        let command: DeviceCtl.Command = .openURL(
          "DEVICE-ID",
          url: wrappedURL,
          appBundleId: "com.example.app",
          options: [.terminateExisting]
        )

        XCTAssertEqual(
          command.arguments,
          [
            "devicectl",
            "device",
            "process",
            "launch",
            "--device",
            "DEVICE-ID",
            "--payload-url",
            "exampleapp://registration?name=TEST_USER&company=Example Company&authToken=00000000-0000-0000-0000-000000000000&server=https://api.example.com/sync/",
            "--terminate-existing",
            "com.example.app"
          ]
        )
      }

      func testOpenURLForSafariKeepsWrappedURLIntact() throws {
        let wrappedURL = "https://example.com/launch?URL=exampleapp://registration?name=TEST_USER&company=Example%20Company"

        let command: DeviceCtl.Command = .openURL("DEVICE-ID", url: wrappedURL)

        XCTAssertEqual(
          command.arguments,
          [
            "devicectl",
            "device",
            "process",
            "launch",
            "--device",
            "DEVICE-ID",
            "--payload-url",
            wrappedURL,
            "com.apple.mobilesafari"
          ]
        )
      }

    func testDefaultTimeouts() {
        XCTAssertEqual(DeviceCtl.defaultTimeout(for: .listApps("D", flags: [])), 45)
        XCTAssertEqual(DeviceCtl.defaultTimeout(for: .install("D", appBundle: "/tmp/A.app")), 15 * 60)
        XCTAssertEqual(DeviceCtl.defaultTimeout(for: .copyFrom("D", domain: .temporary("scratch"), source: "a.txt")), 60 * 60)
        XCTAssertEqual(DeviceCtl.defaultTimeout(for: .pair("D")), 2 * 60)
        XCTAssertNil(DeviceCtl.defaultTimeout(for: .launch("D", appBundleId: "com.example", options: [.console])))
        XCTAssertNil(DeviceCtl.defaultTimeout(for: .observeNotifications("D", names: ["n"], sessionTimeout: 5, timeout: 10)))
    }

    func testRunnerStopsCommandAtTimeout() {
        let start = Date()
        let result = DeviceCtlRunner.shared.runAndWait("/bin/sleep", arguments: ["30"], environmentOverrides: nil, timeout: 1)

        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        guard case .failure(.unknown(let error)) = result else {
            return XCTFail("Expected a timeout failure, got \(result)")
        }
        XCTAssertEqual((error as NSError).code, Int(ETIMEDOUT))
    }

    func testRunnerDrainsLargeOutputOnBothPipes() {
        // Well over the 64 KB pipe buffer on both streams: waiting for exit before reading would deadlock.
        let script = "head -c 300000 /dev/zero | tr '\\0' a; head -c 300000 /dev/zero | tr '\\0' b 1>&2"
        let result = DeviceCtlRunner.shared.runAndWait("/bin/sh", arguments: ["-c", script], environmentOverrides: nil, timeout: 20)

        guard case .success(let data) = result else {
            return XCTFail("Expected success, got \(result)")
        }
        XCTAssertEqual(data.count, 300000)
    }

    func testRunnerReportsNonZeroExitWithErrorLine() {
        let result = DeviceCtlRunner.shared.runAndWait("/bin/sh", arguments: ["-c", "echo 'ERROR: The device is locked.' 1>&2; exit 3"], environmentOverrides: nil, timeout: 20)

        guard case .failure(.unknown(let error)) = result else {
            return XCTFail("Expected failure, got \(result)")
        }
        XCTAssertEqual((error as NSError).code, 3)
        XCTAssertEqual(error.localizedDescription, "The device is locked.")
    }

    // MARK: - Device list

    func testDevicesAreNamedAndPicturedByKind() throws {
        let json = """
        {"result": {"devices": [
          {"hardwareProperties": {"udid": "A", "platform": "iOS", "deviceType": "iPad", "reality": "physical"}, "deviceProperties": {"name": "Test iPad", "osVersionNumber": "27.2.1"}},
          {"hardwareProperties": {"udid": "B", "platform": "iOS", "deviceType": "iPhone"}, "deviceProperties": {"name": "Phone", "osVersionNumber": "27.2"}},
          {"hardwareProperties": {"udid": "C", "platform": "tvOS"}, "deviceProperties": {"name": "TV"}}
        ]}}
        """
        let devices = try JSONDecoder().decode(DeviceCtl.DeviceList.self, from: Data(json.utf8)).devices

        XCTAssertEqual(devices.map(\.symbolName), ["ipad", "iphone", "appletv"])
        XCTAssertEqual(devices.map(\.osDescription), ["iPadOS 27.2.1", "iOS 27.2", nil])
        XCTAssertEqual(devices.map(\.osName), ["iPadOS", "iOS", "tvOS"])
    }

    func testFileDomains() {
        XCTAssertEqual(DeviceCtl.FileDomain.systemCrashLogs.arguments, ["--domain-type", "systemCrashLogs"])
        XCTAssertEqual(DeviceCtl.FileDomain.appGroupDataContainer("group.com.example.shared").arguments, ["--domain-type", "appGroupDataContainer", "--domain-identifier", "group.com.example.shared"])
    }

    // MARK: - Device Hub

    func testDeviceHubLinks() {
        // The format Device Hub 27.2 accepts: the device goes in an "id" query item.
        XCTAssertEqual(DeviceHub.openURL(forDeviceID: "00008101-000A1B2C3D4E5F01")?.absoluteString, "devices://device/open?id=00008101-000A1B2C3D4E5F01")
        XCTAssertEqual(DeviceHub.selectURL(forDeviceID: "11111111-2222-3333-4444-555555555555")?.absoluteString, "devices://manage/select?id=11111111-2222-3333-4444-555555555555")
    }

    // MARK: - Files

    func testListFilesListsOneFolderOfADomain() {
        let command: DeviceCtl.Command = .listFiles("D", domain: .appDataContainer("com.example.app"), subdirectory: "Documents/logs", flags: [.jsonOutput("/tmp/out.json"), .noRecurse])

        XCTAssertEqual(command.arguments, [
            "devicectl", "device", "info", "files", "--device", "D",
            "--domain-type", "appDataContainer", "--domain-identifier", "com.example.app",
            "--subdirectory", "Documents/logs",
            "--json-output", "/tmp/out.json", "--no-recurse"
        ])
    }

    func testUploadOfOneItemNamesItsFinalPath() {
        // With a single source devicectl treats the destination as the item's own path, and replaces a folder found there.
        let command: DeviceCtl.Command = .upload("D", domain: .appDataContainer("com.example.app"), sourceURLs: [URL(fileURLWithPath: "/tmp/plan.eff")], directory: "Documents")

        XCTAssertEqual(command.arguments, [
            "devicectl", "device", "copy", "to", "--device", "D",
            "--source", "/tmp/plan.eff",
            "--destination", "Documents/plan.eff",
            "--domain-type", "appDataContainer", "--domain-identifier", "com.example.app",
            "--remove-existing-content", "false"
        ])
    }

    func testUploadOfSeveralItemsIsOneCommandIntoTheFolder() {
        let urls = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/charts")]
        let command: DeviceCtl.Command = .upload("D", domain: .temporary("scratch"), sourceURLs: urls, directory: "Documents")

        XCTAssertEqual(command.arguments, [
            "devicectl", "device", "copy", "to", "--device", "D",
            "--source", "/tmp/a.txt", "--source", "/tmp/charts",
            "--destination", "Documents",
            "--domain-type", "temporary", "--domain-identifier", "scratch",
            "--remove-existing-content", "false"
        ])
    }

    func testUploadOfSeveralItemsToTheTopLevelStillNamesADestination() {
        // devicectl rejects several sources without a destination.
        let urls = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")]
        let command: DeviceCtl.Command = .upload("D", domain: .temporary("scratch"), sourceURLs: urls, directory: "")

        XCTAssertEqual(command.arguments[command.arguments.firstIndex(of: "--destination")! + 1], ".")
    }

    func testRunnerPrefersTheSpecificReasonOverTheGenericOne() {
        let script = "printf 'ERROR: The operation couldn\\342\\200\\231t be completed. (CoreDevice.ActionError error 3.)\\n       NSDebugDescription = The system failed to get a list of files.\\n' 1>&2; exit 1"
        let result = DeviceCtlRunner.shared.runAndWait("/bin/sh", arguments: ["-c", script], environmentOverrides: nil, timeout: 20)

        guard case .failure(.unknown(let error)) = result else {
            return XCTFail("Expected failure, got \(result)")
        }
        XCTAssertEqual(error.localizedDescription, "The system failed to get a list of files.")
    }

    func testListedPathsAreMadeRelativeToTheDomainRoot() {
        let file = DeviceCtl.AppFile(name: "today.log", relativePath: "today.log", isDirectory: false, size: 5, lastModDate: nil)

        XCTAssertEqual(file.relocated(under: "Documents/logs").relativePath, "Documents/logs/today.log")
        XCTAssertEqual(file.relocated(under: "").relativePath, "today.log")
    }

    func testDownloadsNeverOverwriteExistingItems() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("availableURL-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertEqual(DeviceCtl.availableURL(forItemNamed: "log.txt", in: directory).lastPathComponent, "log.txt")

        try Data().write(to: directory.appendingPathComponent("log.txt"))
        XCTAssertEqual(DeviceCtl.availableURL(forItemNamed: "log.txt", in: directory).lastPathComponent, "log 2.txt")

        try Data().write(to: directory.appendingPathComponent("log 2.txt"))
        XCTAssertEqual(DeviceCtl.availableURL(forItemNamed: "log.txt", in: directory).lastPathComponent, "log 3.txt")
    }

    func testCancellingStopsARunningCommand() {
        let finished = expectation(description: "command finished")
        let start = Date()
        var result: Result<Data, CommandLineError>?

        let handle = DeviceCtlRunner.shared.run("/bin/sleep", arguments: ["30"], environmentOverrides: nil, timeout: 60) {
            result = $0
            finished.fulfill()
        }

        handle.cancel()
        wait(for: [finished], timeout: 10)

        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        guard case .failure(let error) = result else {
            return XCTFail("Expected a cancellation failure")
        }
        XCTAssertTrue(error.isCancellation)
    }

    func testCancellationRequestedEarlyStopsTheNextCommand() {
        let cancellation = DeviceCtl.Cancellation()
        cancellation.cancel()

        let result = DeviceCtlRunner.shared.runAndWait("/bin/sleep", arguments: ["30"], environmentOverrides: nil, timeout: 60, cancellation: cancellation)

        guard case .failure(let error) = result else {
            return XCTFail("Expected a cancellation failure")
        }
        XCTAssertTrue(error.isCancellation)
    }
}
