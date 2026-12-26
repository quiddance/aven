import AppKit
import AvenKit
import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var keyboard = ShortcutKeyboard.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""

    private func title(_ command: BrowserCommand) -> String { store.presentationWorkspace.shortcutTitle(command) }

    private var bindings: [BrowserCommand: [ShortcutBinding]] {
        var bindings = ShortcutController(
            platform: .macOS,
            overrides: keyboard.layout.overrides(store.presentationWorkspace.shortcutOverrides(for: .macOS)),
            available: \.isAvailableOnMac
        ).bindings
        bindings[.closeRecentTab] = store.shortcuts(for: .closeRecentTab)
        return bindings
    }

    var body: some View {
        let bindings = bindings
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = store.presentationWorkspace.matchingShortcuts(search, bindings: bindings, display: \.display)
            .filter(\.isAvailableOnMac)
        let groups = Dictionary(grouping: matches, by: ShortcutCategory.init)

        VStack(alignment: .leading, spacing: 12) {
            SettingsSearchField(prompt: "Search categories, actions, or shortcuts…", text: $query)

            ScrollView {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(ShortcutCategory.allCases, id: \.self) { category in
                            if let commands = groups[category] {
                                Section {
                                    ForEach(commands.sorted { title($0) < title($1) }, id: \.self) { command in
                                        shortcutRow(command, bindings: bindings[command] ?? [])
                                        Divider()
                                    }
                                } header: {
                                    Text(category.rawValue)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            colorScheme == .dark
                                                ? Color(red: 0.12, green: 0.15, blue: 0.19)
                                                : Color(white: 0.93)
                                        )
                                        .accessibilityAddTraits(.isHeader)
                                }
                            }
                        }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .settingsSurface()

            HStack {
                Text("Click a binding to edit it. Escape cancels.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reset All Shortcuts…") {
                    AvenPrompt(
                        title: "Reset all shortcuts?",
                        message: "Your custom keyboard bindings will be replaced with Aven’s defaults.",
                        accept: "Reset Shortcuts", destructive: true
                    ).confirm { store.resetAllShortcuts() }
                }.disabled(store.presentationWorkspace.shortcutOverrides(for: .macOS)?.isEmpty != false)
            }
        }
        .settingsPaneInsets()
    }

    private func shortcutRow(_ command: BrowserCommand, bindings: [ShortcutBinding]) -> some View {
        let customized = store.presentationWorkspace.shortcutOverrides(for: .macOS)?[command.rawValue] != nil
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title(command))
                if command == .closeTab {
                    Text("Closes the window after the last open tab.").font(.caption).foregroundStyle(.secondary)
                } else if command == .dismissFeature {
                    Text("Dismisses the active panel or cancels Glance address editing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if customized { Text("Customized").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            ShortcutRecorder(
                title: bindings.map(\.display).joined(separator: " / "),
                recording: {
                    store.shortcutRecording = $0
                }
            ) { binding in
                do { try store.setShortcut(command, binding: binding) } catch ShortcutError.conflict(let owner) {
                    store.error =
                        "That shortcut is already assigned to “\(owner.title(on: .macOS))”. Change or disable that binding first."
                } catch { store.error = "Use a key with Command, Control, or Option." }
            }
            .frame(width: 142, height: 28)

            Button {
                do { try store.resetShortcut(command) } catch {
                    store.error = "The default shortcut conflicts with a custom binding. Change that binding first."
                }
            } label: {
                Image(avenSymbol: "arrow.counterclockwise")
                    .foregroundStyle(customized ? .secondary : .quaternary)
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(24)))
            .disabled(!customized)
            .help("Reset Shortcut")
            .accessibilityLabel("Reset \(title(command))")

            Button {
                try? store.setShortcut(command, binding: nil)
            } label: {
                Image(avenSymbol: "xmark", size: 10).foregroundStyle(.secondary)
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(24)))
            .help("Disable Shortcut")
            .accessibilityLabel("Disable \(title(command))")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    let title: String
    let recording: (Bool) -> Void
    let save: (ShortcutBinding) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title.isEmpty ? "Record Shortcut" : title, target: context.coordinator, action: #selector(Coordinator.record(_:)))
        button.bezelStyle = .rounded; button.setAccessibilityLabel("Shortcut: \(button.title)")
        context.coordinator.button = button; context.coordinator.save = save; context.coordinator.recording = recording
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) { context.coordinator.save = save; context.coordinator.title = title.isEmpty ? "Record Shortcut" : title; if context.coordinator.monitor == nil { button.title = context.coordinator.title; button.setAccessibilityLabel("Shortcut: \(button.title)") } }
    static func dismantleNSView(_ button: NSButton, coordinator: Coordinator) { coordinator.stop() }
    final class Coordinator: NSObject {
        weak var button: NSButton?
        var save: ((ShortcutBinding) -> Void)?
        var recording: ((Bool) -> Void)?
        var title = "Record Shortcut"
        var monitor: Any?
        @objc func record(_ sender: NSButton) {
            stop(); recording?(true); sender.title = "Type shortcut…"; sender.setAccessibilityLabel("Recording shortcut")
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown || event.window !== self.button?.window { self.stop(); return event }
                let binding = MainActor.assumeIsolated { ShortcutKeyboard.shared.layout.binding(for: event) }
                if binding == .escape { self.stop(); return nil }
                if binding.isValid { self.stop(); self.save?(binding) } else { NSSound.beep() }
                return nil
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; button?.title = title; recording?(false) }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

struct IconSettings: View {
    @ObservedObject var store: AvenStore
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(["ivory", "cobalt", "midnight", "ember"], id: \.self) { name in
                    let selected = store.preferences.icon == name
                    Button {
                        guard let image = avenIcon(name) else {
                            store.error = "This icon is missing from the application."
                            return
                        }
                        store.updatePreferences { $0.icon = name }
                        if !DockIconChoice.apply(name, image: image) {
                            store.error = "Aven couldn’t save the Dock icon for when the browser is closed."
                        }
                    } label: {
                        HStack(spacing: 14) {
                            if let image = avenIcon(name) {
                                Image(nsImage: image).resizable().interpolation(.high).frame(width: 56, height: 56)
                                    .accessibilityHidden(true)
                            }
                            Text(name.capitalized).font(.headline)
                            Spacer(minLength: 0)
                            if selected {
                                Image(avenSymbol: "checkmark.circle.fill").foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 56)
                        .padding(14)
                        .settingsSurface(selected: selected)
                    }
                    .buttonStyle(AvenButtonStyle(layout: .row, radius: 12))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.settingsPaneInsets()
        }
    }
}

func avenIcon(_ name: String) -> NSImage? {
    guard ["ivory", "cobalt", "midnight", "ember"].contains(name) else { return nil }
    return Bundle.main.resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent("AvenIcons/\(name).png")) }
}

enum DockIconChoice {
    @MainActor @discardableResult
    static func apply(_ name: String, image: NSImage) -> Bool {
        NSApp.applicationIconImage = image
        guard let identifier = Bundle.main.bundleIdentifier,
            identifier == "dev.aven.browser" || BrowserDistribution.isNightly(),
            !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--aven-smoke-") })
        else { return true }
        return publish(name, domain: identifier + ".docktile")
    }

    // The Dock may already be hosting the tile when the selection changes.
    static func publish(_ name: String, domain: String) -> Bool {
        let key = "variant" as CFString
        let suite = domain as CFString
        let previous = CFPreferencesCopyAppValue(key, suite) as? String
        guard previous != name else { return true }
        CFPreferencesSetAppValue(key, name as CFString, suite)
        guard CFPreferencesAppSynchronize(suite) else { return false }
        DistributedNotificationCenter.default().postNotificationName(
            .init(domain + ".changed"), object: nil, userInfo: nil, deliverImmediately: true)
        return true
    }
}
