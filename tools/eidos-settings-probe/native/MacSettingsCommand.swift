import AppKit
import AvenCore
@testable import AvenCoreDesktopBridge
import EidosHost

/// Disposable, guest-only command exercise. No application menu, monitor or browser route.
@main
@MainActor
final class MacSettingsCommand: NSObject, NSMenuItemValidation {
    private typealias Demand = DesktopSettingsDemand
    private typealias Navigation = DesktopSettingsNavigation

    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private final class ProfilesDocument: NSView {
        override var isFlipped: Bool { true }
    }

    private let profiles = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
    private let owner = UUID()
    private let platform = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private lazy var navigation = Navigation(window: owner, host: platform)
    private lazy var demand = Demand(navigation)
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 430), styleMask: [.titled], backing: .buffered, defer: false
    )
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 640, height: 430))
    private let filter = NSSearchField(frame: NSRect(x: 300, y: 382, width: 290, height: 26))
    private let heading = NSTextField(labelWithString: "General")
    private let menu = NSMenu(title: "Settings")
    private let item = NSMenuItem(title: "Search Settings…", action: #selector(search), keyEquivalent: "")
    private var host: EidosHost?
    private var pending: [(UUID, Data)] = []
    private var active = false
    private var general: EidosHost?
    private var changes: [Data] = []
    private var workspace = Workspace()
    private let source = UUID()
    private var generation: UInt64 = 1
    private lazy var coordinator = DesktopGeneralSettings(navigation: navigation, macSource: source)
    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-search"],
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private var keyWindow: Bool {
        NSApp.isActive && window.isVisible && window.isKeyWindow && NSApp.keyWindow === window
    }

    private func requireKey() {
        Self.requireGuest()
        guard keyWindow else { exit(3) }
        precondition(pane.window === window)
    }

    private func context() -> Demand.Context {
        let focus: Demand.Focus
        if !keyWindow {
            focus = .outsideSettings
        } else if window.attachedSheet != nil || NSApp.modalWindow != nil {
            focus = .modal
        } else if let editor = window.firstResponder as? NSTextView {
            if editor.hasMarkedText() {
                focus = .composing
            } else if let host, controls(host.root, NSSearchField.self).first?.currentEditor() === editor {
                focus = .transientSearch
            } else {
                focus = .localEditor
            }
        } else {
            focus = .settings
        }
        return Demand.Context(
            scope: navigation.snapshot.scope, host: platform, features: [.macProfiles],
            focus: focus, admitted: active && keyWindow)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let current = context()
        return menuItem === item && current.admitted && current.focus == .settings && window.firstResponder === pane
            && host == nil
    }

    @objc private func search() {
        guard validateMenuItem(item), let initial = demand.open(.menu, in: context()), let session = demand.session
        else { return }
        requireKey()
        let pointer = Data(owner.uuidString.utf8).withUnsafeBytes { window in
            Data(session.uuidString.utf8).withUnsafeBytes { session in
                aven_mac_search_session_create(
                    EidosBytes(data: window.bindMemory(to: UInt8.self).baseAddress, len: window.count),
                    EidosBytes(data: session.bindMemory(to: UInt8.self).baseAddress, len: session.count))
            }
        }
        guard let pointer else { fatalError("Search factory failed") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        self.host = host
        // The native host may still be pumping. Only enqueue here, never call back into the host.
        host.onIntent = { [weak self] bytes in self?.pending.append((session, bytes)) }
        host.lifecycle(0)
        host.resize(CGSize(width: 640, height: 360))
        pane.addSubview(host.root)
        send(initial, revision: 1)
    }

    private func send(_ frame: Data, revision: UInt64) {
        requireKey()
        var revision = revision.littleEndian
        var data = withUnsafeBytes(of: &revision) { Data($0) }
        data.append(frame)
        precondition(host?.updateSnapshot(data) == true)
    }

    private func receive(_ expected: String) async throws -> Data {
        try await wait { !self.pending.isEmpty }
        requireKey()
        let (session, bytes) = pending.removeFirst()
        precondition(session == demand.session && bytes == Data(expected.utf8), "Unexpected search intent")
        return bytes
    }

    private func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            if let item = child as? T { return [item] }
            // The search field owns its embedded controls. Only inspect sibling actions.
            if child is NSSearchField { return [] }
            return controls(child, type)
        }
    }

    private func editor(_ field: NSSearchField) -> NSTextView {
        requireKey()
        guard let host, let text = field.currentEditor() as? NSTextView, text === window.firstResponder,
            text.isEditable, !text.hasMarkedText(), field.isEnabled, !field.isHiddenOrHasHiddenAncestor,
            field.isDescendant(of: host.root)
        else { fatalError("Search lost focus") }
        return text
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for AppKit")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func key(_ code: UInt16, _ characters: String, in field: NSSearchField) {
        _ = editor(field)
        let flags: NSEvent.ModifierFlags = code == 125 || code == 126 ? [.function, .numericPad] : []
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
        else { fatalError("Could not construct local key") }
        guard let host else { fatalError("Missing host") }
        if !host.handleKeyEvent(event) {
            precondition(code != 53, "Search must consume Escape")
            window.sendEvent(event)
        }
    }

    private var panels: [NSWindow] { (window.childWindows ?? []).filter(\.isVisible) }

    private func expect(_ labels: [String], disabled: Bool = false) async throws -> NSTableView {
        requireKey()
        guard panels.count == 1, let panel = panels.first, !panel.isKeyWindow, let root = panel.contentView else {
            fatalError("Expected one non-key suggestion panel")
        }
        let tables = controls(root, NSTableView.self)
        guard tables.count == 1, let table = tables.first, table.numberOfRows == labels.count else {
            fatalError("Unexpected suggestion count")
        }
        // Panel visibility can be reported before AppKit has displayed its cells.
        try await wait {
            labels.indices.allSatisfy { table.view(atColumn: 0, row: $0, makeIfNecessary: false) != nil }
        }
        requireKey()
        for (index, label) in labels.enumerated() {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NSTableCellView,
                let field = cell.textField
            else { fatalError("Missing visible suggestion") }
            precondition(field.stringValue == label && cell.accessibilityLabel() == label)
            precondition(field.isEnabled == !disabled && cell.isAccessibilityEnabled() == !disabled)
        }
        precondition(table.selectedRow == -1)
        return table
    }

    private func invoke() async throws -> NSSearchField {
        requireKey()
        menu.update()
        precondition(item.isEnabled && item.keyEquivalent.isEmpty && pending.isEmpty)
        menu.performActionForItem(at: 0)
        guard let host, let field = controls(host.root, NSSearchField.self).first else {
            fatalError("Missing transient field")
        }
        try await wait { field.currentEditor() != nil }
        precondition(editor(field).string.isEmpty && field.accessibilityIdentifier() == "SettingsSearch")
        menu.update()
        precondition(!item.isEnabled)
        return field
    }

    private func edit(_ field: NSSearchField, text: String, revision: UInt64) async throws {
        let input = editor(field)
        input.insertText(text, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
        _ = try await receive("edit:\(revision)")
        guard let session = demand.session, let host, controls(host.root, NSSearchField.self).first === field,
            editor(field).string == text,
            let frame = demand.edit(editor(field).string, session: session, revision: revision, in: context())
        else { fatalError("Stale edit") }
        send(frame, revision: revision + 1)
        _ = try await receive("visible:\(revision + 1)")
        precondition(editor(field).string == text)
    }

    private func verifyScroll(_ target: DesktopSettingsSearch.Heading) {
        requireKey()
        precondition(navigation.snapshot.pane == .section(.profiles))
        let document = ProfilesDocument(frame: NSRect(x: 0, y: 0, width: 640, height: 1300))
        let titles = ["Search", "Command bar search providers", "Tabs and downloads"]
        for (index, title) in titles.enumerated() {
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: 16, y: 24 + CGFloat(index) * 450, width: 540, height: 30)
            document.addSubview(label)
        }
        profiles.documentView = document
        pane.addSubview(profiles)
        pane.layoutSubtreeIfNeeded()
        let anchors = document.subviews.compactMap { $0 as? NSTextField }.filter {
            !$0.isHiddenOrHasHiddenAncestor && $0.window === window && !$0.frame.isEmpty
        }
        precondition(anchors.count == 3 && anchors[1].frame.minY > document.visibleRect.maxY)
        precondition(demand.canReveal(target, in: context()))
        var deliveries = 0
        func complete() -> Bool {
            demand.completeLayout(
                target, pane: .section(.profiles), laidOutStaticTitles: anchors.map(\.stringValue), in: context()
            ) { index in
                deliveries += 1
                precondition(index == 1)
                heading.stringValue = anchors[index].stringValue
                precondition(document.scrollToVisible(anchors[index].frame))
            }
        }
        precondition(complete() && document.visibleRect.contains(anchors[1].frame))
        document.scroll(NSPoint(x: 0, y: 820))
        let manual = document.visibleRect
        precondition(!manual.intersects(anchors[1].frame) && manual.contains(anchors[2].frame))
        precondition(!complete() && deliveries == 1 && document.visibleRect == manual)
    }

    private func finish(_ field: NSSearchField, action: String?) async throws {
        guard let host, let session = demand.session, let revision = demand.revision else {
            fatalError("Retired search")
        }
        var requested: DesktopSettingsSearch.Heading?
        if let action {
            let bytes = try await receive("1|\(owner.uuidString)|\(session.uuidString)|\(revision)|\(action)")
            requireKey()
            guard let effects = demand.perform(bytes, in: context()) else { fatalError("Rejected choice") }
            precondition(effects.contains(.focusSection(navigation.snapshot.selected)))
            heading.stringValue = navigation.snapshot.selected.rawValue
            if case .revealAfterLayout(let target) = effects.last {
                precondition(demand.canReveal(target, in: context()))
                requested = target
            }
            precondition(demand.perform(bytes, in: context()) == nil)
        } else {
            _ = try await receive("escape:\(revision)")
            precondition(demand.dismiss(session: session, revision: revision))
        }
        precondition(field.window == nil && panels.isEmpty && demand.session == nil)
        send(Data(), revision: revision + 1)
        precondition(host.close() == nil)
        host.root.removeFromSuperview()
        self.host = nil
        precondition(window.makeFirstResponder(pane))
        profiles.removeFromSuperview()
        if let requested {
            if navigation.snapshot.selected == .general {
                try await verifyGeneral(requested)
            } else {
                verifyScroll(requested)
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty && window.firstResponder === pane && filter.stringValue == "local fixture")
    }

    private func run() async throws {
        defer { window.close() }
        Self.requireGuest()
        window.isReleasedWhenClosed = false
        window.contentView = pane
        item.target = self
        menu.addItem(item)
        pane.menu = menu
        heading.frame = NSRect(x: 15, y: 380, width: 270, height: 28)
        pane.addSubview(heading)
        pane.addSubview(filter)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        requireKey()
        active = true
        filter.stringValue = "local fixture"
        precondition(window.makeFirstResponder(filter))
        try await wait { self.filter.currentEditor() != nil }
        menu.update()
        precondition(!item.isEnabled && context().focus == .localEditor)
        search()
        precondition(host == nil && filter.currentEditor() === window.firstResponder)
        precondition(window.makeFirstResponder(pane))

        let first = try await invoke()
        let prior = demand.session
        try await edit(first, text: "qzx", revision: 1)
        _ = try await expect(["No matching settings"], disabled: true)
        key(53, "\u{1B}", in: first)
        try await finish(first, action: nil)
        precondition(navigation.snapshot.selected == .general)

        let second = try await invoke()
        precondition(prior != demand.session)
        try await edit(second, text: "search", revision: 1)
        let results = try await expect(["Search  ·  Profiles", "Command bar search providers  ·  Profiles"])
        key(125, "\u{F701}", in: second)
        key(125, "\u{F701}", in: second)
        precondition(results.selectedRow == 1)
        key(36, "\r", in: second)
        try await finish(second, action: "pick:1")
        precondition(navigation.snapshot.selected == .profiles && heading.stringValue == "Command bar search providers")

        let third = try await invoke()
        guard let host, let back = controls(host.root, NSButton.self).first, back.title == "Back", back.isEnabled
        else { fatalError("Missing Back") }
        requireKey()
        back.performClick(nil)
        try await finish(third, action: "back")
        precondition(navigation.snapshot.selected == .general && heading.stringValue == "General")
        precondition(profiles.superview == nil)
        try await generalJourney("Tab switcher")
        generation += 1
        try await transparencyJourney()
        print("PASS Web transparency reveal, toggle, detail, return and stale events")
        generation += 1
        try await generalJourney("Updates")
        print("PASS Updates reveal, reversible automatic toggle, stale rejection and Back")
        active = false
        demand.retire()
        menu.update()
        precondition(!item.isEnabled)
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                try await MacSettingsCommand().run()
                print("PASS AppKit Settings command, protected filter, Escape, selection, Back and retirement")
                exit(0)
            } catch {
                exit(1)
            }
        }
        app.run()
    }
}

