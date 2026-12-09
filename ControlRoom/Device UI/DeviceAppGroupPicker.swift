//
//  DeviceAppGroupPicker.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import SwiftUI

/// Chooses the app group to browse: one of the groups the device reports, or one typed in by hand.
struct DeviceAppGroupPicker: View {
    /// The groups devicectl reported. Empty when the device has none, or when devicectl can't list them.
    let groups: [DeviceCtl.AppGroup]
    /// The identifier of the group being browsed.
    @Binding var groupID: String
    /// True while the identifier is being typed in rather than picked from the list.
    @Binding var isTyping: Bool
    /// Opens the typed identifier.
    let open: () -> Void

    private enum Choice: Hashable {
        case group(String)
        case other
    }

    private var choice: Binding<Choice> {
        Binding(
            get: {
                isTyping || groups.contains(where: { $0.identifier == groupID }) == false ? .other : .group(groupID)
            },
            set: { newValue in
                switch newValue {
                case .group(let identifier):
                    isTyping = false
                    groupID = identifier
                case .other:
                    isTyping = true
                }
            }
        )
    }

    var body: some View {
        if groups.isNotEmpty {
            Picker("App group:", selection: choice) {
                ForEach(groups) { group in
                    Text(Self.title(for: group)).tag(Choice.group(group.identifier))
                }

                Divider()
                Text("Other…").tag(Choice.other)
            }
            .labelsHidden()
            .fixedSize()
            .help("The app groups that apps on this device belong to")
        }

        if groups.isEmpty || choice.wrappedValue == .other {
            TextField("App group:", text: $groupID, prompt: Text("group.com.example.shared"))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
                .onSubmit(open)

            Button("Open", action: open)
                .disabled(groupID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// What a group is called in the list: its identifier, then the apps that share it.
    static func title(for group: DeviceCtl.AppGroup) -> String {
        group.appNames.isEmpty ? group.identifier : "\(group.identifier) – \(group.appNames.joined(separator: ", "))"
    }

    /// The group to browse when App Group is chosen, the list arrives, or a different app is selected.
    ///
    /// An identifier that is being typed, or was typed earlier and isn't in the list, is left alone.
    /// Otherwise the selected app's own group wins, then the group already chosen, then the first one listed.
    static func preferredGroupID(current: String, isTyping: Bool, selectedBundleID: String, groups: [DeviceCtl.AppGroup]) -> String {
        guard isTyping == false else { return current }

        let isListed = groups.contains { $0.identifier == current }
        if current.isNotEmpty, isListed == false { return current }

        let ownGroups = groups.filter { $0.bundleIdentifiers.contains(selectedBundleID) }.map(\.identifier)
        if let first = ownGroups.first { return ownGroups.contains(current) ? current : first }

        return current.isNotEmpty ? current : (groups.first?.identifier ?? "")
    }
}
