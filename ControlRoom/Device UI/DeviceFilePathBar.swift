//
//  DeviceFilePathBar.swift
//  ControlRoom
//
//  Created by Claude on 12/7/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import SwiftUI

/// The current location as clickable folders. When the whole path doesn't fit, the folders nearest
/// the top are folded into a "…" menu, so the current folder is always the part that stays in view.
struct DeviceFilePathBar: View {
    @ObservedObject var browser: DeviceFileBrowser

    var body: some View {
        let components = browser.pathComponents

        return ViewThatFits(in: .horizontal) {
            ForEach(0..<components.count, id: \.self) { hiddenCount in
                let isLastResort = hiddenCount == components.count - 1

                crumbs(Array(components.dropFirst(hiddenCount)), hidden: Array(components.prefix(hiddenCount)))
                    // Every layout but the last reports its full width, so the first one that truly fits wins.
                    .fixedSize(horizontal: isLastResort == false, vertical: false)
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func crumbs(_ visible: [DeviceFileBrowser.PathComponent], hidden: [DeviceFileBrowser.PathComponent]) -> some View {
        HStack(spacing: 2) {
            if hidden.isNotEmpty {
                Menu {
                    ForEach(hidden) { component in
                        Button(component.title) { browser.navigate(to: component.path) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Enclosing folders")

                crumbSeparator
            }

            ForEach(visible) { component in
                let isCurrent = component == visible.last

                Button {
                    browser.navigate(to: component.path)
                } label: {
                    Label(component.title, systemImage: component.path.isEmpty ? "internaldrive" : "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fontWeight(isCurrent ? .semibold : .regular)
                }
                .buttonStyle(.plain)
                .foregroundColor(isCurrent ? .primary : .secondary)

                if isCurrent == false {
                    crumbSeparator
                }
            }
        }
    }

    private var crumbSeparator: some View {
        Image(systemName: "chevron.compact.right")
            .foregroundColor(.secondary)
            .accessibilityHidden(true)
    }
}