extension MacSettingsCommand {
    private func generalJourney(_ title: String) async throws {
        requireKey()
        precondition(
            navigation.perform(.select(.links), from: navigation.snapshot.scope, current: platform, admitted: active))
        heading.stringValue = navigation.snapshot.selected.rawValue
        let field = try await invoke()
        try await edit(field, text: title.lowercased(), revision: 1)
        let table = try await expect([title + "  ·  General"])
        key(125, "\u{F701}", in: field)
        precondition(table.selectedRow == 0)
        key(36, "\r", in: field)
        try await finish(field, action: "pick:0")
        guard let general else { fatalError("Missing General pane") }
        if title == "Updates" {
            let before = workspace.preferences
            let original = automatic
            try await changeAutomatic(general, to: !original)
            try await changeAutomatic(general, to: original)
            precondition(workspace.preferences == before && transparent)
        }
        let again = try await invoke()
        guard let host, let back = controls(host.root, NSButton.self).first, back.title == "Back", back.isEnabled
        else { fatalError("Missing Links return") }
        requireKey()
        back.performClick(nil)
        try await finish(again, action: "back")
        precondition(navigation.snapshot.selected == .links && heading.stringValue == "Links")
        retireGeneral(general)
    }

    private func retireGeneral(_ general: EidosHost) {
        requireKey()
        coordinator.retire()
        precondition(general.updateSnapshot(Data()))
        precondition(
            controls(general.root, NSPopUpButton.self).isEmpty && controls(general.root, NSSwitch.self).isEmpty)
        precondition(defaultButtons(general).isEmpty)
        precondition(general.close() == nil)
        general.root.removeFromSuperview()
        self.general = nil
        precondition(changes.isEmpty && workspace.preferences?.tabSwitcher.layout == .gallery)
    }

