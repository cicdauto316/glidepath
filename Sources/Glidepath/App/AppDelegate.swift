import AppKit
import GlidepathCore

/// Owns the long-lived objects of the menu-bar accessory app: the model, the floating bar, the status item,
/// and the main menu. There is no storyboard or SwiftUI `App` lifecycle; everything is AppKit so the
/// nonactivating floating panel behaves predictably next to other apps.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var barController: FloatingBarController!
    private var statusItem: NSStatusItem?
    private var settingsMenu: NSMenu?
    private var showBarObserver: NSObjectProtocol?
    private var toggleBarObserver: NSObjectProtocol?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        self.model = model
        self.barController = FloatingBarController(model: model)
        buildMainMenu()
        installStatusItem()
        // A second launch attempt posts this notification and exits; surface the existing bar instead.
        showBarObserver = DistributedNotificationCenter.default().addObserver(
            forName: GlidepathMain.activeShowBarNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.model?.showBar()
            }
        }
        toggleBarObserver = DistributedNotificationCenter.default().addObserver(
            forName: GlidepathMain.activeToggleBarNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.model?.toggleBar()
            }
        }
        // Set the launch mode before start() so continuous voice does not begin listening in typing mode.
        if ProcessInfo.processInfo.arguments.contains("--typing") {
            model.inputMode = .typing
        }
        model.start()
        if ProcessInfo.processInfo.arguments.contains("--settings") {
            model.openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let showBarObserver {
            DistributedNotificationCenter.default().removeObserver(showBarObserver)
            self.showBarObserver = nil
        }
        if let toggleBarObserver {
            DistributedNotificationCenter.default().removeObserver(toggleBarObserver)
            self.toggleBarObserver = nil
        }
        model?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            model?.showBar()
        }
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Status item

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "Glidepath")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Glidepath — \(model.settings.hotkey.displayString) to show or hide"
        }

        let menu = NSMenu()
        menu.delegate = self

        let showItem = NSMenuItem(title: "Show Glidepath", action: #selector(showGlidepath(_:)), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        let hideItem = NSMenuItem(title: "Hide Glidepath", action: #selector(hideGlidepath(_:)), keyEquivalent: "")
        hideItem.target = self
        menu.addItem(hideItem)

        menu.addItem(.separator())

        let modelItem = NSMenuItem(title: "Provider & Model…", action: #selector(openProviderSettings(_:)), keyEquivalent: "")
        modelItem.target = self
        menu.addItem(modelItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = self
        menu.addItem(updatesItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Glidepath", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
        settingsMenu = menu
    }

    @objc private func showGlidepath(_ sender: Any?) {
        guard let model else { return }
        model.expandBar()
        model.showBar()
    }

    @objc private func hideGlidepath(_ sender: Any?) {
        model?.hideBar()
    }

    @objc private func openSettings(_ sender: Any?) {
        model?.openSettings()
    }

    @objc private func openProviderSettings(_ sender: Any?) {
        model?.openSettings(tab: .providers)
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        guard let model, !model.updateCheckState.isChecking else { return }
        Task { @MainActor [weak self] in
            let state = await model.checkForUpdates()
            self?.presentUpdateCheckOutcome(state)
        }
    }

    private func presentUpdateCheckOutcome(_ state: UpdateCheckState) {
        switch state {
        case .idle, .checking:
            return
        case .upToDate(let current, let latest):
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Glidepath is up to date"
            alert.informativeText = "You're running version \(current). The latest GitHub release is v\(latest)."
            alert.addButton(withTitle: "OK")
            NSApp.activate()
            alert.runModal()
        case .updateAvailable(let current, let latest, let releaseURL, _):
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Update available: v\(latest)"
            alert.informativeText = "You're running v\(current). Download the latest Glidepath from the GitHub release page."
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Later")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn {
                model?.openURL(releaseURL)
            }
        case .failed(let message):
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            NSApp.activate()
            alert.runModal()
        }
    }

    @objc private func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: "A native macOS computer-use agent.\nVoice in, screen out — no spoken replies, ever.",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Glidepath",
            .applicationVersion: model?.appVersion ?? "0.1.0",
            .credits: credits,
        ])
        NSApp.activate()
    }

    // MARK: - Main menu

    /// Built in code so standard text editing shortcuts (⌘C, ⌘V, ⌘A, ⌘Z…) work in every Glidepath text field
    /// once Settings is open and the app switches to the regular activation policy.
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "Glidepath")
        let aboutItem = NSMenuItem(title: "About Glidepath", action: #selector(showAbout(_:)), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = self
        appMenu.addItem(updatesItem)
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        appMenu.addItem(servicesItem)
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(title: "Hide Glidepath", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hideItem.target = NSApp
        appMenu.addItem(hideItem)
        let hideOthersItem = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        hideOthersItem.target = NSApp
        appMenu.addItem(hideOthersItem)
        let showAllItem = NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        showAllItem.target = NSApp
        appMenu.addItem(showAllItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Glidepath", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        // File menu (kept minimal)
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        let clearItem = NSMenuItem(title: "Clear Conversation", action: #selector(clearConversation(_:)), keyEquivalent: "k")
        clearItem.target = self
        fileMenu.addItem(clearItem)
        fileMenu.addItem(.separator())
        let closeItem = NSMenuItem(title: "Close Settings", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu

        // Edit menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: ""))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        // Window menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        windowMenu.addItem(.separator())
        windowMenu.addItem(NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""))
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func clearConversation(_ sender: Any?) {
        model?.clearConversation()
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        guard menu === settingsMenu, let model else { return }
        if let button = statusItem?.button {
            button.toolTip = "Glidepath — \(model.settings.hotkey.displayString) to show or hide"
        }
        if let hideItem = menu.items.first(where: { $0.action == #selector(hideGlidepath(_:)) }) {
            hideItem.isEnabled = model.isBarVisible && !model.isRunning
        }
    }
}
