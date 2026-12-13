import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var mainController: MainWindowController!
    private var statusItem: NSStatusItem?
    /// Keeps macOS from napping/throttling the app (and the plugins' worker threads)
    /// while it sits in the menu bar — a live instrument must answer the first note instantly.
    private var audioActivity: NSObjectProtocol?
    private lazy var sessionMenuDelegate = SessionMenuDelegate { [weak self] m in self?.mainController?.fillSessionMenu(m) }
    private lazy var recentDelegate = RecentMenuDelegate { [weak self] url in self?.openRecent(url) }

    /// Opens a recent session from the Dock / menus: brings the rack forward, then loads it.
    private func openRecent(_ url: URL) {
        showRack(nil)
        mainController.loadSession(url)
    }


    func applicationDidFinishLaunching(_ notification: Notification) {
        audioActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Live audio host")
        buildMenu()
        mainController = MainWindowController()
        mainController.onClose = { [weak self] in self?.hideToMenuBar() }
        setupStatusItem()
        registerCaptureHotKey()
        // Launched by a session (Dock / Finder / recent): load it first, show the window once it is
        // ready — no empty default rack before it. Decided on the next run-loop turn, so a session
        // that arrives just after launch is caught too.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.launching = false
            if let url = self.pendingSession {
                self.pendingSession = nil
                self.mainController.loadSession(url) { [weak self] in
                    self?.mainController.showWindow(nil)
                    NSApp.activate(ignoringOtherApps: true)
                }
            } else {
                self.mainController.showWindow(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        // sessions already known to AU Rack also go to the system list shown by the Dock
        for url in RecentSessions.urls.reversed() { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
    }

    // MARK: - Global capture shortcut

    /// ⌃⌥⌘K captures from anywhere while AU Rack runs (another app in front, rack window closed).
    /// A Carbon hot key: no Accessibility permission. Gone when AU Rack quits. If another utility
    /// already holds it, the display says so (⌘K in AU Rack and the click still work).
    private var hotKeyRef: EventHotKeyRef?
    private func registerCaptureHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
            guard let user else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(user).takeUnretainedValue()
            DispatchQueue.main.async { me.mainController.captureNow(nil) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x4155_524B), id: 1)          // 'AURK'
        let st = RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(cmdKey | optionKey | controlKey), id,
                                     GetApplicationEventTarget(), 0, &hotKeyRef)
        if st != noErr {
            NSLog("AURack: ⌃⌥⌘K already taken (\(st))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.mainController.showStatus(L("⌃⌥⌘K is taken by another app: capture with ⌘K or a click here"))
            }
        }
    }

    // MARK: - Menu bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let img = NSImage(systemSymbolName: "pianokeys", accessibilityDescription: "AU Rack")
                ?? NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "AU Rack")
            img?.isTemplate = true
            button.image = img
            button.toolTip = "AU Rack"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        NotificationCenter.default.addObserver(forName: .auRackCaptured, object: nil, queue: .main) { [weak self] _ in
            self?.flashCaptured()
        }
    }

    /// CAPTURE done: the menu-bar icon becomes a check mark for 4 s — the only sign when the
    /// rack window is closed (no sound, nothing else).
    private var flashID = 0
    private var normalStatusImage: NSImage?
    private func flashCaptured() {
        guard let button = statusItem?.button else { return }
        if normalStatusImage == nil { normalStatusImage = button.image }
        flashID += 1
        let id = flashID
        if let check = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "AU Rack") {
            check.isTemplate = true
            button.image = check
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.flashID == id else { return }
            self.statusItem?.button?.image = self.normalStatusImage
        }
    }

    /// Rack window closed: no Dock icon, the app lives in the menu bar.
    private func hideToMenuBar() {
        NSApp.setActivationPolicy(.accessory)
    }

    @objc func showRack(_ sender: Any?) {
        NSApp.setActivationPolicy(.regular)
        mainController.showWindow(nil)
        mainController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func statusOpenInstrument(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        mainController.openInstrumentEditor()
    }

    @objc private func statusToggleMute(_ sender: Any?) { mainController.toggleMute() }
    @objc private func captureNow(_ sender: Any?) { mainController.captureNow(nil) }
    @objc private func showLastCapture(_ sender: Any?) { mainController.showCaptures(nil) }
    @objc private func panic(_ sender: Any?) { mainController.panic(nil) }
    /// File ▸ Capture submenu (filled when opened, like the menu-bar menu).
    private var captureOptionsMenu: NSMenu?

    /// About panel without the build number: "Version 1.2.0" instead of "Version 1.2.0 (15)".
    @objc private func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [.version: ""])
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func statusToggleGroove(_ sender: Any?) { mainController.toggleGroove() }

    @objc private func statusOpenEffect(_ sender: NSMenuItem) {
        NSApp.activate(ignoringOtherApps: true)
        mainController.openEffectEditor(at: sender.tag)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === captureOptionsMenu {
            menu.removeAllItems()
            for it in mainController.captureMenu(includeCapture: false).items { it.menu?.removeItem(it); menu.addItem(it) }
            return
        }
        menu.removeAllItems()
        let title = NSMenuItem(title: "AU Rack", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let inst = NSMenuItem(title: mainController.instrumentName.map { LF("Instrument: %@", $0) } ?? L("No instrument loaded"),
                              action: nil, keyEquivalent: "")
        inst.isEnabled = false
        menu.addItem(inst)
        let n = mainController.effectCount
        let fx = NSMenuItem(title: n == 0 ? L("No effects") : LF("Effects: %ld active of %ld", mainController.activeEffectCount, n),
                            action: nil, keyEquivalent: "")
        fx.isEnabled = false
        menu.addItem(fx)
        menu.addItem(.separator())
        let show = NSMenuItem(title: L("Show Rack"), action: #selector(showRack(_:)), keyEquivalent: "r")
        show.target = self
        menu.addItem(show)
        let open = NSMenuItem(title: L("Open Instrument"), action: #selector(statusOpenInstrument(_:)), keyEquivalent: "i")
        open.target = self
        open.isEnabled = mainController.instrumentName != nil
        menu.addItem(open)

        // Effects: direct items up to 2, submenu beyond
        let effects = mainController.effectList
        func effectItem(_ i: Int, _ e: (name: String, bypassed: Bool), prefix: String) -> NSMenuItem {
            let title = prefix + e.name + (e.bypassed ? "  (bypass)" : "")
            let it = NSMenuItem(title: title, action: #selector(statusOpenEffect(_:)), keyEquivalent: "")
            it.target = self
            it.tag = i
            return it
        }
        if effects.count > 2 {
            let sub = NSMenu()
            for (i, e) in effects.enumerated() {
                sub.addItem(effectItem(i, e, prefix: String(format: "%02d  ", i + 1)))
            }
            let parent = NSMenuItem(title: L("Open an Effect"), action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
        } else {
            for (i, e) in effects.enumerated() {
                menu.addItem(effectItem(i, e, prefix: L("Open ")))
            }
        }
        if mainController.instrumentName != nil {
            let arp = NSMenuItem(title: L("Arpeggiator"), action: nil, keyEquivalent: "")
            arp.state = mainController.arpEnabled ? .on : .off
            arp.submenu = mainController.arpMenu()
            menu.addItem(arp)
            let drums = NSMenuItem(title: L("Drums"), action: nil, keyEquivalent: "")
            drums.state = mainController.drumsEnabled ? .on : .off
            drums.submenu = mainController.drumsMenu()
            menu.addItem(drums)
            let groove = NSMenuItem(title: L("Mute / unmute groove"), action: #selector(statusToggleGroove(_:)), keyEquivalent: "")
            groove.target = self
            menu.addItem(groove)
        }
        let mute = NSMenuItem(title: L("Mute"), action: #selector(statusToggleMute(_:)), keyEquivalent: "m")
        mute.target = self
        mute.state = mainController.isMuted ? .on : .off
        menu.addItem(mute)
        let cap = NSMenuItem(title: L("Capture Now"), action: #selector(captureNow(_:)), keyEquivalent: "k")
        cap.target = self
        menu.addItem(cap)
        let showCap = NSMenuItem(title: L("Show Last Capture in Finder"), action: #selector(showLastCapture(_:)), keyEquivalent: "K")
        showCap.target = self
        menu.addItem(showCap)
        let panicItem = NSMenuItem(title: L("Panic — Stop Every Note (Esc)"), action: #selector(panic(_:)), keyEquivalent: "")
        panicItem.target = self
        menu.addItem(panicItem)
        menu.addItem(.separator())
        let recent = NSMenuItem(title: L("Open Recent"), action: nil, keyEquivalent: "")
        let rm = NSMenu()
        RecentSessions.fill(rm, open: { [weak self] url in self?.openRecent(url) }, withClear: false)
        recent.submenu = rm
        menu.addItem(recent)
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Quit AU Rack"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    /// Click on the Dock icon (if visible): shows the rack again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showRack(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A session opened from the Dock, the Finder or Open Recent. When it launches the app,
    /// it arrives before the rack exists: kept and loaded right after launch.
    private var pendingSession: URL?
    private var launching = true
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        if let mc = mainController, !launching { showRack(nil); mc.loadSession(url) } else { pendingSession = url }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioRack.shared.allNotesOff()
        AudioRack.shared.engine.stop()
    }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let about = NSMenuItem(title: L("About AU Rack"), action: #selector(showAbout(_:)), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Hide AU Rack"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: L("Quit AU Rack"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: L("File"))
        fileMenu.addItem(withTitle: L("New Session"), action: #selector(MainWindowController.newSession(_:)), keyEquivalent: "n")
        let sessionsItem = NSMenuItem(title: L("Sessions"), action: nil, keyEquivalent: "")
        let sessionsMenu = NSMenu(title: L("Sessions"))
        sessionsMenu.delegate = sessionMenuDelegate
        sessionsItem.submenu = sessionsMenu
        fileMenu.addItem(sessionsItem)
        fileMenu.addItem(withTitle: L("Open Session…"), action: #selector(MainWindowController.openSession(_:)), keyEquivalent: "o")
        let recentItem = NSMenuItem(title: L("Open Recent"), action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: L("Open Recent"))
        recentMenu.delegate = recentDelegate
        recentItem.submenu = recentMenu
        fileMenu.addItem(recentItem)
        fileMenu.addItem(withTitle: L("Save Session…"), action: #selector(MainWindowController.saveSession(_:)), keyEquivalent: "s")
        fileMenu.addItem(.separator())
        // CAPTURE: works with the rack window closed too (target = the app delegate)
        let capItem = NSMenuItem(title: L("Capture Now"), action: #selector(captureNow(_:)), keyEquivalent: "k")
        capItem.target = self
        fileMenu.addItem(capItem)
        let showItem = NSMenuItem(title: L("Show Last Capture in Finder"), action: #selector(showLastCapture(_:)), keyEquivalent: "K")
        showItem.target = self                                // ⇧⌘K
        fileMenu.addItem(showItem)
        let capOpts = NSMenuItem(title: L("Capture"), action: nil, keyEquivalent: "")
        let capMenu = NSMenu(title: L("Capture"))
        capMenu.delegate = self
        capOpts.submenu = capMenu
        captureOptionsMenu = capMenu
        fileMenu.addItem(capOpts)
        fileMenu.addItem(.separator())
        // (Esc itself is caught by the rack's key monitor: macOS ignores Esc alone as a menu key)
        let panicFile = NSMenuItem(title: L("Panic — Stop Every Note (Esc)"), action: #selector(panic(_:)), keyEquivalent: "")
        panicFile.target = self
        fileMenu.addItem(panicFile)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L("Edit"))
        editMenu.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let pluginItem = NSMenuItem()
        let pluginMenu = NSMenu(title: "Plugin")
        pluginMenu.addItem(withTitle: L("Load Instrument…"), action: #selector(MainWindowController.showInstrumentMenu(_:)), keyEquivalent: "i")
        pluginMenu.addItem(withTitle: L("Add Effect…"), action: #selector(MainWindowController.showEffectMenu(_:)), keyEquivalent: "e")
        pluginMenu.addItem(.separator())
        pluginMenu.addItem(withTitle: L("Export Plugin List…"), action: #selector(MainWindowController.exportPluginList(_:)), keyEquivalent: "")
        pluginMenu.addItem(withTitle: L("Import AI Categories…"), action: #selector(MainWindowController.importCategories(_:)), keyEquivalent: "")
        pluginMenu.addItem(withTitle: L("Reset AI Categories…"), action: #selector(MainWindowController.resetCategories(_:)), keyEquivalent: "")
        pluginItem.submenu = pluginMenu
        main.addItem(pluginItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L("View"))
        viewMenu.addItem(withTitle: L("Modern Theme"), action: #selector(MainWindowController.setThemeModern(_:)), keyEquivalent: "1")
        viewMenu.addItem(withTitle: L("Studio Theme"), action: #selector(MainWindowController.setThemeVintage(_:)), keyEquivalent: "2")
        viewMenu.addItem(withTitle: L("Retro Theme"), action: #selector(MainWindowController.setThemeLexicon(_:)), keyEquivalent: "3")
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L("Window"))
        windowMenu.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }
}

// No full-screen mode: hides the automatic "Enter Full Screen" menu item.
UserDefaults.standard.set(false, forKey: "NSFullScreenMenuItemEverywhere")
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