    private func mountGeneral() -> EidosHost {
        requireKey()
        func bytes<T>(_ id: UUID, _ body: (EidosBytes) -> T) -> T {
            Data(id.uuidString.utf8).withUnsafeBytes {
                body(EidosBytes(data: $0.bindMemory(to: UInt8.self).baseAddress, len: $0.count))
            }
        }
        let pointer = bytes(owner) { window in
            bytes(coordinator.startupSession) { first in
                bytes(coordinator.sidebarSession) { second in
                    bytes(coordinator.switcherSession) { third in
                        bytes(coordinator.defaultBrowserSession) { browser in
                            bytes(coordinator.transparencySession) { sites in
                                bytes(coordinator.updatesSession) { updates in
                                    aven_general_updates_create(window, first, browser, second, third, sites, updates)
                                }
                            }
                        }
                    }
                }
            }
        }
        guard let pointer else { fatalError("Missing General factory") }
        let general = EidosHost(application: pointer, registry: EidosNativeRegistry())
        self.general = general
        general.onIntent = { [weak self] bytes in self?.changes.append(bytes) }
        general.lifecycle(0)
        general.resize(CGSize(width: 480, height: 300))
        pane.addSubview(general.root)
        return general
    }

    private func packet(_ operation: UInt8) -> Data {
        var revision = generation.littleEndian
        var data = Data([operation])
        withUnsafeBytes(of: &revision) { data.append(contentsOf: $0) }
        return data
    }

