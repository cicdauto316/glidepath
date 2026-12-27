import AppKit
import SwiftUI

/// Hosts `SettingsView` in a standard resizable window. Opening Settings temporarily promotes Glidepath to a
/// regular app (Dock icon + menu bar) so keyboard shortcuts and clipboard editing behave normally; closing it
/// returns Glidepath to a quiet menu-bar accessory and hands focus back to the previous app.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        if let frontmost, frontmost.processIdentifier != getpid() {
            previousApp = frontmost
        }
        if window == nil {
            buildWindow()
        }
        guard let window else { return }
        _ = NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func buildWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Glidepath Settings"
        window.minSize = NSSize(width: 920, height: 600)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        let host = NSHostingView(rootView: SettingsView(model: model))
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("GlidepathSettingsWindow")
        self.window = window
    }

    func windowWillClose(_ notification: Notification) {
        _ = NSApp.setActivationPolicy(.accessory)
        if let previousApp, !previousApp.isTerminated, previousApp.processIdentifier != getpid() {
            previousApp.activate(options: [])
        } else if NSApp.isActive {
            NSApp.deactivate()
        }
        previousApp = nil
    }
}
