import AvenCore
import Foundation

#if os(Windows)
    import WinSDK
#endif

// Only implemented Windows actions appear in Settings or claim a chord.
func desktopWindowsShortcutImplemented(_ command: BrowserCommand) -> Bool {
    guard command.isCatalogShortcut, !command.isMobileOnly else { return false }
    return ![
        BrowserCommand.newDocument, .copyExactURL, .hideOthers, .hideApp,
    ].contains(command)
}

// Windows retains the persisted Mac modifier encoding; the command bit means
// the Windows key at this platform boundary, never an implicit Control alias.
enum DesktopShortcutScope: Int32, CaseIterable {
    case regular, privateWindow, glance, recentTabs

    func accepts(_ command: BrowserCommand) -> Bool {
        guard desktopWindowsShortcutImplemented(command), ShortcutScope(rawValue: rawValue)!.accepts(command) else {
            return false
        }
        if command == .clearArchive || command == .developerMode || command == .viewSource { return self == .regular }
        // An unavailable native route must not consume a page or editor chord.
        switch self {
        case .regular, .recentTabs: return true
        case .glance: return ![.copyURL, .copyMarkdown, .newWindow, .privateWindow, .settings].contains(command)
        case .privateWindow:
            return ![
                BrowserCommand.newWindow, .openFile, .sharePage, .settings, .glance, .reopenTab, .clearTabs,
                .duplicateTab, .history, .archive,
            ].contains(command)
        }
    }
}

func desktopWindowsShortcutDefaults(_ command: BrowserCommand) -> [ShortcutBinding] {
    command.defaultBindings(on: .windows)
}

// Older recorders stored the localized character instead of the Windows
// virtual key. Match the unmodified key on an enabled non-Latin layout.
private func windowsLegacyKey(_ key: String) -> String? {
    #if os(Windows)
        guard let unit = key.utf16.first, unit < 0xF700 else { return nil }
        let count = GetKeyboardLayoutList(0, nil)
        guard count > 0 else { return nil }
        var layouts = [HKL?](repeating: nil, count: Int(count))
        let read = GetKeyboardLayoutList(count, &layouts)
        for layout in layouts.prefix(max(0, Int(read))) where VkKeyScanExW(97, layout) == -1 {
            let code = VkKeyScanExW(unit, layout)
            switch code {
            case 65...90: return String(UnicodeScalar(UInt8(code + 32)))
            case 48...57: return String(UnicodeScalar(UInt8(code)))
            default:
                let punctuation: [Int16: String] = [
                    186: ";", 187: "=", 188: ",", 189: "-", 190: ".", 191: "/", 192: "\u{60}",
                    219: "[", 220: "\\", 221: "]", 222: "'",
                ]
                if let key = punctuation[code] { return key }
            }
        }
    #endif
    return nil
}

func desktopWindowsShortcutController(
    _ overrides: [String: ShortcutOverride]?, scope: DesktopShortcutScope
) -> ShortcutController {
    ShortcutController(
        platform: .windows, scope: ShortcutScope(rawValue: scope.rawValue)!,
        overrides: ShortcutController.resolvingLegacyKeys(in: overrides, position: windowsLegacyKey),
        available: scope.accepts
    )
}

func desktopWindowsCatalogBindings(_ overrides: [String: ShortcutOverride]?) -> [BrowserCommand: [ShortcutBinding]] {
    var bindings = desktopWindowsShortcuts(overrides, scope: .regular)
    bindings[.closeRecentTab] = desktopWindowsShortcuts(overrides, scope: .recentTabs)[.closeRecentTab]
    return bindings
}

func desktopWindowsShortcuts(
    _ overrides: [String: ShortcutOverride]?, scope: DesktopShortcutScope
) -> [BrowserCommand: [ShortcutBinding]] {
    desktopWindowsShortcutController(overrides, scope: scope).bindings
}

private func desktopShortcutToken(_ overrides: [String: ShortcutOverride]?) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return String(decoding: try encoder.encode(overrides ?? [:]), as: UTF8.self)
}

