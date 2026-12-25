import Foundation

public enum ShortcutScope: Int32, CaseIterable, Sendable {
    case regular, privateWindow, glance, recentTabs

    public func accepts(_ command: BrowserCommand) -> Bool {
        guard command.isCatalogShortcut, !command.isMobileOnly else { return false }
        switch self {
        case .recentTabs:
            return [.recentTab, .previousRecentTab, .dismissFeature, .closeRecentTab].contains(command)
        case .glance:
            return [
                .glance, .newTab, .openLocation, .closeTab, .back, .forward, .reload, .forceReload, .stop,
                .copyURL, .copyExactURL, .copyMarkdown, .zoomIn, .zoomOut, .resetZoom, .printPage, .savePage,
                .developerTools, .console, .inspectElements, .dismissFeature,
                .newWindow, .privateWindow, .closeWindow, .settings, .minimize, .fullscreen, .quit,
                .undo, .redo, .cut, .copy, .paste, .pasteMatchingStyle, .selectAll,
            ].contains(command)
        case .privateWindow:
            return !command.requiresRegularWorkspace && command != .closeRecentTab
        case .regular:
            return command != .closeRecentTab
        }
    }
}

/// Resolves platform chords to shared actions; owners perform the existing command intents.
public struct ShortcutController: Sendable {
    public let platform: ShortcutPlatform
    public let scope: ShortcutScope
    public let bindings: [BrowserCommand: [ShortcutBinding]]

    public init(
        platform: ShortcutPlatform, scope: ShortcutScope = .regular,
        overrides: [String: ShortcutOverride]? = nil,
        available: (BrowserCommand) -> Bool = { _ in true }
    ) {
        self.platform = platform
        self.scope = scope
        func accepts(_ command: BrowserCommand) -> Bool { scope.accepts(command) && available(command) }
        bindings = ShortcutCatalog.resolve(
            overrides?.filter { BrowserCommand(rawValue: $0.key).map(accepts) == true },
            defaults: { accepts($0) ? $0.defaultBindings(on: platform) : [] })
    }

    public func command(matching binding: ShortcutBinding) -> BrowserCommand? {
        BrowserCommand.allCases.first { bindings[$0]?.contains(binding) == true }
    }

    /// Resolve saved layout-specific keys before conflict checks and default
    /// assignment. Keep stored keys, disabled entries and invalid data intact.
    package static func resolvingLegacyKeys(
        in saved: [String: ShortcutOverride]?, position: (String) -> String?
    ) -> [String: ShortcutOverride]? {
        saved?.mapValues { value in
            guard let binding = value.binding, binding.isValid, binding.key.first?.isASCII == false,
                let key = position(binding.key)
            else { return value }
            return ShortcutOverride(binding: ShortcutBinding(key, modifiers: binding.modifiers))
        }
    }

    public static func validate(
        _ overrides: [String: ShortcutOverride]?, platform: ShortcutPlatform,
        changing command: BrowserCommand,
        available: (BrowserCommand) -> Bool = { _ in true }
    ) throws {
        for scope in ShortcutScope.allCases where scope.accepts(command) && available(command) {
            func accepts(_ command: BrowserCommand) -> Bool { scope.accepts(command) && available(command) }
            try ShortcutCatalog.validate(
                overrides?.filter { BrowserCommand(rawValue: $0.key).map(accepts) == true }, changing: command,
                defaults: { accepts($0) ? $0.defaultBindings(on: platform) : [] })
        }
    }
}

extension Workspace {
    public func shortcutOverrides(for platform: ShortcutPlatform) -> [String: ShortcutOverride]? {
        if let platformShortcutOverrides { return platformShortcutOverrides[platform.rawValue] }
        // Unscoped settings predate platform storage; keep them on the host that upgrades them.
        return platform == .current ? shortcutOverrides : nil
    }

    public mutating func setShortcutOverrides(_ overrides: [String: ShortcutOverride]?, for platform: ShortcutPlatform)
    {
        var platforms = platformShortcutOverrides ?? [:]
        if platformShortcutOverrides == nil, let shortcutOverrides {
            platforms[ShortcutPlatform.current.rawValue] = shortcutOverrides
        }
        platforms[platform.rawValue] = overrides ?? [:]
        platformShortcutOverrides = platforms
        shortcutOverrides = nil
    }
}
