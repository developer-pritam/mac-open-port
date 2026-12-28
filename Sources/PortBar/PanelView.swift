import AppKit
import SwiftUI

// MARK: - Launcher icons

/// The real icon of whatever started a port, when that app is installed on this Mac.
@MainActor
enum LauncherIcon {
    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    /// Launchers that are command-line tools: the icon comes from their desktop app, if there is one.
    private static let bundleIDs: [String: [String]] = [
        "Claude Code": ["com.anthropic.claudefordesktop"],
        "Codex": ["com.openai.codex", "com.openai.chat"],
        "Cursor Agent": ["com.todesktop.230313mzl4w4u92"],
        "Cursor": ["com.todesktop.230313mzl4w4u92"],
        "Windsurf": ["com.exafunction.windsurf"],
        "VS Code": ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
        "Zed": ["dev.zed.Zed"],
        "Terminal": ["com.apple.Terminal"],
        "iTerm2": ["com.googlecode.iterm2"],
        "Warp": ["dev.warp.Warp-Stable"],
        "Ghostty": ["com.mitchellh.ghostty"],
        "kitty": ["net.kovidgoyal.kitty"],
        "WezTerm": ["com.github.wez.wezterm"],
        "Docker": ["com.docker.docker"],
        "OrbStack": ["dev.kdrag0n.MacVirt"],
    ]

    static func image(for launcher: Launcher) -> NSImage? {
        let key = launcher.appPath ?? launcher.label
        if let hit = cache[key] { return hit }
        if missing.contains(key) { return nil }
        let path = launcher.appPath ?? (bundleIDs[launcher.label] ?? []).lazy
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }.first
        guard let path, FileManager.default.fileExists(atPath: path) else {
            missing.insert(key)
            return nil
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[key] = image
        return image
    }
}

struct LauncherBadge: View {
    let launcher: Launcher
    var size: CGFloat = 16