func desktopShortcutDisplay(_ binding: ShortcutBinding) -> String {
    desktopShortcutText(binding) { $0.uppercased() }
}

/// The Windows window host uses ToUpperASCII for unnamed shortcut keys.
/// Valid bindings contain one UTF-16 unit, including unmapped legacy keys.
func desktopWindowsHintDisplay(_ binding: ShortcutBinding) -> String {
    desktopShortcutText(binding) { $0.utf8.count == 1 ? $0.uppercased() : $0 }
}

private func desktopShortcutText(_ binding: ShortcutBinding, fallback: (String) -> String) -> String {
    let names = [
        "\r": "Enter", "\u{8}": "Backspace", "\u{F72E}": "Print Screen",
        "\t": "Tab", "\u{1B}": "Esc", " ": "Space", "\u{F700}": "Up", "\u{F701}": "Down",
        "\u{F702}": "Left", "\u{F703}": "Right", "\u{F727}": "Insert", "\u{F728}": "Delete",
        "\u{F729}": "Home", "\u{F72B}": "End", "\u{F72C}": "Page Up", "\u{F72D}": "Page Down",
    ]
    let scalar = binding.key.unicodeScalars.first?.value ?? 0
    let key =
        names[binding.key]
        ?? ((0xF704...0xF71B).contains(scalar) ? "F\(scalar - 0xF704 + 1)" : fallback(binding.key))
    let flags = [(UInt(1 << 18), "Ctrl"), (UInt(1 << 19), "Alt"), (UInt(1 << 17), "Shift"), (UInt(1 << 20), "Win")]
    return (flags.compactMap { binding.modifiers & $0.0 == 0 ? nil : $0.1 } + [key]).joined(separator: "+")
}

private struct DesktopShortcutCatalog: Encodable {
    struct Binding: Encodable { let key: String; let modifiers: UInt; let display: String }
    struct Row: Encodable {
        let id: String
        let title: String
        let category: String
        let customized: Bool
        let available: Bool
        let explanation: String
        let bindings: [Binding]
    }
    let token: String
    let customized: Bool
    let rows: [Row]
}

@c(aven_core_workspace_shortcut_catalog)
public func desktopShortcutCatalog(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ query: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let query = query.map({ String(validatingCString: $0) }) ?? "" else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let workspace: Workspace?
    if let child {
        guard let registered = owner.regularWindow(for: child) else { return nil }
        workspace = owner.regularWindowSnapshot(registered.id)
    } else {
        workspace = owner.snapshot
    }
    guard let workspace else { return nil }
    let bindings = desktopWindowsCatalogBindings(workspace.shortcutOverrides(for: .windows))
    func title(_ command: BrowserCommand) -> String { workspace.shortcutTitle(command, on: .windows) }
    let commands = workspace.matchingShortcuts(query, on: .windows, bindings: bindings, display: desktopShortcutDisplay)
        .filter(desktopWindowsShortcutImplemented)
    let rows = ShortcutCategory.allCases.flatMap { category in
        commands.filter { ShortcutCategory($0) == category }.sorted {
            title($0).localizedStandardCompare(title($1)) == .orderedAscending
        }.map { command in
            DesktopShortcutCatalog.Row(
                id: command.rawValue, title: title(command), category: category.rawValue,
                customized: workspace.shortcutOverrides(for: .windows)?[command.rawValue] != nil,
                available: desktopWindowsShortcutImplemented(command),
                explanation: command == .hideOthers
                    ? "Hide Others is available only on macOS."
                    : desktopWindowsShortcutImplemented(command)
                        ? "" : "This action is not available in this Windows build yet.",
                bindings: (bindings[command] ?? []).map {
                    .init(key: $0.key, modifiers: $0.modifiers, display: desktopShortcutDisplay($0))
                })
        }
    }
    guard let token = try? desktopShortcutToken(workspace.shortcutOverrides(for: .windows)),
        let data = try? JSONEncoder().encode(
            DesktopShortcutCatalog(
                token: token, customized: workspace.shortcutOverrides(for: .windows)?.isEmpty == false, rows: rows))
    else { return nil }
    return copyString(String(decoding: data, as: UTF8.self))
}

