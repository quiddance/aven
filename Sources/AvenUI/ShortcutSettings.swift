import AppKit
import AvenKit
import SwiftUI

private enum ShortcutCategory: String, CaseIterable {
    case windows = "Windows & App"
    case tabs = "Tabs & Pins"
    case spaces = "Spaces & Profiles"
    case splits = "Split View"
    case navigation = "Navigation"
    case page = "Page Tools"
    case library = "Sidebar & Library"
    case editing = "Editing & Clipboard"

    init(_ command: BrowserCommand) {
        switch command {
        case .newWindow, .closeWindow, .privateWindow, .settings, .glance, .minimize, .fullscreen, .hideApp, .hideOthers, .quit:
            self = .windows
        case .newTab, .closeTab, .reopenTab, .nextTab, .previousTab, .recentTab, .previousRecentTab,
            .closeRecentTab, .tab1, .tab2, .tab3, .tab4, .tab5, .tab6, .tab7, .tab8, .lastTab,
            .pinTab, .resetPin, .replacePin, .newFolder, .duplicateTab, .muteTab, .clearTabs:
            self = .tabs
        case .newSpace, .newProfile, .editSpace, .spaceTheme, .spaceIcon, .resetSpacePins, .nextSpace,
            .previousSpace, .space1, .space2, .space3, .space4, .space5, .space6, .space7, .space8, .space9,
            .spaces:
            self = .spaces
        case .addSplit, .moveSplitLeft, .moveSplitRight, .moveSplitUp, .moveSplitDown, .rotateSplits, .closeSplit:
            self = .splits
        case .openLocation, .openFile, .newDocument, .back, .forward, .reload, .forceReload, .stop:
            self = .navigation
        case .sharePage, .find, .findNext, .findPrevious, .zoomIn, .zoomOut, .resetZoom,
            .viewSource, .reader, .printPage, .savePage, .developerMode, .developerTools, .console, .inspectElements:
            self = .page
        case .sidebar, .library, .downloads, .media, .archive, .clearArchive, .history, .dismissFeature:
            self = .library
        case .undo, .redo, .cut, .copy, .paste, .pasteMatchingStyle, .selectAll, .copyURL,
            .copyMarkdown, .copyQuote, .pasteAsTab:
            self = .editing
        }
    }
}

struct ShortcutSettings: View {
    @ObservedObject var store: AvenStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""

    private func title(_ command: BrowserCommand) -> String {
        if let index = BrowserCommand.numberedSpaces.firstIndex(of: command),
            store.workspace.spaces.indices.contains(index)
        {
            return "Go to “\(store.workspace.spaces[index].name)”"
        }
        return command.title
    }

    var body: some View {
        let bindings = ShortcutCatalog.resolve(store.workspace.shortcutOverrides)
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = BrowserCommand.allCases.filter { command in
            if BrowserCommand.legacySpaceEditorCommands.contains(command),
                store.workspace.shortcutOverrides?[command.rawValue]?.binding == nil
            {
                return false
            }
            if let index = BrowserCommand.numberedSpaces.firstIndex(of: command),
                !store.workspace.spaces.indices.contains(index)
            {
                return false
            }
            return search.isEmpty || title(command).localizedCaseInsensitiveContains(search)
                || ShortcutCategory(command).rawValue.localizedCaseInsensitiveContains(search)
                || bindings[command]?.contains(where: { $0.display.localizedCaseInsensitiveContains(search) }) == true
        }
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
                }.disabled(store.workspace.shortcutOverrides?.isEmpty != false)
            }
        }
        .settingsPaneInsets()
    }

    private func shortcutRow(_ command: BrowserCommand, bindings: [ShortcutBinding]) -> some View {
        let customized = store.workspace.shortcutOverrides?[command.rawValue] != nil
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
                        "That shortcut is already assigned to “\(owner.title)”. Change or disable that binding first."
                } catch { store.error = "Use a key with Command, Control, or Option." }
            }
            .frame(width: 142, height: 28)

            Button {
                do { try store.resetShortcut(command) } catch {
                    store.error = "The default shortcut conflicts with a custom binding. Change that binding first."
                }
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .foregroundStyle(customized ? .secondary : .quaternary)
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(24)))
            .disabled(!customized)
            .help("Reset Shortcut")
            .accessibilityLabel("Reset \(title(command))")

            Button {
                try? store.setShortcut(command, binding: nil)
            } label: {
                Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(.secondary)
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
                let key = event.charactersIgnoringModifiers ?? ""
                let binding = ShortcutBinding(key, event.modifierFlags)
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
                        NSApp.applicationIconImage = image
                        store.updatePreferences { $0.icon = name }
                    } label: {
                        HStack(spacing: 14) {
                            if let image = avenIcon(name) {
                                Image(nsImage: image).resizable().interpolation(.high).frame(width: 56, height: 56)
                                    .accessibilityHidden(true)
                            }
                            Text(name.capitalized).font(.headline)
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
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