    private var facts: DesktopGeneralSettings.Facts {
        let prefs = workspace.preferences ?? BrowserPreferences()
        return .macOS(
            scope: navigation.snapshot.scope, source: source, revision: generation,
            restore: prefs.restoreSession, warn: true, position: workspace.sidebarPosition ?? .left,
            fullURL: prefs.showFullURL, switcher: prefs.tabSwitcher)
    }

    private var transparent: Bool {
        (workspace.preferences ?? BrowserPreferences()).transparentWebContent
    }

    private var automatic: Bool {
        (workspace.preferences ?? BrowserPreferences()).automaticAppUpdates
    }

    private func refresh(_ general: EidosHost) {
        requireKey()
        let c = context()
        guard
            let frame = coordinator.present(
                from: c.scope, current: platform, admitted: c.admitted, facts: facts, defaultBrowser: .macOS,
                transparency: .macOS(enabled: transparent), updates: .macOS(automatic: automatic)),
            let browser = frame.defaultBrowser, let sites = frame.transparency, let updates = frame.updates,
            frame.revision == generation
        else { fatalError("Unmatched group revisions") }
        var data = packet(1)
        data.append(frame.startup)
        data.append(10)
        data.append(browser)
        data.append(10)
        data.append(frame.sidebar)
        data.append(10)
        data.append(frame.switcher)
        data.append(10)
        data.append(sites)
        data.append(10)
        data.append(updates)
        precondition(general.updateSnapshot(data))
        pane.layoutSubtreeIfNeeded()
        let menus = controls(general.root, NSPopUpButton.self)
        let toggles = controls(general.root, NSSwitch.self)
        precondition(defaultButtons(general).count == 1 && defaultButtons(general)[0].isEnabled)
        precondition(menus.count == 4 && toggles.count == 5)
        precondition(menus.map(\.indexOfSelectedItem) == [0, generation == 1 ? 0 : 1, 1, 1])
        precondition(toggles.map(\.state) == [.on, .on, .off, transparent ? .on : .off, automatic ? .on : .off])
        precondition(menus.allSatisfy(\.isEnabled) && toggles.allSatisfy(\.isEnabled))
    }

