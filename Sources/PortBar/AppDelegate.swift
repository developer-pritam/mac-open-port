import AppKit
import Combine
import SwiftUI

/// Borderless panel that can take keyboard focus (for the search field) without activating the app.
final class GlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    /// The window never resizes: it's always this size, and the glass panel inside is only as tall as its content.
    /// The rest of the window is fully transparent, so clicks there fall through to whatever is underneath.
    static let size = NSSize(width: 400, height: 620)
    static let cornerRadius: CGFloat = 16

    private let store = PortStore()
    private let settings = AppSettings()
    private let updater = Updater()
    private let hotKey = HotKey()
    private var cancellables: Set<AnyCancellable> = []

    private var statusItem: NSStatusItem!
    private var panel: GlassPanel!
    private var settingsWindow: SettingsWindowController?
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var timer: Timer?
    private var ticks = 0
    /// Screen y of the panel's top edge.
    private var panelTop: CGFloat = 0
    /// Where showPanel last put the window, to tell our own moves apart from user drags.
    private var placedOrigin: NSPoint = .zero
    /// Set once the user drags the panel: it then stays open on outside clicks and keeps its position.
    private var detached = false
    /// Where the user last dragged the panel (top-left), used when there's no menu bar icon to hang from.
    private var draggedTopLeft: NSPoint?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The bundle is a menu bar app (LSUIElement); the Dock icon is added at run time so it can be switched off.
        NSApp.setActivationPolicy(settings.showDockIcon ? .regular : .accessory)
        buildMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = Self.terminalGlyph()
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        panel = makePanel()
        store.onUpdate = { [weak self] in self?.updateStatusTitle() }
        store.refresh()
        updater.notify = { [weak self] text, isError in self?.store.show(text, error: isError) }

        settings.$showStatusBarIcon
            .sink { [weak self] visible in self?.statusItem.isVisible = visible }
            .store(in: &cancellables)
        settings.$showDockIcon
            .dropFirst()
            .sink { [weak self] visible in
                guard let self else { return }
                let wasVisible = self.panel.isVisible
                // The settings window needs the app to stay a regular one until it closes.
                NSApp.setActivationPolicy(visible || self.settingsIsOpen ? .regular : .accessory)
                // Changing the policy can take focus away, which closes the panel: bring it back.
                if wasVisible { DispatchQueue.main.async { self.showPanel() } }
            }
            .store(in: &cancellables)
        HotKey.onPress = { [weak self] in self?.togglePanel() }
        settings.$shortcut
            .sink { [weak self] shortcut in
                guard let self, !self.hotKey.register(shortcut) else { return }
                self.store.show("\(shortcut.title) is already used by another app — pick a different shortcut in ⋯", error: true)
            }
            .store(in: &cancellables)

        // Fast refresh while the panel is open; a slow background refresh keeps the menu bar count current.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.ticks += 1
                if self.panel.isVisible || self.ticks % 5 == 0 { self.store.refresh() }
                if self.ticks % 1200 == 0, self.settings.autoCheckUpdates { self.updater.checkIfDue() } // hourly look, daily check
            }
        }
        if settings.autoCheckUpdates {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.updater.checkIfDue() }
        }

        // Opening the app shows the panel, except when macOS starts it at login.
        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showSettings() }
        } else if !Self.launchedAtLogin || CommandLine.arguments.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showPanel() }
        }
    }

    private static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Switching to PortBar with ⌘Tab shows the panel too (a Dock click arrives as a reopen instead).
    func applicationDidBecomeActive(_ notification: Notification) {
        guard settings.showDockIcon, panel != nil, !panel.isVisible, !settingsIsOpen,
              NSApp.currentEvent?.type != .leftMouseUp else { return }
        showPanel()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let n = store.relevantPortCount
        menu.addItem(withTitle: "\(n) Open Port\(n == 1 ? "" : "s")", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Show Open Ports", action: #selector(showPanelFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        return menu
    }

    /// The menus only appear with the Dock icon on, but ⌘C / ⌘V / ⌘A in the search field need them either way.
    private func buildMainMenu() {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: "About PortBar", action: #selector(showAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide PortBar", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit PortBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Show Open Ports", action: #selector(showPanelFromMenu), keyEquivalent: "0").target = self
        view.addItem(withTitle: "Refresh", action: #selector(refreshFromMenu), keyEquivalent: "r").target = self

        for menu in [app, edit, view] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    @objc private func showPanelFromMenu() { showPanel() }
    @objc private func refreshFromMenu() { store.refresh() }

    private var settingsIsOpen: Bool { settingsWindow?.window?.isVisible == true }

    /// The settings live in their own window. A menu-bar-only app has to become a regular app while it is open,
    /// or the window can't come to the front.
    @objc private func showSettings() {
        hidePanel()
        if settingsWindow == nil {
            let controller = SettingsWindowController(store: store, settings: settings, updater: updater)
            controller.onClose = { [weak self] in
                guard let self else { return }
                DispatchQueue.main.async { NSApp.setActivationPolicy(self.settings.showDockIcon ? .regular : .accessory) }
            }
            settingsWindow = controller
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.show()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: "Every open port on your Mac, and who started it.\nportbar.developerpritam.in",
                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
            ),
        ])
    }

    /// Launching the app again (Spotlight, Finder, `open -a PortBar`) shows the panel — the way back when the icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    private func makePanel() -> GlassPanel {
        let panel = GlassPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let hosting = NSHostingView(rootView: PanelView(
            store: store,
            settings: settings,
            updater: updater,
            close: { [weak self] in self?.hidePanel() },
            openSettings: { [weak self] in self?.showSettings() },
            dismissFromOutside: { [weak self] in
                guard let self, !self.detached else { return }
                self.hidePanel()
            },
            onHeightChange: { [weak self] _ in
                // The visible shape changed; the window server caches the shadow outline.
                DispatchQueue.main.async { self?.panel.invalidateShadow() }
            }
        ))
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    private func updateStatusTitle() {
        let count = store.relevantPortCount
        statusItem.button?.title = count > 0 ? " \(count)" : ""
        statusItem.button?.toolTip = "\(count) open port\(count == 1 ? "" : "s")"
    }

    /// Left click opens the panel; right click gives the short menu every menu bar app has.
    @objc private func statusItemClicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return togglePanel() }
        hidePanel()
        let menu = NSMenu()
        menu.addItem(withTitle: "Show Open Ports", action: #selector(showPanelFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit PortBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func togglePanel() {
        panel.isVisible ? hidePanel() : showPanel()
    }

    private func showPanel() {
        store.refresh()
        store.focusSearch()
        guard !panel.isVisible else {
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let width = Self.size.width
        var origin: NSPoint
        if settings.showStatusBarIcon, let button = statusItem.button, let buttonWindow = button.window {
            // Hang from the menu bar icon.
            let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            origin = NSPoint(x: min(max(anchor.midX - width / 2, screen.minX + 8), screen.maxX - width - 8), y: anchor.minY - 6)
            button.highlight(true)
        } else if let dragged = draggedTopLeft {
            origin = dragged
        } else {
            // No icon: drop in from the top centre of the screen under the mouse, Spotlight-style.
            let mouse = NSEvent.mouseLocation
            let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
            origin = NSPoint(x: screen.midX - width / 2, y: screen.maxY - screen.height * 0.12)
        }
        panelTop = origin.y
        detached = false
        placedOrigin = NSPoint(x: origin.x, y: panelTop - Self.size.height)
        panel.setFrame(NSRect(origin: placedOrigin, size: Self.size), display: true)
        DispatchQueue.main.async { self.panel.invalidateShadow() }

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 1
        }

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.detached else { return }
                self.hidePanel()
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                MainActor.assumeIsolated { self?.hidePanel() }
                return nil
            }
            return event
        }
    }

    func windowDidMove(_ notification: Notification) {
        // Only showPanel places the window programmatically; any other position means the user dragged it.
        guard panel.isVisible, panel.frame.origin != placedOrigin else { return }
        placedOrigin = panel.frame.origin
        detached = true
        panelTop = panel.frame.maxY
        draggedTopLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        statusItem.button?.highlight(false)
    }

    /// Menu bar glyph: the port colon and a cursor block (matches the app icon). Template, so macOS tints it.
    private static func terminalGlyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 14, height: 18), flipped: false) { r in
            NSColor.black.set()
            let h = r.height * 0.66, y0 = r.midY - h / 2
            let d = h * 0.34, gap = h * 0.24, cursorW = h * 0.36
            let x0 = r.midX - (d + gap + cursorW) / 2
            for y in [y0 + h - d, y0] {
                NSBezierPath(ovalIn: NSRect(x: x0, y: y, width: d, height: d)).fill()
            }
            NSBezierPath(roundedRect: NSRect(x: x0 + d + gap, y: y0, width: cursorW, height: h),
                         xRadius: cursorW * 0.2, yRadius: cursorW * 0.2).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Open ports"
        return image
    }

    private func hidePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        detached = false
        statusItem.button?.highlight(false)
        [clickMonitor, keyMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        clickMonitor = nil
        keyMonitor = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking the status item itself also resigns key; let togglePanel handle that case.
        DispatchQueue.main.async {
            guard !self.detached else { return }
            if let event = NSApp.currentEvent, event.window == self.statusItem.button?.window { return }
            self.hidePanel()
        }
    }
}