    var body: some View {
        if let image = LauncherIcon.image(for: launcher) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: launcher.kind.symbol)
                .font(.system(size: size * 0.62, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

// MARK: - Controls

/// Toolbar-style icon button: no chrome until the pointer is over it.
struct IconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 12
    var hoverTint: Color = .primary
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hover ? AnyShapeStyle(hoverTint) : AnyShapeStyle(.secondary))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// Text button that asks once more before doing something destructive.
struct ConfirmButton: View {
    let title: String
    let confirmTitle: String
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Button {
            if confirming {
                confirming = false
                action()
            } else {
                confirming = true
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    confirming = false
                }
            }
        } label: {
            Text(confirming ? confirmTitle : title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(confirming ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Panel

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ListHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Height of everything that isn't the list (header, update notice, search, footer).
private struct ChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private extension View {
    func reportChromeHeight() -> some View {
        background(GeometryReader { g in Color.clear.preference(key: ChromeHeightKey.self, value: g.size.height) })
    }
}

struct PanelView: View {
    @ObservedObject var store: PortStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updater: Updater
    let close: () -> Void
    let openSettings: () -> Void
    /// A click in the transparent area below the panel (if the system delivers it to us rather than the app beneath).
    let dismissFromOutside: () -> Void
    /// Reports the panel's natural height (the visible glass shape changed).
    let onHeightChange: (CGFloat) -> Void
    @State private var listHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 110
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                    .padding(.leading, 16)
                    .padding(.trailing, 10)
                    .padding(.top, 11)
                    .padding(.bottom, 8)
                    .background(WindowDragArea())
                if let release = updater.availableRelease {
                    updateNotice(release)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 9)
                }
                searchField
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
            }
            .reportChromeHeight()
            list
            footer
                .reportChromeHeight()
        }
        .onPreferenceChange(ChromeHeightKey.self) { chromeHeight = $0 }
        .frame(width: AppDelegate.size.width)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .bottom) { bannerView }
        .animation(.snappy(duration: 0.25), value: store.banner)
        // The backdrop is sized by SwiftUI layout, so it always matches the content exactly.
        .background(PanelBackground(cornerRadius: AppDelegate.cornerRadius))
        .clipShape(RoundedRectangle(cornerRadius: AppDelegate.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppDelegate.cornerRadius, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        .onPreferenceChange(HeightKey.self) { onHeightChange($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            // Fully transparent remainder of the window.
            Color.clear.contentShape(Rectangle()).onTapGesture { dismissFromOutside() }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Open Ports")
                .font(.system(size: 13, weight: .semibold))
            Text("\(store.relevantPortCount)")
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            Spacer()
            IconButton(symbol: "arrow.clockwise", help: "Refresh") { store.refresh() }
                .rotationEffect(.degrees(store.isScanning ? 360 : 0))
                .animation(store.isScanning ? .linear(duration: 0.6) : .default, value: store.isScanning)
            IconButton(symbol: "gearshape", help: "Settings") { openSettings() }
        }
    }

    private func updateNotice(_ release: Updater.Release) -> some View {
        HStack(spacing: 8) {
            Text("PortBar \(release.version) is available")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            if updater.state == .installing {
                ProgressView().controlSize(.small)
            } else {
                Button("Release Notes") { NSWorkspace.shared.open(release.pageURL) }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                Button("Install") { Task { await updater.install(release) } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("Search port, project or app", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                // Return opens the top match in the browser.
                .onSubmit {
                    if let port = store.visible.first?.ports.first, let url = URL(string: "http://localhost:\(port)") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .onChange(of: store.focusToken) { searchFocused = true }
            if !store.query.isEmpty {
                Button { store.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    @ViewBuilder private var list: some View {
        let groups = store.groups
        if groups.isEmpty {
            Text(store.lastUpdated == nil ? "Scanning…" : store.query.isEmpty ? "No Open Ports" : "No Results for “\(store.query)”")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.vertical, 26)
                .frame(maxWidth: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        GroupHeader(group: group, store: store)
                        ForEach(group.processes) { p in
                            ProcessRow(process: p, store: store)
                                .transition(.opacity)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
                .animation(.snappy(duration: 0.25), value: store.visible.map(\.pid))
                .background(GeometryReader { g in Color.clear.preference(key: ListHeightKey.self, value: g.size.height) })
            }
            .scrollIndicators(.never)
            // The list gets whatever the header and footer leave of the panel's maximum height, then scrolls.
            .frame(height: min(listHeight, max(120, AppDelegate.size.height - chromeHeight)))
            .onPreferenceChange(ListHeightKey.self) { listHeight = $0 }
        }
    }

    private var footer: some View {
        let shown = store.visible
        let stoppable = shown.filter { !$0.isSelf && !$0.isNoise }
        let ports = shown.reduce(0) { $0 + $1.ports.count }
        return HStack {
            Text("\(ports) port\(ports == 1 ? "" : "s") · \(shown.count) process\(shown.count == 1 ? "" : "es")")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            if stoppable.count > 1 {
                ConfirmButton(title: "Stop All…", confirmTitle: "Stop \(stoppable.count) Processes?") {
                    store.stop(stoppable, force: false)
                }
                .help("Stops every process in the list (never macOS or app ports)")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(alignment: .top) { Divider() }
    }

    @ViewBuilder private var bannerView: some View {
        if let banner = store.banner {
            HStack(spacing: 7) {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(banner.isError ? .orange : .green)
                Text(banner.text)
                    .font(.system(size: 12))
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .padding(.horizontal, 14)
            .padding(.bottom, 38)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Group

/// "Claude Code  3" — who started the ports below, with a way to stop them all at once.
struct GroupHeader: View {
    let group: PortGroup
    @ObservedObject var store: PortStore
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            LauncherBadge(launcher: group.launcher)
            Text(group.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(group.portCount)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary)
            Spacer()
            if group.stoppable.count > 1 {
                ConfirmButton(title: "Stop All", confirmTitle: "Stop \(group.stoppable.count)?") {
                    store.stop(group.stoppable, force: false)
                }
                .opacity(hover ? 1 : 0)
                .help("Stops everything \(group.title) started")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 3)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

// MARK: - Row

struct ProcessRow: View {
    let process: PortProcess
    @ObservedObject var store: PortStore
    @State private var hover = false
    @State private var confirming = false

    private var p: PortProcess { process }
    private var expanded: Bool { store.expanded.contains(p.pid) }

    /// Started in a coding session a day or more ago: most likely forgotten.
    private var stale: Bool {
        guard let up = p.uptime, up >= 86_400 else { return false }
        return [.agent, .terminal, .editor].contains(p.launcher.kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                Button { open(p.ports[0]) } label: {
                    Text(verbatim: "\(p.ports[0])")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .frame(width: 52, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: "Open http://localhost:\(p.ports[0])"))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(p.title)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if p.ports.count > 1 {
                            Text("+\(p.ports.count - 1)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .help(Text(verbatim: "Also on " + p.ports.dropFirst().map { ":\($0)" }.joined(separator: " ")))
                        }
                        if p.exposed {
                            Image(systemName: "wifi")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.orange)
                                .help("Reachable from other devices on your network")
                        }
                    }
                    Text(p.shortCommand)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 10)
            .frame(height: 42)

            if expanded { details }
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hover || expanded ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture {
            withAnimation(.snappy(duration: 0.2)) {
                if expanded { store.expanded.remove(p.pid) } else { store.expanded.insert(p.pid) }
            }
        }
        .contextMenu { contextMenu }
    }

    private var displayPath: String {
        guard p.cwd.count > 1 else { return "" }
        return p.cwd.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    @ViewBuilder private var trailing: some View {
        let isStopping = store.stopping.contains(p.pid)
        let isStubborn = store.stubborn.contains(p.pid)
        HStack(spacing: 2) {
            if isStopping {
                ProgressView().controlSize(.small).frame(width: 24, height: 24)
            } else if p.isSelf {
                EmptyView()
            } else if confirming || isStubborn {
                Button(isStubborn ? "Force Kill" : "Stop") {
                    confirming = false
                    // Holding ⌥ (or a process that ignored SIGTERM) escalates to SIGKILL.
                    store.stop([p], force: isStubborn || NSEvent.modifierFlags.contains(.option))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.red)
            } else {
                if hover {
                    IconButton(symbol: "safari", help: "Open in browser") { open(p.ports[0]) }
                    if !displayPath.isEmpty {
                        IconButton(symbol: "folder", help: "Show folder in Finder") { showFolder() }
                    }
                } else if let up = p.uptime {
                    Text(Self.duration(up))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(stale ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                        .padding(.trailing, 5)
                        .help(stale ? "Running for over a day" : "Running time")
                }
                IconButton(symbol: "stop.fill", help: "Stop process \(p.pid). Click again to confirm, hold ⌥ to force kill.",
                           size: 9, hoverTint: .red) {
                    confirming = true
                    Task {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        confirming = false
                    }
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            detail("Command", p.args)
            if !displayPath.isEmpty { detail("Folder", displayPath) }
            detail("Process", "\(p.name) · PID \(p.pid)" + (p.memMB.map { $0 > 0 ? " · \($0) MB" : "" } ?? ""))
            detail("Listening", p.addresses.joined(separator: ", ") + " on " + p.ports.map(String.init).joined(separator: ", "))
            detail("Started by", ([p.launcher.label] + p.launcher.chain.dropLast()).reversed().joined(separator: " → ")
                + (p.launcher.chain.isEmpty ? "  (\(p.launcher.source))" : ""))
            HStack(spacing: 6) {
                Button("Copy Command") { copy(p.args) }
                Button("Copy PID") { copy("\(p.pid)") }
                Spacer()
                if !p.isSelf {
                    Button("Force Kill") { store.stop([p], force: true) }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 5)
        }
        .padding(.leading, 62)
        .padding(.trailing, 10)
        .padding(.bottom, 10)
        .transition(.opacity)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(4)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private var contextMenu: some View {
        ForEach(p.ports, id: \.self) { port in
            Button { open(port) } label: { Text(verbatim: "Open localhost:\(port)") }
        }
        Divider()
        if !displayPath.isEmpty {
            Button("Show Folder in Finder") { showFolder() }
        }
        Button("Copy Command") { copy(p.args) }
        Button("Copy PID") { copy("\(p.pid)") }
        if !p.isSelf {
            Divider()
            Button("Stop") { store.stop([p], force: false) }
            Button("Force Kill") { store.stop([p], force: true) }
        }
    }

    private func open(_ port: Int) {
        if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
    }

    private func showFolder() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: p.cwd)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        store.show("Copied")
    }

    static func duration(_ s: Int) -> String {
        switch s {
        case ..<60: "\(s)s"
        case ..<3600: "\(s / 60)m"
        case ..<86400: "\(s / 3600)h \(s % 3600 / 60)m"
        default: "\(s / 86400)d \(s % 86400 / 3600)h"
        }
    }
}

/// Lets the panel be dragged by the area it sits behind (the header), while buttons on top keep working.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The panel's backdrop: a blur of what is behind it under a mostly solid fill, so text stays readable
/// over any window, photo or video. (Clear glass looked good on a plain desktop and was unreadable on a busy one.)
struct PanelBackground: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if Snapshot.isActive { return FrostedFill() }
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = cornerRadius
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        let fill = SolidFill(frame: blur.bounds)
        fill.autoresizingMask = [.width, .height]
        blur.addSubview(fill)
        return blur
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class SolidFill: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.withAlphaComponent(0.72).setFill()
            bounds.fill()
        }
    }
}

/// Stand-in for the backdrop when rendering off screen.
private final class FrostedFill: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        (dark ? NSColor(white: 0.14, alpha: 0.92) : NSColor(white: 0.96, alpha: 0.9)).setFill()
        bounds.fill()
    }
}
