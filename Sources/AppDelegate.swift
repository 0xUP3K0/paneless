// Paneless – App lifecycle, main menu, menu bar icon and permission monitoring.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import Carbon

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var appMenu: NSMenu?
    private var loginMenuItem: NSMenuItem?
    private let settings = AppSettings.shared
    private let dragSnapper = DragSnapper()
    static weak var dragSnapperRef: DragSnapper?
    private var permissionTimer: Timer?
    private var lastTrusted = false
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Started at login (by "Launch at login", or reopened by macOS)? Then start quietly in the
        // background; the settings stay one click away in the menu bar or the Dock.
        // The login-item marker isn't always sent for apps registered with SMAppService, so a start
        // within the first 2 minutes of the login session counts as well.
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            launchedAtLogin = true
        } else if let age = AppDelegate.loginSessionAge(), age < 120 {
            launchedAtLogin = true
        }
    }

    /// Seconds since this user logged in at the Mac's screen (from the login records), nil if unknown.
    static func loginSessionAge() -> TimeInterval? {
        let me = NSUserName()
        var newest: Int = 0
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            var e = entry.pointee
            guard Int32(e.ut_type) == USER_PROCESS else { continue }
            let user = withUnsafeBytes(of: &e.ut_user) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let line = withUnsafeBytes(of: &e.ut_line) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard user == me, line == "console" else { continue }
            newest = max(newest, Int(e.ut_tv.tv_sec))
        }
        return newest > 0 ? Date().timeIntervalSince1970 - TimeInterval(newest) : nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.applyAppearance()
        buildMainMenu()
        // Started from the disk image / Downloads? Offer to move into Applications first.
        if AppMover.offerToMoveIfNeeded() { return }
        statusMenu.delegate = self

        HotKeyCenter.shared.installHandler()
        HotKeyCenter.shared.onAction = { action in WindowManager.shared.perform(action) }
        quitOnSIGTERM()
        settings.onChange = { [weak self] in self?.applyAll() }
        AppDelegate.dragSnapperRef = dragSnapper
        applyAll()
        Updates.shared.start()

        // macOS' own edge tiling fights with drag-to-snap – offer to turn it off (once).
        // macOS' green-button menu overlaps the Snap Layouts flyout – offer to hide it (once).
        // Both questions run one after the other.
        let askedKey = "askedToDisableMacTiling"
        let askedZoomKey = "askedToHideAppleZoomMenu"
        let askTiling = settings.dragToSnap && MacTiling.isActive && !UserDefaults.standard.bool(forKey: askedKey)
        let askZoom = settings.zoomButtonLayouts && AppleZoomMenu.isShown && !UserDefaults.standard.bool(forKey: askedZoomKey)
        if askTiling || askZoom {
            if askTiling { UserDefaults.standard.set(true, forKey: askedKey) }
            if askZoom { UserDefaults.standard.set(true, forKey: askedZoomKey) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                MainActor.assumeIsolated {
                    if askTiling { AppDelegate.askToDisableMacTiling() }
                    if askZoom { AppDelegate.askToHideAppleZoomMenu() }
                }
            }
        }

        lastTrusted = isTrusted(prompt: false)
        if !lastTrusted { _ = isTrusted(prompt: true) }
        // Keep watching the permissions for as long as the app runs.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.checkPermissions() }
        }

        if !launchedAtLogin {
            SettingsWindowController.shared.show()
        }
    }

    static func askToDisableMacTiling() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Turn off macOS' own window tiling?"
        alert.informativeText = "macOS also snaps windows dragged to the screen edges. It draws its own grey preview and adds margins, so windows end up smaller than intended and the blue preview gets covered.\n\nTurn it off so \(appDisplayName) handles snapping alone? (Same as System Settings → Desktop & Dock → \"Drag windows to screen edges to tile\" and \"Drag windows to menu bar to fill screen\".)"
        alert.addButton(withTitle: "Turn Off macOS Tiling")
        alert.addButton(withTitle: "Keep Both")
        if alert.runModal() == .alertFirstButtonReturn {
            MacTiling.disable()
        }
    }

    static func askToHideAppleZoomMenu() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Hide macOS' own green-button menu?"
        alert.informativeText = "When you hover a window's green button, macOS shows its own Move & Resize menu, which overlaps \(appDisplayName)'s Snap Layouts.\n\nHide it? Clicking the green button still works as before. Applies to apps opened from now on – log out and back in to apply it everywhere. You can bring it back in Settings → Snapping."
        alert.addButton(withTitle: "Hide macOS Menu")
        alert.addButton(withTitle: "Keep Both")
        if alert.runModal() == .alertFirstButtonReturn {
            AppleZoomMenu.setShown(false)
        }
    }

    /// Clicking the Dock icon (or opening the app again) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Dock icon clicked while Paneless is in use: minimize, like for every other app.
        if DockMinimizer.shared.consumeOwnDockClick(),
           let w = NSApp.windows.first(where: { $0.isVisible && !$0.isMiniaturized && $0.styleMask.contains(.titled) }) {
            w.miniaturize(nil)
            return false
        }
        SettingsWindowController.shared.show()
        return true
    }

    /// Closing the window keeps snapping & Alt-Tab running; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// `pkill` / `kill` (SIGTERM) quits normally too, so the macOS shortcuts are given back.
    private var termSource: DispatchSourceSignal?

    private func quitOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler {
            MainActor.assumeIsolated {
                SystemShortcutGuard.shared.restore()
                NSApp.terminate(nil)
            }
        }
        src.resume()
        termSource = src
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemShortcutGuard.shared.restore() // give macOS its shortcuts back
    }

    /// Reacts to permission changes without needing a restart.
    func checkPermissions() {
        let trusted = isTrusted(prompt: false)
        if trusted != lastTrusted {
            lastTrusted = trusted
            AltTabController.shared.restart()   // the keyboard hook only works when created with permission
            TitleBarDoubleClick.shared.restart()
            applyAll()
        }
        AltTabController.shared.healthCheck()
        TitleBarDoubleClick.shared.healthCheck()
    }

    func applyAll() {
        if settings.isRecordingShortcut {
            HotKeyCenter.shared.unregisterAll()
        } else {
            // The screenshot shortcut only exists while its toggle is on (frees its keys for other apps otherwise).
            let active = settings.shortcuts.filter { $0.key != .screenshot || settings.windowsScreenshot }
            let failed = HotKeyCenter.shared.register(active)
            if failed != settings.failedShortcuts { settings.failedShortcuts = failed }
            // macOS' own screenshot shortcuts would grab the same keys first (e.g. ⌘⇧S set in System Settings).
            SystemShortcutGuard.shared.reserve(settings.windowsScreenshot ? settings.shortcuts[.screenshot] : nil)
        }
        if settings.dragToSnap { dragSnapper.start() } else { dragSnapper.stop() }
        AltTabController.shared.setEnabled(settings.altTabEnabled)
        if settings.altTabEnabled { FocusHistory.shared.start() } else { FocusHistory.shared.stop() }
        TitleBarDoubleClick.shared.setEnabled(settings.doubleClickMaximize)
        ZoomButtonFlyout.shared.setEnabled(settings.zoomButtonLayouts)
        DockMinimizer.shared.setEnabled(settings.dockClickMinimizes)
        DockPreview.shared.setEnabled(settings.dockPreviews)
        AeroShake.shared.setEnabled(settings.aeroShake)
        updateStatusItem()
        DockIcon.update()
    }

    // MARK: Main menu (app menu, Edit, Window)

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu(title: appDisplayName)
        app.addItem(withTitle: "About \(appDisplayName)",
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let update = app.addItem(withTitle: "Check for Updates…",
                                 action: #selector(Updates.checkForUpdates(_:)), keyEquivalent: "")
        update.target = Updates.shared
        app.addItem(.separator())
        let prefs = app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        let login = app.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        loginMenuItem = login
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(appDisplayName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = app.addItem(withTitle: "Hide Others",
                                     action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit \(appDisplayName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.delegate = self
        appItem.submenu = app
        appMenu = app

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        // Fixed ⌘F (not recordable): search the settings.
        let find = edit.addItem(withTitle: "Find…", action: #selector(SettingsWindowController.showSearch(_:)), keyEquivalent: "f")
        find.target = SettingsWindowController.shared
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }

    // MARK: Menu bar icon

    private func updateStatusItem() {
        if settings.showMenuBarIcon {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                let img = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: appDisplayName)
                img?.isTemplate = true
                button.image = img
            }
            item.menu = statusMenu
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === appMenu {
            loginMenuItem?.state = LoginItem.isRegistered ? .on : .off
            return
        }
        guard menu === statusMenu else { return }
        menu.removeAllItems()

        let open = NSMenuItem(title: "Open \(appDisplayName)", action: #selector(openSettings), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())

        if !isTrusted(prompt: false) {
            let grant = NSMenuItem(title: "⚠️ Grant Accessibility Access…", action: #selector(grantAccess), keyEquivalent: "")
            grant.target = self
            menu.addItem(grant)
            menu.addItem(.separator())
        }

        for group in SnapAction.groups {
            for action in group.actions {
                let item = NSMenuItem(title: action.title, action: #selector(runAction(_:)), keyEquivalent: "")
                item.tag = action.rawValue
                item.target = self
                if let s = settings.shortcuts[action], let key = s.menuKeyEquivalent {
                    item.keyEquivalent = key
                    item.keyEquivalentModifierMask = s.cocoaModifiers
                }
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        let drag = NSMenuItem(title: "Drag to Snap", action: #selector(toggleDrag), keyEquivalent: "")
        drag.target = self
        drag.state = settings.dragToSnap ? .on : .off
        menu.addItem(drag)

        let altTab = NSMenuItem(title: "Alt-Tab Switcher", action: #selector(toggleAltTab), keyEquivalent: "")
        altTab.target = self
        altTab.state = settings.altTabEnabled ? .on : .off
        menu.addItem(altTab)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isRegistered ? .on : .off
        menu.addItem(login)

        if Updates.shared.isAvailable {
            let update = NSMenuItem(title: "Check for Updates…", action: #selector(Updates.checkForUpdates(_:)), keyEquivalent: "")
            update.target = Updates.shared
            menu.addItem(update)
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit \(appDisplayName)", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: Actions

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let action = SnapAction(rawValue: sender.tag) else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { WindowManager.shared.perform(action) }
        }
    }

    @objc private func grantAccess() {
        _ = isTrusted(prompt: true)
        openAccessibilitySettings()
    }

    @objc private func toggleLogin() {
        if let error = LoginItem.set(!LoginItem.isRegistered) {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error
            alert.runModal()
        }
        NotificationCenter.default.post(name: .loginItemChanged, object: nil)
    }

    @objc private func toggleDrag() { settings.dragToSnap.toggle() }
    @objc private func toggleAltTab() { settings.altTabEnabled.toggle() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}

extension Notification.Name {
    static let loginItemChanged = Notification.Name("Paneless.loginItemChanged")
}

/// The Dock icon is shown while the window is open; with the window closed Paneless runs in the
/// background (menu bar icon only), unless the user turned that off.
@MainActor
enum DockIcon {
    static func update() {
        let wantsDock = !AppSettings.shared.hideDockIconWhenClosed || SettingsWindowController.shared.isOpen
        let policy: NSApplication.ActivationPolicy = wantsDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }
}
