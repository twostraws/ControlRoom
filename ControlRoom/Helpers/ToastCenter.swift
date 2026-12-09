//
//  ToastCenter.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import AppKit
import SwiftUI

/// Shows short confirmations, such as "Copied UDID", over the main window.
final class ToastCenter: ObservableObject {
    /// The confirmation on screen now, if there is one.
    @Published private(set) var message: String?

    /// How long a confirmation stays up.
    static let duration: TimeInterval = 1.6

    private let pasteboard: NSPasteboard
    private let schedule: (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void
    /// Bumped with every toast, so an earlier toast's timer doesn't take down a later one.
    private var generation = 0

    /// Tests pass their own pasteboard, so the user's clipboard is left alone, and run timers by hand.
    init(
        pasteboard: NSPasteboard = .general,
        schedule: @escaping (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.pasteboard = pasteboard
        self.schedule = schedule
    }

    /// Shows `message` for a moment, replacing any confirmation already up.
    func show(_ message: String) {
        generation += 1
        let shown = generation
        self.message = message

        schedule(Self.duration) { [weak self] in
            guard let self, self.generation == shown else { return }
            self.message = nil
        }
    }

    /// Puts `value` on the clipboard and confirms it as "Copied <name>".
    func copy(_ value: String, named name: String) {
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        show("Copied \(name)")
    }
}

/// The confirmation itself: a small capsule near the bottom of the window that fades in and out.
struct ToastView: View {
    @ObservedObject var center: ToastCenter

    var body: some View {
        ZStack {
            if let message = center.message {
                Label(message, systemImage: "checkmark.circle.fill")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.25)))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.bottom, 24)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: center.message)
        .allowsHitTesting(false)
    }
}

/// Makes a piece of information easy to copy: double-click copies it and confirms with a toast, and
/// right-click offers "Copy <name>". A missing value can't be copied and gets neither.
private struct Copyable: ViewModifier {
    let value: String?
    let name: String

    @EnvironmentObject private var toasts: ToastCenter

    func body(content: Content) -> some View {
        if let value, value.isNotEmpty {
            content
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    toasts.copy(value, named: name)
                }
                .contextMenu {
                    Button("Copy \(name)") {
                        toasts.copy(value, named: name)
                    }
                }
                .help("Double-click to copy")
        } else {
            content
        }
    }
}

extension View {
    /// Lets the user copy `value` from this view by double-clicking it, or from its right-click menu as "Copy <name>".
    func copyable(_ value: String?, named name: String) -> some View {
        modifier(Copyable(value: value, name: name))
    }
}
