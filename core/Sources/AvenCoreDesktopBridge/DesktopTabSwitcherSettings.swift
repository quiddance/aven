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

    private struct Presentation {
        let scope: Navigation.Scope
        let access: UInt64
        let revision: UInt64
        let expected: Preferences
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private var active: Presentation?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.owner = owner
    }

    func retire() {
        active = nil
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool) -> Data? {
        retire()
        guard revision < .max, navigation.accepts(scope, current: current, admitted: admitted),
            navigation.snapshot.pane == .section(.general), let owner, !owner.visiting,
            let workspace = owner.snapshot
        else { return nil }
        revision += 1
        let value = workspace.preferences?.tabSwitcher ?? Preferences()
        let frame = Frame(
            window: scope.window, session: session, revision: revision,
            layout: value.layout, count: value.count, scope: value.scope)
        guard let data = try? JSONEncoder().encode(frame) else { return nil }
        active = Presentation(
            scope: scope, access: owner.protectedAccessRevision, revision: owner.revision, expected: value)
        return data
    }

    /// Consume an addressed revision before entering the workspace transaction.
    /// On denial or error, retire the controls or refresh them from a fresh snapshot.
    func apply(_ data: Data, current: Navigation.Host, admitted: Bool) throws -> Bool {
        guard let active else { return false }
        let prefix = "1|\(active.scope.window.uuidString)|\(session.uuidString)|\(revision)|".utf8
        guard data.starts(with: prefix) else { return false }
        retire()
        guard data.count <= 128, navigation.accepts(active.scope, current: current, admitted: admitted),
            navigation.snapshot.pane == .section(.general), let owner, !owner.visiting,
            owner.protectedAccessRevision == active.access, owner.revision == active.revision,
            let change = String(data: data.dropFirst(prefix.count), encoding: .utf8)
        else { return false }

        var next = active.expected
        let fields = change.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 2 else { return false }
        let value = String(fields[1])
        switch fields[0] {
        case "layout":
            guard let layout = Preferences.Layout(rawValue: value) else { return false }
            next.layout = layout
        case "count":
            guard let count = Preferences.Count.allCases.first(where: { String($0.rawValue) == value })
            else { return false }
            next.count = count
        case "scope":
            guard let scope = Preferences.Scope(rawValue: value) else { return false }
            next.scope = scope
        default:
            return false
        }
        guard next != active.expected else { return false }
        return try owner.mutate { workspace in
            guard (workspace.preferences?.tabSwitcher ?? Preferences()) == active.expected,
                workspace.updateBrowserPreferences({ $0.tabSwitcher = next }) != nil
            else { throw WorkspaceStatus.invalid }
            return true
        }
    }
}
