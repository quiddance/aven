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
        let query: Data
        let space, profile: UUID
        let tab: UUID?
        let available: Set<BrowserCommand>?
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
    private(set) var resetConfirmation: DesktopShortcutReset?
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

    func retire() {
        resetConfirmation?.retire()
        resetConfirmation = nil
        delivery.retire()
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil
    ) -> Data? {
        retire()
        guard let data = delivery.present({ read(scope, current, admitted, query, mac) }), data.count <= 1 << 20 else {
            retire()
            return nil
        }
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil) -> Bool {
        checked(current, admitted, query, mac) != nil
    }

    func resolve(
        _ data: Data, current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil
    ) -> Effect? {
        guard let latest = checked(current, admitted, query, mac) else { return nil }
        let effect = delivery.resolve(data, read: { _ in latest }) { $0.effect($1) }
        if effect == .resetAll {
            resetConfirmation = DesktopShortcutReset(style: latest.frame.style) {
                [weak self] host, allowed, text, sample in
                self?.read(latest.scope, host, allowed, text, sample) == latest
            }
        }
        return effect
    }

    private func checked(_ host: Navigation.Host, _ admitted: Bool, _ query: String, _ mac: Mac?) -> Presentation? {
        // A late shortcut event can be the first observation of access loss
        // while the consumed frame is waiting for its confirmation.
        if let resetConfirmation {
            if !resetConfirmation.isCurrent(current: host, admitted: admitted, query: query, mac: mac) { retire() }
            return nil
        }
        var latest: Presentation?
        let matches = delivery.isCurrent { scope in
            latest = read(scope, host, admitted, query, mac)
            return latest
        }
        guard matches else {
            retire()
            return nil
        }
        return latest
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
        let bindings: [BrowserCommand: [ShortcutBinding]]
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
            bindings = desktopWindowsCatalogBindings(workspace.shortcutOverrides(for: .windows))
            available = desktopWindowsShortcutImplemented
            display = desktopShortcutDisplay
        default: return nil
        }

        guard let space = workspace.spaces.first(where: { $0.id == workspace.selectedSpaceID }) else { return nil }
        let profile = space.selectedTabID.flatMap { workspace.profile(forTab: $0) } ?? space.profileID
        guard workspace.profiles.contains(where: { $0.id == profile }), owner?.profileIsAccessible(profile) != false
        else { return nil }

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
            scope: scope, frame: frame, query: Data(query.utf8), space: space.id, profile: profile,
            tab: space.selectedTabID, available: mac?.available, sourceRevision: sourceRevision, access: access,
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

/// A single proposal to remove this platform's overrides. The original
/// shortcuts owner must remain alive and still describe the entire catalog.
final class DesktopShortcutReset {
    typealias Navigation = DesktopSettingsNavigation
    typealias Mac = DesktopShortcutPresentation.Mac
    enum Effect: Equatable { case cancel, resetAll }

    fileprivate typealias Check = (Navigation.Host, Bool, String, Mac?) -> Bool
    private let confirmation = DesktopRemovalConfirmation<Check>()
    private var pending: Check?
    private let style: String
    var session: UUID { confirmation.session }

    fileprivate init(style: String, check: @escaping Check) {
        self.style = style
        pending = check
    }

    func retire() {
        pending = nil
        confirmation.retire()
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil) -> Bool {
        guard let check = pending ?? confirmation.active, check(current, admitted, query, mac) else {
            retire()
            return false
        }
        return true
    }

    func present(current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil) -> Data? {
        guard isCurrent(current: current, admitted: admitted, query: query, mac: mac) else { return nil }
        defer { pending = nil }
        return confirmation.present {
            guard let pending else { return nil }
            return (pending, style, "")
        }
    }

    func resolve(_ bytes: Data, current: Navigation.Host, admitted: Bool, query: String, mac: Mac? = nil) -> Effect? {
        guard confirmation.active != nil else {
            retire()
            return nil
        }
        guard isCurrent(current: current, admitted: admitted, query: query, mac: mac),
            let reply = confirmation.resolve(bytes)
        else { return nil }
        return reply == .cancel ? .cancel : .resetAll
    }
}
