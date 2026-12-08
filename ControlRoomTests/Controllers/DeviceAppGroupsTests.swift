//
//  DeviceAppGroupsTests.swift
//  ControlRoomTests
//
//  Created by Claude on 12/8/26.
//

@testable import Control_Room
import XCTest

final class DeviceAppGroupsTests: XCTestCase {
    private func apps(_ json: String) throws -> [DeviceCtl.AppInfo] {
        try JSONDecoder().decode(DeviceCtl.ApplicationsList.self, from: Data(json.utf8)).apps
    }

    private func app(_ name: String, _ bundleID: String, groups: String? = nil) -> String {
        let groupsField = groups.map { ", \"appGroupIdentifiers\": \($0)" } ?? ""
        return """
        { "bundleIdentifier": "\(bundleID)", "name": "\(name)", "url": "file:///private/var/containers/Bundle/Application/A/\(name).app/",
          "builtByDeveloper": true, "defaultApp": false, "removable": true\(groupsField) }
        """
    }

    private func list(_ apps: [String]) -> String {
        "{ \"result\": { \"apps\": [\(apps.joined(separator: ","))] } }"
    }

    private let shared = DeviceCtl.AppGroup(identifier: "group.com.example.shared", appNames: ["Editor", "Viewer"], bundleIdentifiers: ["com.example.editor", "com.example.viewer"])
    private let cache = DeviceCtl.AppGroup(identifier: "group.com.example.cache", appNames: ["Viewer"], bundleIdentifiers: ["com.example.viewer"])

    // MARK: - Reading the list

    func testGroupsAreListedOnceWithTheAppsThatShareThem() throws {
        let json = list([
            app("Viewer", "com.example.viewer", groups: "[\"group.com.example.shared\", \"group.com.example.cache\"]"),
            app("Editor", "com.example.editor", groups: "[\"group.com.example.shared\"]"),
            app("Notes", "com.example.notes", groups: "[]")
        ])

        XCTAssertEqual(DeviceCtl.AppGroup.groups(from: try apps(json)), [cache, shared])
    }

    func testAppsListedWithoutGroupsGiveNone() throws {
        // What devicectl sends when it wasn't asked for groups, or doesn't know the option.
        let json = list([app("Viewer", "com.example.viewer"), app("Editor", "com.example.editor")])

        XCTAssertEqual(DeviceCtl.AppGroup.groups(from: try apps(json)), [])
    }

    func testTitleNamesTheAppsThatShareTheGroup() {
        XCTAssertEqual(DeviceAppGroupPicker.title(for: shared), "group.com.example.shared – Editor, Viewer")
        XCTAssertEqual(DeviceAppGroupPicker.title(for: DeviceCtl.AppGroup(identifier: "group.com.example.empty", appNames: [], bundleIdentifiers: [])), "group.com.example.empty")
    }

    // MARK: - Choosing a group

    private func preferred(current: String = "", isTyping: Bool = false, app: String = "com.example.notes", groups: [DeviceCtl.AppGroup]? = nil) -> String {
        DeviceAppGroupPicker.preferredGroupID(current: current, isTyping: isTyping, selectedBundleID: app, groups: groups ?? [cache, shared])
    }

    func testTheSelectedAppsOwnGroupIsChosen() {
        XCTAssertEqual(preferred(app: "com.example.editor"), "group.com.example.shared")
        // Following the selected app, even when another listed group was showing.
        XCTAssertEqual(preferred(current: "group.com.example.cache", app: "com.example.editor"), "group.com.example.shared")
    }

    func testAGroupOfTheSelectedAppThatIsAlreadyShowingStays() {
        XCTAssertEqual(preferred(current: "group.com.example.shared", app: "com.example.viewer"), "group.com.example.shared")
        XCTAssertEqual(preferred(current: "group.com.example.cache", app: "com.example.viewer"), "group.com.example.cache")
    }

    func testAnAppWithoutGroupsKeepsWhatIsShowingOrFallsBackToTheFirstListed() {
        XCTAssertEqual(preferred(current: "group.com.example.shared"), "group.com.example.shared")
        XCTAssertEqual(preferred(), "group.com.example.cache")
    }

    func testATypedIdentifierIsNeverReplaced() {
        // Still being typed.
        XCTAssertEqual(preferred(current: "group.com.ex", isTyping: true, app: "com.example.editor"), "group.com.ex")
        // Typed earlier, and not one the device lists.
        XCTAssertEqual(preferred(current: "group.com.example.private", app: "com.example.editor"), "group.com.example.private")
    }

    func testNothingListedLeavesTheIdentifierAlone() {
        XCTAssertEqual(preferred(groups: []), "")
        XCTAssertEqual(preferred(current: "group.com.example.shared", groups: []), "group.com.example.shared")
    }
}
