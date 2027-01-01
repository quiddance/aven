import AvenCore
import Foundation

/// Inactive Settings projection. The native owner records keys, confirms resets
/// and applies edits only after its normal conflict and availability checks.
final class DesktopShortcutPresentation {
    typealias Navigation = DesktopSettingsNavigation

    /// One observation from the Mac keyboard layout and presentation workspace.
    /// Rotate revision on source, access, layout or shortcut changes.
    struct Mac {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let workspace: Workspace
        let bindings: [BrowserCommand: [ShortcutBinding]]
        let available: Set<BrowserCommand>
        let display: [ShortcutBinding: String]
    }

    enum Effect: Equatable {
        case record(BrowserCommand)
        case reset(BrowserCommand)
        case disable(BrowserCommand)
        case resetAll
    }

    private struct Row: Encodable, Equatable {
        let category, title, binding, detail: String
        let customized: Bool
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let customized: Bool
        let rows: [Row]
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        let frame: Frame
        let query: String
        let sourceRevision: UInt64
        let access: UInt64?
        let overrides: [String: ShortcutOverride]?
        let commands: [BrowserCommand]
        let bindings: [BrowserCommand: [ShortcutBinding]]

        func effect(_ bytes: Data) -> Effect? {
            guard let action = String(data: bytes, encoding: .ascii) else { return nil }
            if action == "resetAll|confirm" { return frame.customized ? .resetAll : nil }
            let fields = action.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 2, let index = Int(fields[1]), String(index) == fields[1],
                commands.indices.contains(index)
            else { return nil }
            let command = commands[index]
            switch fields[0] {
            case "record": return .record(command)
            case "reset" where frame.rows[index].customized: return .reset(command)
            case "disable": return .disable(command)
            default: return nil
            }
        }
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.owner = owner
        macSource = nil
    }

    init(navigation: Navigation, macSource: UUID) {
        self.navigation = navigation
        self.macSource = macSource
    }

    func retire() { delivery.retire() }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil
    ) -> Data? {
        guard let data = delivery.present({ read(scope, current, admitted, query, mac) }), data.count <= 1 << 20 else {
            retire()
            return nil
        }
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil) -> Bool {
        delivery.isCurrent { read($0, current, admitted, query, mac) }
    }

    func resolve(
        _ data: Data, current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil
    ) -> Effect? {
        delivery.resolve(data, read: { read($0, current, admitted, query, mac) }) { $0.effect($1) }
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ query: String, _ mac: Mac?
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.shortcuts),
            query.utf8.count <= 1 << 20, !query.utf8.contains(0)
        else { return nil }
        let platform: ShortcutPlatform
        var workspace: Workspace
        let sourceRevision: UInt64
        let access: UInt64?
        var bindings: [BrowserCommand: [ShortcutBinding]]
        let available: (BrowserCommand) -> Bool
        let display: (ShortcutBinding) -> String
        switch (host, mac) {
        case (.macOS(_, _, _, true), let mac?):
            guard mac.scope == scope, mac.source == macSource else { return nil }
            platform = .macOS
            workspace = mac.workspace
            sourceRevision = mac.revision
            access = nil
            bindings = mac.bindings
            available = mac.available.contains
            display = { mac.display[$0] ?? "" }
        case (.windows, nil):
            guard let owner, !owner.visiting, let snapshot = owner.snapshot,
                owner.spaceIsAccessible(snapshot.selectedSpaceID)
            else { return nil }
            platform = .windows
            workspace = snapshot
            sourceRevision = owner.revision
            access = owner.protectedAccessRevision
            let overrides = workspace.shortcutOverrides(for: .windows)
            bindings = desktopWindowsShortcuts(overrides, scope: .regular)
            bindings[.closeRecentTab] = desktopWindowsShortcuts(overrides, scope: .recentTabs)[.closeRecentTab]
            available = desktopWindowsShortcutImplemented
            display = desktopShortcutDisplay
        default: return nil
        }

        // Preserve numbered positions. The protected name must not participate
        // in matching, even when another Space in the same workspace is open.
        var hidden = Set<BrowserCommand>()
        for (index, command) in BrowserCommand.numberedSpaces.enumerated()
        where workspace.spaces.indices.contains(index) && workspace.spaces[index].protection != nil {
            workspace.spaces[index].name = ""
            hidden.insert(command)
        }
        let search = platform == .macOS ? query.trimmingCharacters(in: .whitespacesAndNewlines) : query
        let matches = workspace.matchingShortcuts(search, on: platform, bindings: bindings, display: display)
            .filter { available($0) && !hidden.contains($0) }
        guard matches.count <= 512 else { return nil }
        func title(_ command: BrowserCommand) -> String { workspace.shortcutTitle(command, on: platform) }
        let groups = Dictionary(grouping: matches, by: ShortcutCategory.init)
        let commands = ShortcutCategory.allCases.flatMap { category in
            (groups[category] ?? []).sorted {
                platform == .macOS
                    ? title($0) < title($1) : title($0).localizedStandardCompare(title($1)) == .orderedAscending
            }
        }
        let overrides = workspace.shortcutOverrides(for: platform)
        var rows: [Row] = []
        for command in commands {
            let labels = (bindings[command] ?? []).map(display)
            guard Self.valid(title(command)), labels.allSatisfy(Self.valid) else { return nil }
            rows.append(
                Row(
                    category: ShortcutCategory(command).rawValue, title: title(command),
                    binding: labels.joined(separator: " / "), detail: Self.detail(command, platform),
                    customized: overrides?[command.rawValue] != nil))
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: platform == .macOS ? "mac" : "windows",
            customized: overrides?.isEmpty == false, rows: rows)
        return Presentation(
            scope: scope, frame: frame, query: query, sourceRevision: sourceRevision, access: access,
            overrides: overrides, commands: commands, bindings: bindings)
    }

    private static func valid(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    }

    private static func detail(_ command: BrowserCommand, _ platform: ShortcutPlatform) -> String {
        guard platform == .macOS else { return "" }
        switch command {
        case .closeTab: return "Closes the window after the last open tab."
        case .dismissFeature: return "Dismisses the active panel or cancels Glance address editing."
        default: return ""
        }
    }
}
