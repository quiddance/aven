import AppKit
import EidosHost

// Only the isolated guest may activate a window. Send keys directly to that window.
@main
@MainActor
final class MacSearchHost {
    private static let windowID = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    private static let sessionID = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003"
    private static let size = CGSize(width: 640, height: 360)

    private enum Scenario: CaseIterable {
        case pick, enter, escapeOpen, escapeClosed, back, blur, clear
    }

    private let host: EidosHost
    private let window: NSWindow
    private var events: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-search"],
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private init() {
        Self.requireGuest()
        let pointer = Data(Self.windowID.utf8).withUnsafeBytes { window in
            Data(Self.sessionID.utf8).withUnsafeBytes { session in
                aven_mac_search_probe_create(
                    EidosBytes(data: window.bindMemory(to: UInt8.self).baseAddress, len: window.count),
                    EidosBytes(data: session.bindMemory(to: UInt8.self).baseAddress, len: session.count))
            }
        }
        guard let pointer else { fatalError("Search factory failed") }
        host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host.onIntent = { [weak self] in self?.events.append($0) }
        host.lifecycle(0)
        host.resize(Self.size)
        window.contentView = host.root
        window.center()
    }

    private func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            if let item = child as? T { return [item] }
            // The search field owns its embedded controls. Only inspect sibling actions.
            if child is NSSearchField { return [] }
            return controls(child, type)
        }
    }

    private func requireKey() {
        Self.requireGuest()
        guard NSApp.isActive && window.isVisible && window.isKeyWindow && NSApp.keyWindow === window else { exit(3) }
        precondition(host.root.window === window)
    }

    private func editor(_ field: NSSearchField) -> NSTextView {
        requireKey()
        guard let text = field.currentEditor() as? NSTextView, text === window.firstResponder,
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

    private func update(_ frame: String) {
        requireKey()
        precondition(host.updateSnapshot(Data(frame.utf8)), "Rejected synthetic frame")
    }

    private func edit(_ text: String, field: NSSearchField, revision: Int) async throws {
        let input = editor(field)
        let count = events.count
        input.insertText(text, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
        try await wait { self.events.count > count && self.panels.isEmpty }
        precondition(events.count == count + 1 && events.last == Data("edit:\(revision)".utf8))
        precondition(editor(field).string == text)
    }

    private func results(_ field: NSSearchField, checkEmpty: Bool) async throws -> NSTableView {
        if checkEmpty {
            try await edit("qzx", field: field, revision: 1)
            update("2")
            try await wait { self.events.count >= 2 }
            precondition(events.last == Data("visible:2".utf8))
            let empty = try await expect(["No matching settings"], disabled: true)
            key(125, "\u{F701}", in: field)
            precondition(empty.selectedRow == -1 && editor(field).string == "qzx")
        }
        try await edit("search", field: field, revision: checkEmpty ? 2 : 1)
        let count = events.count
        update("3")
        try await wait { self.events.count > count }
        precondition(events.last == Data("visible:3".utf8))
        precondition(editor(field).string == "search")
        return try await expect(["Search  ·  Profiles", "Command bar search providers  ·  Profiles"])
    }

    private func exercise(_ scenario: Scenario, field: NSSearchField) async throws -> String? {
        let prefix = "1|\(Self.windowID)|\(Self.sessionID)|"
        let buttons = controls(host.root, NSButton.self)
        if scenario == .back {
            guard buttons.count == 1, let button = buttons.first, button.title == "Back", button.isEnabled else {
                fatalError("Missing Back")
            }
            requireKey()
            button.performClick(nil)
            return prefix + "1|back"
        }
        precondition(buttons.isEmpty)
        if scenario == .escapeClosed {
            key(53, "\u{1B}", in: field)
            return "escape:1"
        }
        let table = try await results(field, checkEmpty: scenario == .pick)
        switch scenario {
        case .pick:
            for (code, row) in [(125, 0), (125, 1), (126, 0), (125, 1)] {
                key(UInt16(code), code == 125 ? "\u{F701}" : "\u{F700}", in: field)
                precondition(table.selectedRow == row && editor(field).string == "search")
            }
            key(36, "\r", in: field)
            return prefix + "3|pick:1"
        case .enter:
            key(36, "\r", in: field)
            return prefix + "3|enter"
        case .escapeOpen:
            key(53, "\u{1B}", in: field)
            return "escape:3"
        case .blur:
            _ = editor(field)
            precondition(window.makeFirstResponder(nil))
            try await wait { self.events.contains(Data("hidden:3".utf8)) }
            precondition(panels.isEmpty && field.window === window && field.currentEditor() == nil)
            return nil
        case .clear:
            return nil
        case .back, .escapeClosed:
            preconditionFailure("Unexpected scenario")
        }
    }

    private func run(_ scenario: Scenario) async throws {
        defer { window.close() }
        Self.requireGuest()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.window.isKeyWindow && NSApp.isActive }
        precondition(controls(host.root, NSSearchField.self).isEmpty && panels.isEmpty)
        update(scenario == .back ? "B" : "1")
        let fields = controls(host.root, NSSearchField.self)
        guard fields.count == 1, let field = fields.first else { fatalError("Missing search field") }
        try await wait { field.currentEditor() != nil }
        precondition(field.accessibilityIdentifier() == "SettingsSearch")
        precondition(field.placeholderString == "Find a setting" && editor(field).string.isEmpty)
        precondition(events.isEmpty && panels.isEmpty)
        let terminal = try await exercise(scenario, field: field)
        var expected: [String] = []
        if scenario == .pick { expected = ["edit:1", "visible:2", "edit:2", "visible:3"] }
        if [.enter, .escapeOpen, .clear].contains(scenario) { expected = ["edit:1", "visible:3"] }
        if scenario == .blur { expected = ["edit:1", "visible:3", "hidden:3"] }
        if let terminal {
            expected.append(terminal)
            try await wait { self.events.contains(Data(terminal.utf8)) }
            precondition(controls(host.root, NSSearchField.self).isEmpty && panels.isEmpty)
        }
        update("")
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(controls(host.root, NSSearchField.self).isEmpty && controls(host.root, NSButton.self).isEmpty)
        precondition(field.window == nil && field.currentEditor() == nil && panels.isEmpty)
        precondition(events == expected.map { Data($0.utf8) }, "Unexpected search callbacks")
        precondition(host.close() == nil && !host.updateSnapshot(Data("1".utf8)))
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                for scenario in Scenario.allCases { try await MacSearchHost().run(scenario) }
                print("PASS AppKit Settings search, focus, empty, highlight, submit, Escape, Back and clear")
                exit(0)
            } catch {
                exit(1)
            }
        }
        app.run()
    }
}