    private func verifyGeneral(_ target: DesktopSettingsSearch.Heading) async throws {
        let general = mountGeneral()
        refresh(general)
        guard let scroll = controls(general.root, NSScrollView.self).first, let document = scroll.documentView
        else { fatalError("Missing General scroll") }
        let titles = [
            "Startup", "Default browser", "Sidebar and address bar", "Tab switcher", "Web transparency", "Updates",
        ]
        let labels = controls(document, NSTextField.self).filter {
            titles.contains($0.stringValue) && !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty
                && $0.window === window
        }
        precondition(labels.map(\.stringValue) == titles)
        guard let indexToReveal = titles.firstIndex(of: target.title), indexToReveal >= 3 else {
            fatalError("Unexpected General heading")
        }
        let anchor = labels[indexToReveal]
        let rect = anchor.convert(anchor.bounds, to: document)
        precondition(rect.minY > document.visibleRect.maxY && window.firstResponder === pane)
        var deliveries = 0
        func complete() -> Bool {
            demand.completeLayout(
                target, pane: navigation.snapshot.pane, laidOutStaticTitles: labels.map(\.stringValue), in: context()
            ) { index in
                deliveries += 1
                precondition(index == indexToReveal)
                var data = packet(2)
                data.append(UInt8(index))
                precondition(general.updateSnapshot(data))
            }
        }
        precondition(complete() && !complete() && deliveries == 1)
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(document.visibleRect.contains(rect) && anchor.visibleRect.contains(anchor.bounds))
        precondition(window.firstResponder === pane && changes.isEmpty)
        if indexToReveal != 3 { return }
        try await changeLayout(general)
        try await verifyDefaultRequest(general)
    }

