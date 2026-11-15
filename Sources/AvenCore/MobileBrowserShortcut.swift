package struct MobileBrowserShortcut: Equatable, Identifiable {
    package let command: BrowserCommand
    package let bindings: [ShortcutBinding]
    package var binding: ShortcutBinding? { bindings.first }
    package var id: BrowserCommand { command }
    package var defersToNativeKeyboard: Bool { command == .recentTab || command == .previousRecentTab }

    package static let dismissPresentation = Self(command: .dismissFeature, bindings: [.escape])
    package static let openRecentTab = Self(command: .openRecentTab, bindings: [ShortcutBinding("\r", modifiers: 0)])

    package var keys: String { bindings.isEmpty ? "Disabled" : bindings.map(Self.keys).joined(separator: " or ") }

    package static func keys(for binding: ShortcutBinding) -> String {
        let modifiers = [
            (ShortcutBinding.control, "Control"),
            (ShortcutBinding.option, "Option"),
            (ShortcutBinding.shift, "Shift"),
            (ShortcutBinding.command, "Command"),
        ].compactMap { binding.modifiers & $0.0 != 0 ? $0.1 : nil }
        let punctuation = [
            "[": "Left Bracket", "]": "Right Bracket", ",": "Comma", ".": "Period", "=": "Equals", "-": "Minus",
        ]
        return (modifiers + [punctuation[binding.key] ?? binding.key.uppercased()]).joined(separator: " + ")
    }

    package enum Modifiers: String, CaseIterable, Identifiable {
        case shiftCommand = "Shift + Command"
        case optionShiftCommand = "Option + Shift + Command"

        package var id: Self { self }

        package var flags: UInt {
            let flags = ShortcutBinding.command | ShortcutBinding.shift
            return self == .optionShiftCommand ? flags | ShortcutBinding.option : flags
        }

        package var keys: [String] {
            // Keep native editing, window and session chords, plus the existing Mac-only Aven defaults.
            let reserved = self == .shiftCommand ? "chjklnqrsvwz" : "cv"
            return "abcdefghijklmnopqrstuvwxyz".map(String.init).filter {
                !reserved.contains($0) && !fixedBindings.contains(ShortcutBinding($0, modifiers: flags))
            }
        }
    }

    package static func canCustomize(_ command: BrowserCommand) -> Bool {
        guard defaultsByCommand[command] != nil else { return false }
        switch command {
        case .closeTab, .settings, .stop, .find, .findNext, .findPrevious:
            return false
        default:
            return true
        }
    }

    package static let defaults: [Self] = {
        let command = ShortcutBinding.command
        let shift = ShortcutBinding.shift
        let option = ShortcutBinding.option
        var keys: [(BrowserCommand, String, UInt)] = [
            (.newTab, "t", command),
            (.openLocation, "l", command),
            (.closeTab, "w", command),
            (.newFolder, "f", command | shift | option),
            (.pinTab, "d", command),
            (.moveTabUp, "k", command | shift | option),
            (.moveTabDown, "j", command | shift | option),
            (.addSplit, "=", ShortcutBinding.control | shift),
            (.closeSplit, "-", ShortcutBinding.control | shift),
            (.reopenTab, "t", command | shift),
            (.nextTab, "]", command | shift),
            (.previousTab, "[", command | shift),
            (.recentTab, "u", command | shift),
            (.previousRecentTab, "u", command | shift | option),
            (.lastTab, "9", command),
            (.nextSpace, "]", command | option),
            (.previousSpace, "[", command | option),
            (.back, "[", command),
            (.forward, "]", command),
            (.reload, "r", command),
            (.stop, ".", command),
            (.find, "f", command),
            (.findNext, "g", command),
            (.findPrevious, "g", command | shift),
            (.sidebar, "s", command),
            (.focusBrowserToolbar, "e", command | option),
            (.settings, ",", command),
            (.history, "y", command),
            (.glance, "n", command | option),
            (.downloads, "j", command | shift),
            (.zoomIn, "=", command),
            (.zoomOut, "-", command),
            (.resetZoom, "0", command),
        ]
        keys += BrowserCommand.numberedTabs.enumerated().map { ($0.element, String($0.offset + 1), command) }
        // Option-number is printable text on hardware keyboards.
        keys += BrowserCommand.numberedSpaces.enumerated().map { ($0.element, String($0.offset + 1), command | option) }
        return keys.map { action, key, flags in
            let binding = ShortcutBinding(key, modifiers: flags)
            let bindings = action == .zoomIn ? [binding, ShortcutBinding("+", modifiers: command)] : [binding]
            return Self(command: action, bindings: bindings)
        }
    }()

    private static let defaultsByCommand = Dictionary(
        uniqueKeysWithValues: defaults.map { ($0.command, $0.bindings) })

    private static let fixedBindings = Set(defaults.filter { !canCustomize($0.command) }.flatMap(\.bindings))

    package static func resolve(_ overrides: [String: ShortcutOverride]?) -> [Self] {
        let effective = ShortcutCatalog.resolve(mobileOverrides(overrides), defaults: defaultBindings)
        return defaults.map { Self(command: $0.command, bindings: effective[$0.command] ?? []) }
    }

    package static func updating(
        _ overrides: [String: ShortcutOverride]?, command: BrowserCommand, override value: ShortcutOverride?
    ) throws -> [String: ShortcutOverride]? {
        guard canCustomize(command), value?.binding.map({ supports($0, for: command) }) != false else {
            throw ShortcutError.invalidBinding
        }
        var updated = overrides ?? [:]
        updated[command.rawValue] = value
        try ShortcutCatalog.validate(mobileOverrides(updated), changing: command, defaults: defaultBindings)
        return updated.isEmpty ? nil : updated
    }

    private static func defaultBindings(_ command: BrowserCommand) -> [ShortcutBinding] {
        defaultsByCommand[command] ?? []
    }

    private static func supports(_ binding: ShortcutBinding, for command: BrowserCommand) -> Bool {
        binding.isValid && !fixedBindings.contains(binding)
            && (defaultBindings(command).contains(binding)
                || Modifiers.allCases.contains { $0.flags == binding.modifiers && $0.keys.contains(binding.key) })
    }

    private static func mobileOverrides(_ overrides: [String: ShortcutOverride]?) -> [String: ShortcutOverride] {
        (overrides ?? [:]).filter { key, value in
            guard let command = BrowserCommand(rawValue: key), canCustomize(command) else { return false }
            return value.binding.map { supports($0, for: command) } ?? true
        }
    }
}
