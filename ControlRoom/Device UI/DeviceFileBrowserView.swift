//
//  DeviceFileBrowserView.swift
//  ControlRoom
//
//  Created by Claude on 12/7/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A Finder-style browser for the files of one app on a physical device.
struct DeviceFileBrowserView: View {
    @ObservedObject var browser: DeviceFileBrowser

    @State private var isDropTargeted = false

    var body: some View {
        Group {
            switch browser.availability {
            case .noSelection:
                placeholder("Select an app to browse its files.")
            case .unsupported(let reason):
                Label(reason, systemImage: "questionmark.folder")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .checking:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking whether this app’s files are readable…")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .unreadable(let detail):
                unreadableView(detail: detail)
            case .available:
                explorer
            }
        }
        .alert("Replace existing items?", isPresented: isConfirmingUpload, presenting: browser.pendingUpload) { _ in
            Button("Replace", role: .destructive, action: browser.confirmPendingUpload)
            Button("Cancel", role: .cancel, action: browser.cancelPendingUpload)
        } message: { pending in
            Text("Already in this folder: \(pending.replacedNames.joined(separator: ", ")). Files are replaced and folders are merged.")
        }
        .alert(browser.pendingDelete?.title ?? "", isPresented: isConfirmingDelete, presenting: browser.pendingDelete) { _ in
            Button("Delete", role: .destructive, action: browser.confirmPendingDelete)
            Button("Cancel", role: .cancel, action: browser.cancelPendingDelete)
        } message: { pending in
            Text(pending.message)
        }
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(
            get: { browser.pendingDelete != nil },
            set: { isPresented in
                if isPresented == false {
                    browser.cancelPendingDelete()
                }
            }
        )
    }

    private var isConfirmingUpload: Binding<Bool> {
        Binding(
            get: { browser.pendingUpload != nil },
            set: { isPresented in
                if isPresented == false {
                    browser.cancelPendingUpload()
                }
            }
        )
    }