@c(aven_core_workspace_set_shortcut)
public func setDesktopShortcut(
    _ handle: UnsafeMutableRawPointer?, _ token: UnsafePointer<CChar>?, _ action: Int32,
    _ command: UnsafePointer<CChar>?, _ key: UnsafePointer<CChar>?, _ modifiers: UInt64,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let handle, let token = token.flatMap({ String(validatingCString: $0) }), (0...3).contains(action),
            let command = command.flatMap({ String(validatingCString: $0) }),
            let key = key.flatMap({ String(validatingCString: $0) }),
            modifiers & ~UInt64(ShortcutBinding.supportedModifiers) == 0,
            action == 0 || (key.isEmpty && modifiers == 0),
            action == 3 ? command.isEmpty && key.isEmpty && modifiers == 0 : BrowserCommand(rawValue: command) != nil
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try owner.mutate { workspace in
            guard try desktopShortcutToken(workspace.shortcutOverrides(for: .windows)) == token else {
                throw WorkspaceStatus.invalid
            }
            if action == 3 { workspace.setShortcutOverrides(nil, for: .windows); return }
            guard let command = BrowserCommand(rawValue: command), desktopWindowsShortcutImplemented(command) else {
                throw WorkspaceStatus.unsupported
            }
            var overrides = workspace.shortcutOverrides(for: .windows) ?? [:]
            if action == 2 {
                overrides.removeValue(forKey: command.rawValue)
            } else {
                overrides[command.rawValue] = ShortcutOverride(
                    binding: action == 1 ? nil : .init(key, modifiers: UInt(modifiers)))
            }
            try ShortcutController.validate(
                ShortcutController.resolvingLegacyKeys(in: overrides, position: windowsLegacyKey),
                platform: .windows, changing: command, available: desktopWindowsShortcutImplemented)
            workspace.setShortcutOverrides(overrides.isEmpty ? nil : overrides, for: .windows)
        }
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch ShortcutError.conflict(let owner) {
        error?.pointee = copyString(
            "That shortcut is already assigned to “\(owner.title)”. Change or disable that binding first.")
        return WorkspaceStatus.invalid.rawValue
    } catch ShortcutError.invalidBinding {
        error?.pointee = copyString("Use a key with Ctrl, Alt or Win, or a function key. Escape cancels recording.")
        return WorkspaceStatus.invalid.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

public typealias DesktopShortcutBindingVisitor =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UInt64) -> Void

@c(aven_core_workspace_visit_shortcuts)
public func visitDesktopShortcuts(
    _ handle: UnsafeMutableRawPointer?, _ scope: Int32, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopShortcutBindingVisitor?
) -> Int32 {
    guard let handle, (0...7).contains(scope),
        let parsedScope = DesktopShortcutScope(rawValue: scope % 4), let visitor,
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot
    else { return WorkspaceStatus.invalid.rawValue }
    let bindings = desktopWindowsShortcuts(
        scope < 4 ? workspace.shortcutOverrides(for: .windows) : nil, scope: parsedScope)
    for command in BrowserCommand.allCases {
        for binding in bindings[command] ?? [] {
            command.rawValue.withCString { command in
                binding.key.withCString { visitor(context, command, $0, UInt64(binding.modifiers)) }
            }
        }
    }
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_normalize_shortcut)
public func normalizeDesktopShortcut(
    _ key: UnsafePointer<CChar>?, _ modifiers: UInt64, _ normalizedModifiers: UnsafeMutablePointer<UInt64>?
) -> UnsafeMutablePointer<CChar>? {
    guard let key = key.flatMap({ String(validatingCString: $0) }), let normalizedModifiers,
        modifiers & ~UInt64(ShortcutBinding.supportedModifiers) == 0
    else { return nil }
    let binding = ShortcutBinding(key, modifiers: UInt(modifiers))
    guard binding.isValid else { return nil }
    normalizedModifiers.pointee = UInt64(binding.modifiers)
    return copyString(binding.key)
}
