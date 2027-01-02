import AvenCore
import Foundation

/// One inactive General pane binding. The host admits only an owned regular Settings window.
final class DesktopTabSwitcherSettings {
    typealias Navigation = DesktopSettingsNavigation
    private typealias Preferences = TabSwitcherPreferences

    private struct Frame: Encodable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let layout: Preferences.Layout
        let count: Preferences.Count
        let scope: Preferences.Scope
    }

    /// Fresh evidence supplied by the live Mac owner. Never serialized.
    struct MacSnapshot: Equatable {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let value: TabSwitcherPreferences
    }

    private struct Presentation: Equatable {
        let scope: Navigation.Scope
        let access: UInt64?
        let revision: UInt64
        let expected: Preferences
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private let macSource: UUID?
    private weak var owner: DesktopWorkspace?
    private var active: Presentation?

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
        active = nil
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ mac: MacSnapshot?
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.general)
        else { return nil }
        switch host {
        case .macOS:
            guard let mac, mac.source == macSource, mac.scope == scope else { return nil }
            return Presentation(scope: scope, access: nil, revision: mac.revision, expected: mac.value)
        case .windows:
            guard mac == nil, let owner, !owner.visiting, let workspace = owner.snapshot else { return nil }
            return Presentation(
                scope: scope, access: owner.protectedAccessRevision, revision: owner.revision,
                expected: workspace.preferences?.tabSwitcher ?? Preferences())
        }
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, mac: MacSnapshot? = nil
    ) -> Data? {
        retire()
        // The view consumes this revision even if the owner sends a clear.
        guard revision < .max else { return nil }
        revision += 1
        guard let state = read(scope, current, admitted, mac) else { return nil }
        let value = state.expected
        let frame = Frame(
            window: scope.window, session: session, revision: revision,
            layout: value.layout, count: value.count, scope: value.scope)
        guard let data = try? JSONEncoder().encode(frame) else { return nil }
        active = state
        return data
    }

    /// Consume an addressed revision before resolving either owner's change.
    private func resolve(
        _ data: Data, _ host: Navigation.Host, _ admitted: Bool, _ mac: MacSnapshot?
    ) -> Preferences? {
        guard let active else { return nil }
        let prefix = "1|\(active.scope.window.uuidString)|\(session.uuidString)|\(revision)|".utf8
        guard data.starts(with: prefix) else { return nil }
        retire()
        guard data.count <= 128, read(active.scope, host, admitted, mac) == active,
            let change = String(data: data.dropFirst(prefix.count), encoding: .utf8)
        else { return nil }

        var next = active.expected
        let fields = change.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 2 else { return nil }
        let value = String(fields[1])
        switch fields[0] {
        case "layout":
            guard let layout = Preferences.Layout(rawValue: value) else { return nil }
            next.layout = layout
        case "count":
            guard let count = Preferences.Count.allCases.first(where: { String($0.rawValue) == value })
            else { return nil }
            next.count = count
        case "scope":
            guard let scope = Preferences.Scope(rawValue: value) else { return nil }
            next.scope = scope
        default:
            return nil
        }
        return next != active.expected ? next : nil
    }

    /// Apply only to the same live store, synchronously, without yielding.
    func resolveMac(
        _ data: Data, current: Navigation.Host, admitted: Bool, mac: MacSnapshot
    ) -> TabSwitcherPreferences? {
        resolve(data, current, admitted, mac)
    }

    func apply(_ data: Data, current: Navigation.Host, admitted: Bool) throws -> Bool {
        guard let active, let next = resolve(data, current, admitted, nil), let owner else { return false }
        return try owner.mutate { workspace in
            guard (workspace.preferences?.tabSwitcher ?? Preferences()) == active.expected,
                workspace.updateBrowserPreferences({ $0.tabSwitcher = next }) != nil
            else { throw WorkspaceStatus.invalid }
            return true
        }
    }
}
