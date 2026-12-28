import AppKit
import SwiftUI

/// `PortBar --snapshot <dir> [--demo]` renders the panel to PNG files (light and dark) without showing a window.
/// Used for the website screenshots and to check layout changes. `--demo` uses sample data instead of a real scan.
@MainActor
enum Snapshot {
    /// Set while rendering: the live glass can't be drawn off screen, so the panel uses a plain frosted fill.
    static var isActive = false

    static func run(directory: String, demo: Bool) {
        isActive = true
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        if let icon = NSImage(contentsOfFile: "Resources/AppIcon.icns") { app.applicationIconImage = icon }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let processes = demo ? DemoData.processes : PortScanner.scan()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let store = PortStore()
            store.load(processes)
            if let first = processes.first(where: { $0.launcher.kind == .agent }) { store.expanded = [first.pid] }
            let settings = AppSettings(), updater = Updater()

            let panel = PanelView(store: store, settings: settings, updater: updater,
                                  close: {}, openSettings: {}, dismissFromOutside: {}, onHeightChange: { _ in })
            render(panel, size: AppDelegate.size, margin: 40, appearance: appearance, to: "\(directory)/panel-\(name).png")

            for tab in SettingsView.Tab.allCases {
                let view = SettingsView(store: store, settings: settings, updater: updater, tab: tab, close: {})
                    .background(Color(NSColor.windowBackgroundColor))
                let file = tab == .preferences ? "settings" : "settings-how-to-use"
                render(view, size: NSSize(width: SettingsView.width, height: 640), margin: 0, appearance: appearance,
                       to: "\(directory)/\(file)-\(name).png")
            }
        }
    }

    private static func render<V: View>(_ view: V, size: NSSize, margin: CGFloat, appearance: NSAppearance.Name, to path: String) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: size.width + margin * 2, height: size.height + margin * 2)),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let wallpaper = WallpaperView(frame: window.contentLayoutRect)
        wallpaper.dark = appearance == .darkAqua
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: margin, y: margin, width: size.width, height: size.height)
        hosting.sizingOptions = []
        wallpaper.addSubview(hosting)
        window.contentView = wallpaper

        // Let SwiftUI settle: the list height is measured over a few layout passes.
        for _ in 0..<12 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            wallpaper.layoutSubtreeIfNeeded()
        }
        guard let rep = wallpaper.bitmapImageRepForCachingDisplay(in: wallpaper.bounds) else { return }
        wallpaper.cacheDisplay(in: wallpaper.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("✓ \(path)")
    }

    private final class WallpaperView: NSView {
        var dark = false
        override func draw(_ dirtyRect: NSRect) {
            let colors = dark
                ? [NSColor(srgbRed: 0.10, green: 0.11, blue: 0.16, alpha: 1), NSColor(srgbRed: 0.17, green: 0.13, blue: 0.22, alpha: 1)]
                : [NSColor(srgbRed: 0.78, green: 0.85, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.93, green: 0.86, blue: 0.90, alpha: 1)]
            NSGradient(colors: colors)?.draw(in: bounds, angle: -50)
        }
    }
}

enum DemoData {
    static var processes: [PortProcess] {
        let home = NSHomeDirectory()
        func make(_ pid: Int32, _ ports: [Int], _ name: String, _ args: String, _ folder: String, _ kind: LauncherKind,
                  _ label: String, uptime: Int, mem: Int, address: String = "127.0.0.1", chain: [String] = []) -> PortProcess {
            PortProcess(pid: pid, ports: ports, addresses: [address], name: name, exe: "/usr/local/bin/\(name)", args: args,
                        user: NSUserName(), ppid: 1, uptime: uptime, memMB: mem, cwd: folder.isEmpty ? "/" : "\(home)/Code/\(folder)",
                        launcher: Launcher(kind: kind, label: label, source: chain.isEmpty ? "inherited environment" : "parent process", chain: chain))
        }
        return [
            make(48211, [3000], "node", "next dev --turbo", "storefront", .agent, "Claude Code", uptime: 221_760, mem: 412,
                 chain: ["zsh (48190)", "claude (47012)"]),
            make(51873, [5173, 24678], "node", "vite --host", "dashboard", .editor, "Cursor", uptime: 11_520, mem: 188, address: "*"),
            make(39022, [8000], "Python", "uvicorn app.main:app --reload", "billing-api", .terminal, "iTerm2", uptime: 2_460, mem: 96),
            make(40931, [8799], "Python", "python -m http.server 8799", "notes/export", .agent, "Claude Code", uptime: 1_987_200, mem: 21),
            make(2210, [5432], "postgres", "postgres -D /var/lib/postgresql/data", "", .container, "Docker", uptime: 518_400, mem: 64, address: "*"),
            make(61544, [4321], "bun", "bun run dev", "landing-page", .agent, "Codex", uptime: 5_400, mem: 143),
            make(911, [6379], "redis-server", "redis-server 127.0.0.1:6379", "", .service, "Background service", uptime: 1_036_800, mem: 12),
        ]
    }
}
