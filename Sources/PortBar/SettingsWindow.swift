import AppKit
import SwiftUI

// MARK: - Window

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    convenience init(store: PortStore, settings: AppSettings, updater: Updater) {
        let window = NSWindow(
            // Tall enough to show every preference without scrolling, when the screen allows it.
            contentRect: NSRect(x: 0, y: 0, width: SettingsView.width,
                                height: min(780, (NSScreen.main?.visibleFrame.height ?? 800) - 60)),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "PortBar Settings"
        window.titleVisibility = .hidden   // the header below already says PortBar
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: SettingsView.width, height: 460)
        window.maxSize = NSSize(width: SettingsView.width, height: 1200)
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(store: store, settings: settings, updater: updater) { [weak window] in
            window?.close()
        })
        self.init(window: window)
        window.delegate = self
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

// MARK: - View

struct SettingsView: View {
    static let width: CGFloat = 480

    enum Tab: String, CaseIterable {
        case preferences = "Preferences"
        case howToUse = "How to Use"
    }

    @ObservedObject var store: PortStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updater: Updater
    @State var tab: Tab = .preferences
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    switch tab {
                    case .preferences: preferences
                    case .howToUse: howToUse
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("PortBar").font(.title3).fontWeight(.semibold)
                    Text("v\(updater.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                Text("Every open port on your Mac, and who started it")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: Preferences

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Show PortBar")
            SettingRow(icon: "menubar.rectangle", title: "Show in menu bar",
                       description: "The icon shows how many ports are open.") {
                Toggle("", isOn: $settings.showStatusBarIcon).toggleStyle(.switch).labelsHidden()
            }
            rowDivider
            SettingRow(icon: "dock.rectangle", title: "Show in Dock",
                       description: "Also adds PortBar to the ⌘Tab switcher.") {
                Toggle("", isOn: $settings.showDockIcon).toggleStyle(.switch).labelsHidden()
            }
            rowDivider
            SettingRow(icon: "keyboard", title: "Open shortcut",
                       description: "Opens the panel from anywhere.") {
                Picker("", selection: $settings.shortcut) {
                    ForEach(Shortcut.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }

            sectionLabel("Ports")
            SettingRow(icon: "eye", title: "Show macOS and app ports",
                       description: "Also lists ports from macOS, other apps and the agents.") {
                Toggle("", isOn: $store.showSystem).toggleStyle(.switch).labelsHidden()
            }

            sectionLabel("System")
            SettingRow(icon: "power", title: "Launch at login",
                       description: "Start PortBar when you log in.") {
                Toggle("", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
                    .toggleStyle(.switch).labelsHidden()
            }

            sectionLabel("Updates")
            SettingRow(icon: "clock.arrow.circlepath", title: "Check automatically",
                       description: "Looks for a new version once a day.") {
                Toggle("", isOn: $settings.autoCheckUpdates).toggleStyle(.switch).labelsHidden()
            }
            rowDivider
            SettingRow(icon: "arrow.down.circle", title: "PortBar \(updater.currentVersion)", description: updateStatus) {
                if let release = updater.availableRelease {
                    Button("Install \(release.version)") { Task { await updater.install(release) } }
                        .buttonStyle(.borderedProminent)
                } else if updater.state == .checking || updater.state == .installing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Check Now") { Task { await updater.check(userInitiated: true) } }
                }
            }

            sectionLabel("PortBar")
            SettingRow(icon: "xmark.circle", title: "Quit PortBar",
                       description: "Closes PortBar. Your ports keep running.") {
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
    }

    private var updateStatus: String {
        switch updater.state {
        case .idle: "Updates come from the GitHub releases page."
        case .checking: "Checking…"
        case .upToDate: "You have the latest version."
        case .available(let release): "Version \(release.version) is available."
        case .installing: "Installing…"
        case .failed(let message): "Couldn't check: \(message)"
        }
    }

    // MARK: How to use

    private var howToUse: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Quick Start")
            VStack(alignment: .leading, spacing: 14) {
                StepRow(number: 1, title: "Open the panel",
                        text: "Click the PortBar icon in the menu bar or the Dock"
                            + (settings.shortcut == .off ? "." : ", or press \(settings.shortcut.title)."))
                StepRow(number: 2, title: "See who started each port",
                        text: "Ports sit under the app that launched them: a coding agent, your editor, your terminal or Docker.")
                StepRow(number: 3, title: "Stop what you don't need",
                        text: "Click ■ on a row, then Stop. Hover a group's name to stop everything it started.")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)

            sectionLabel("Good to Know")
            VStack(alignment: .leading, spacing: 14) {
                StepRow(symbol: "safari", title: "Open in the browser",
                        text: "Click a port number, or press Return in search to open the top match.")
                StepRow(symbol: "list.bullet.indent", title: "Full details",
                        text: "Click a row for the command, folder and the chain of processes that started it.")
                StepRow(symbol: "clock", title: "Orange time",
                        text: "A coding session left this running for more than a day.")
                StepRow(symbol: "wifi", title: "Network mark",
                        text: "The port can be reached from other devices on your network.")
                StepRow(symbol: "bolt", title: "Force kill",
                        text: "Hold ⌥ while you click Stop, for a process that ignores the first request.")
            }
            .padding(.horizontal, 24)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button { open("https://developerpritam.in/donate") } label: { Label("Buy Me a Coffee", systemImage: "cup.and.saucer") }
            Button { open("https://portbar.developerpritam.in") } label: { Label("Website", systemImage: "globe") }
            Button("GitHub") { open("https://github.com/\(Updater.repo)") }
            Spacer()
            Button("Done") { close() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: Helpers

    private var rowDivider: some View { Divider().padding(.leading, 70) }

    private func sectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .tracking(0.8)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Rows

/// Icon, title and a one-line explanation on the left; the control on the right.
private struct SettingRow<Control: View>: View {
    let icon: String
    let title: String
    let description: String
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 7)
    }
}

private struct StepRow: View {
    var number: Int?
    var symbol: String?
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Color.primary.opacity(0.06)).frame(width: 28, height: 28)
                if let number {
                    Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