    private func placeholder(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func unreadableView(detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(browser.unreadableExplanation, systemImage: "questionmark.folder")
                .foregroundColor(.secondary)

            if detail.isNotEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }

            Button("Try Again", action: browser.retry)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Explorer

    private var explorer: some View {
        VStack(alignment: .leading, spacing: 8) {
            navigationBar
            table
            statusBar
        }
    }

    private var navigationBar: some View {
        HStack(spacing: 6) {
            ControlGroup {
                Button(action: browser.goBack) {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(browser.canGoBack == false)
                .keyboardShortcut("[", modifiers: .command)
                .help("Back")

                Button(action: browser.goForward) {
                    Label("Forward", systemImage: "chevron.right")
                }
                .disabled(browser.canGoForward == false)
                .keyboardShortcut("]", modifiers: .command)
                .help("Forward")

                Button(action: browser.goUp) {
                    Label("Enclosing Folder", systemImage: "chevron.up")
                }
                .disabled(browser.canGoUp == false)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Enclosing folder")
            }
            .labelStyle(.iconOnly)
            .fixedSize()

            DeviceFilePathBar(browser: browser)

            if browser.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button(action: browser.refresh) {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .keyboardShortcut("r", modifiers: .command)
            .help("Reload this folder")

            Button("Upload…", action: chooseFilesToUpload)
                .disabled(browser.canUpload == false)
                .help(browser.uploadBlockedReason ?? "Copy files or folders from this Mac into the current folder")

            Button("Download…") { chooseDownloadDestination(for: browser.selection) }
                .disabled(browser.canDownload(browser.selection) == false)
                .help("Save the selected items to this Mac")

            if browser.supportsDelete {
                Button(role: .destructive) {
                    browser.requestDelete(browser.selection)
                } label: {
                    Label("Delete…", systemImage: "trash")
                }
                .labelStyle(.iconOnly)
                .disabled(browser.canDelete(browser.selection) == false)
                .help(browser.canGoUp ? "Delete the selected items from the device" : "The top-level folders of an app’s container can’t be deleted")
            }
        }
    }
}

extension DeviceFileBrowserView {
    private var table: some View {
        Table(of: DeviceFileEntry.self, selection: $browser.selection, sortOrder: $browser.sortOrder) {
            TableColumn("Name", value: \.name) { entry in
                HStack(spacing: 6) {
                    Image(nsImage: FileIconCache.icon(for: entry))
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(entry.name)
                        .lineLimit(1)
                }
            }

            TableColumn("Size", value: \.sortSize) { entry in
                Text(entry.sizeText)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 90, max: 130)

            TableColumn("Modified", value: \.sortDate) { entry in
                Text(entry.modifiedText)
                    .foregroundColor(.secondary)
            }
            .width(min: 120, ideal: 170, max: 220)
        } rows: {
            ForEach(browser.entries) { entry in
                TableRow(entry)
                    .itemProvider { browser.itemProvider(for: entry) }
            }
        }
        .contextMenu(forSelectionType: DeviceFileEntry.ID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            browser.open(ids)
        }
        .onDeleteCommand { browser.requestDelete(browser.selection) }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: upload)
        .overlay {
            if browser.entries.isEmpty {
                Text(browser.isLoading ? "Loading…" : "This folder is empty.")
                    .foregroundColor(.secondary)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(browser.canUpload ? Color.accentColor : Color.secondary, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .frame(minHeight: 220, maxHeight: .infinity)
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<DeviceFileEntry.ID>) -> some View {
        if ids.isEmpty {
            Button("Upload…", action: chooseFilesToUpload)
                .disabled(browser.canUpload == false)
            Button("Refresh", action: browser.refresh)
        } else {
            if ids.count == 1, let entry = browser.entries.first(where: { ids.contains($0.id) }), entry.isDirectory {
                Button("Open") { browser.open(ids) }
            }

            Button("Download…") { chooseDownloadDestination(for: ids) }
                .disabled(browser.canDownload(ids) == false)

            Divider()

            Button(ids.count == 1 ? "Copy Path" : "Copy Paths") { copyPaths(of: ids) }

            if browser.supportsDelete {
                Divider()

                Button("Delete…", role: .destructive) { browser.requestDelete(ids) }
                    .disabled(browser.canDelete(ids) == false)
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if let operation = browser.operation {
                if operation.isIndeterminate {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    ProgressView(value: Double(operation.completedCount), total: Double(max(operation.totalCount, 1)))
                        .frame(width: 120)
                }

                Text(operation.title)
                Button(operation.stopTitle, action: browser.stopWaiting)
                    .controlSize(.small)
                    .help(operation.stopHelp)
            } else if let errorMessage = browser.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .lineLimit(2)
                    .textSelection(.enabled)
            } else if let statusMessage = browser.statusMessage {
                Text(statusMessage)
                    .lineLimit(2)

                if browser.lastDownloadedURLs.isNotEmpty {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(browser.lastDownloadedURLs)
                    }
                    .controlSize(.small)
                }
            }

            Spacer()

            Text(itemCountSummary)
        }
        .font(.caption)
        .foregroundColor(.secondary)
        .frame(minHeight: 18)
    }

    private var itemCountSummary: String {
        let count = browser.entries.count
        let items = "\(count) item\(count == 1 ? "" : "s")"

        return browser.selection.isEmpty ? items : "\(browser.selection.count) of \(items) selected"
    }
}

extension DeviceFileBrowserView {
    // MARK: - Actions

    private func chooseFilesToUpload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Upload"

        guard panel.runModal() == .OK else { return }
        browser.upload(panel.urls)
    }

    private func chooseDownloadDestination(for ids: Set<DeviceFileEntry.ID>) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Download Here"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first

        guard panel.runModal() == .OK, let destination = panel.url else { return }
        browser.download(ids, to: destination)
    }

    private func copyPaths(of ids: Set<DeviceFileEntry.ID>) {
        let paths = browser.entries.filter { ids.contains($0.id) }.map { "/" + $0.path }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    /// Uploads files dropped from Finder into the current folder.
    private func upload(_ providers: [NSItemProvider]) -> Bool {
        guard browser.canUpload else { return false }

        let group = DispatchGroup()
        let collector = DroppedURLCollector()

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    collector.append(url)
                } else if let url = item as? URL {
                    collector.append(url)
                }

                group.leave()
            }
        }

        group.notify(queue: .main) {
            browser.upload(collector.urls)
        }

        return true
    }
}

/// Collects the URLs of a drop, which arrive on arbitrary queues.
private final class DroppedURLCollector {
    private let lock = NSLock()
    private var collectedURLs: [URL] = []

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return collectedURLs
    }

    func append(_ url: URL) {
        lock.lock()
        collectedURLs.append(url)
        lock.unlock()
    }
}

#if DEBUG
struct DeviceFileBrowserView_Previews: PreviewProvider {
    static var previews: some View {
        DeviceFileBrowserView(browser: DeviceFileBrowser())
            .padding()
            .frame(width: 600, height: 360)
    }
}
#endif