    private func changeLayout(_ general: EidosHost) async throws {
        guard let menu = controls(general.root, NSPopUpButton.self).first(where: { $0.accessibilityLabel() == "View" }),
            menu.itemTitles == ["List", "Gallery"], menu.isEnabled, menu.window === window,
            !menu.isHiddenOrHasHiddenAncestor,
            let item = menu.item(at: 1), let action = item.action, let target = item.target
        else { fatalError("Missing View menu") }
        // The reveal targets the heading only. Scroll separately to operate the menu below it.
        menu.scrollToVisible(menu.bounds)
        precondition(!menu.bounds.isEmpty && menu.visibleRect.contains(menu.bounds))
        func choose() {
            requireKey()
            precondition(NSApp.sendAction(action, to: target, from: item))
        }
        choose()
        try await wait { !self.changes.isEmpty }
        requireKey()
        choose()
        let event = Data("1|\(owner.uuidString)|\(coordinator.switcherSession.uuidString)|1|layout|gallery".utf8)
        precondition(changes == [event] && !menu.isEnabled)
        let bytes = changes.removeFirst()
        var expected = workspace.preferences?.tabSwitcher ?? TabSwitcherPreferences()
        expected.layout = .gallery
        guard case .macSwitcher(let next) = try resolveGeneral(bytes), next == expected,
            try resolveGeneral(bytes) == nil,
            workspace.updateBrowserPreferences({ $0.tabSwitcher = next }) != nil
        else { fatalError("Invalid switcher change") }
        generation += 1
        refresh(general)
        let replay = try resolveGeneral(bytes)
        precondition(menu.window == nil && replay == nil)
        choose()
        precondition(changes.isEmpty && workspace.preferences?.tabSwitcher == expected)
    }

    private func defaultButtons(_ general: EidosHost) -> [NSButton] {
        controls(general.root, NSButton.self).filter { $0.accessibilityLabel() == "Make Aven the default browser" }
    }

    private func verifyDefaultRequest(_ general: EidosHost) async throws {
        requireKey()
        guard let button = defaultButtons(general).first, button.window === window,
            !button.isHiddenOrHasHiddenAncestor, button.isEnabled, button.isAccessibilityEnabled(),
            controls(button, NSTextField.self).map(\.stringValue) == ["Make Default…"],
            let target = button.target, let selector = button.action
        else { fatalError("Missing Make Default control") }
        button.scrollToVisible(button.bounds)
        precondition(!button.bounds.isEmpty && button.visibleRect.contains(button.bounds))
        let before = workspace.preferences
        button.performClick(nil)
        try await wait { !self.changes.isEmpty }
        requireKey()
        button.performClick(nil)
        let session = coordinator.defaultBrowserSession
        let event = Data("1|\(owner.uuidString)|\(session.uuidString)|2|default|open".utf8)
        precondition(changes == [event] && !button.isEnabled)
        let bytes = changes.removeFirst()
        // Stop at the typed intent. Never request a change from the operating system.
        guard try resolveGeneral(bytes) == .macMakeDefault, try resolveGeneral(bytes) == nil else {
            fatalError("Unexpected Default browser request")
        }
        generation += 1
        refresh(general)
        let replay = try resolveGeneral(bytes)
        precondition(replay == nil && button.window == nil)
        precondition(NSApp.sendAction(selector, to: target, from: button))
        precondition(changes.isEmpty && workspace.preferences == before && window.firstResponder === pane)
    }
}

extension MacSettingsCommand {
    private func transparencyJourney() async throws {
        requireKey()
        precondition(navigation.snapshot.selected == .links && !transparent)
        let field = try await invoke()
        try await edit(field, text: "web transparency", revision: 1)
        let table = try await expect(["Web transparency  ·  General"])
        key(125, "\u{F701}", in: field)
        precondition(table.selectedRow == 0)
        key(36, "\r", in: field)
        try await finish(field, action: "pick:0")
        guard let general, navigation.snapshot.pane == .section(.general) else {
            fatalError("Missing General destination")
        }
        try await changeTransparency(general)
        try await verifySites(general)
        retireGeneral(general)
    }

    private func resolveGeneral(_ bytes: Data) throws -> DesktopGeneralSettings.Effect? {
        requireKey()
        return try coordinator.resolve(
            bytes, current: platform, admitted: context().admitted, facts: facts, defaultBrowser: .macOS,
            transparency: .macOS(enabled: transparent), updates: .macOS(automatic: automatic))
    }

    private func receiveChange(_ session: UUID, _ suffix: String) async throws -> Data {
        try await wait { !self.changes.isEmpty }
        requireKey()
        let expected = Data("1|\(owner.uuidString)|\(session.uuidString)|\(generation)|\(suffix)".utf8)
        precondition(changes == [expected])
        return changes.removeFirst()
    }

    private func changeAutomatic(_ general: EidosHost, to next: Bool) async throws {
        requireKey()
        let switches = controls(general.root, NSSwitch.self)
        guard next != automatic,
            let toggle = switches.first(where: { $0.accessibilityLabel() == "Download updates automatically" }),
            toggle.isEnabled, toggle.window === window, !toggle.isHiddenOrHasHiddenAncestor,
            toggle.state == (automatic ? .on : .off), let target = toggle.target, let selector = toggle.action
        else { fatalError("Missing automatic update switch") }
        toggle.scrollToVisible(toggle.bounds)
        precondition(!toggle.bounds.isEmpty && toggle.visibleRect.contains(toggle.bounds))
        toggle.state = next ? .on : .off
        precondition(NSApp.sendAction(selector, to: target, from: toggle))
        let event = try await receiveChange(coordinator.updatesSession, next ? "automatic|1" : "automatic|0")
        guard !toggle.isEnabled, try resolveGeneral(event) == .updates(.automatic(next)),
            try resolveGeneral(event) == nil,
            workspace.updateBrowserPreferences({ $0.automaticAppUpdates = next }) != nil
        else { fatalError("Unexpected automatic update change") }
        generation += 1
        refresh(general)
        let stale = try resolveGeneral(event)
        precondition(stale == nil && coordinator.activeRevision == generation && toggle.window == nil)
        precondition(NSApp.sendAction(selector, to: target, from: toggle))
        precondition(changes.isEmpty && automatic == next && window.firstResponder === pane)
    }

    private func changeTransparency(_ general: EidosHost) async throws {
        requireKey()
        let switches = controls(general.root, NSSwitch.self)
        guard let toggle = switches.first(where: { $0.accessibilityLabel() == "Make supported websites transparent" }),
            toggle.isEnabled, toggle.window === window, !toggle.isHiddenOrHasHiddenAncestor, toggle.state == .off,
            let target = toggle.target, let selector = toggle.action
        else { fatalError("Missing transparency switch") }
        toggle.scrollToVisible(toggle.bounds)
        precondition(!toggle.bounds.isEmpty && toggle.visibleRect.contains(toggle.bounds))
        toggle.state = .on
        precondition(NSApp.sendAction(selector, to: target, from: toggle))
        let event = try await receiveChange(coordinator.transparencySession, "transparency|1")
        guard !toggle.isEnabled, try resolveGeneral(event) == .macTransparency(true), try resolveGeneral(event) == nil,
            workspace.updateBrowserPreferences({ $0.transparentWebContent = true }) != nil
        else { fatalError("Unexpected transparency toggle") }
        generation += 1
        refresh(general)
        let stale = try resolveGeneral(event)
        precondition(stale == nil && coordinator.activeRevision == generation && toggle.window == nil)
        precondition(NSApp.sendAction(selector, to: target, from: toggle))
        precondition(changes.isEmpty && transparent)
    }

    private func verifySites(_ general: EidosHost) async throws {
        requireKey()
        let buttons = controls(general.root, NSButton.self)
        guard let button = buttons.first(where: { $0.accessibilityLabel() == "Site Transparency" }),
            button.isEnabled, !button.isHiddenOrHasHiddenAncestor, button.window === window
        else { fatalError("Missing Site Transparency button") }
        button.scrollToVisible(button.bounds)
        precondition(!button.bounds.isEmpty && button.visibleRect.contains(button.bounds))
        let before = workspace.preferences
        button.performClick(nil)
        let event = try await receiveChange(coordinator.transparencySession, "sites|open")
        guard !button.isEnabled, try resolveGeneral(event) == .siteTransparencyOpened,
            try resolveGeneral(event) == nil, navigation.snapshot.pane == .siteTransparency,
            navigation.backTarget == .siteTransparencyLauncher
        else { fatalError("Unexpected detail route") }
        requireKey()
        let detail = context()
        precondition(navigation.perform(.back, from: detail.scope, current: platform, admitted: detail.admitted))
        precondition(navigation.snapshot.pane == .section(.general))
        generation += 1
        refresh(general)
        let stale = try resolveGeneral(event)
        precondition(stale == nil && coordinator.activeRevision == generation && button.window == nil)
        precondition(changes.isEmpty && workspace.preferences == before && window.firstResponder === pane)
        precondition(filter.stringValue == "local fixture")
    }
}
