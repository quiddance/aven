import AvenCore
import Foundation

/// One inactive General pane. Apply accepted effects immediately through the original owner.
final class DesktopStartupSettings {
    typealias Navigation = DesktopSettingsNavigation

    enum Availability {
        /// Live AvenStore preference and the resolved AppStorage value.
        case macOS(restore: Bool, warn: Bool)
        /// Whether the respective pinned General preference reads succeeded.
        case windows(canRestore: Bool, canWarn: Bool)
    }

    enum Effect: Equatable {
        case macRestore(Bool), macWarn(Bool)
        case windowsRestore(Bool), windowsWarn(Bool)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let restore, warn, canRestore, canWarn: Bool
    }

    private struct Presentation: Equatable {
        let scope: Navigation.Scope
        let frame: Frame
        let access, workspaceRevision: UInt64?
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let workspaceBound: Bool
    private var active: Presentation?

    init(navigation: Navigation, owner: DesktopWorkspace? = nil) {
        self.navigation = navigation
        self.owner = owner
        workspaceBound = owner != nil
    }

    func retire() {
        active = nil
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability)
        -> Data?
    {
        retire()
        // The view consumes this revision even if the owner sends a clear.
        guard revision < .max else { return nil }
        revision += 1
        guard let next = read(scope, current, admitted, availability, revision: revision),
            let data = try? JSONEncoder().encode(next.frame)
        else { return nil }
        active = next
        return data
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        guard let active else { return nil }
        let prefix = "1|\(active.scope.window.uuidString)|\(session.uuidString)|\(revision)|".utf8
        guard data.starts(with: prefix) else { return nil }
        retire()
        guard data.count <= 128, read(active.scope, current, admitted, availability, revision: revision) == active
        else { return nil }
        let change = data.dropFirst(prefix.count)
        let frame = active.frame
        if frame.canRestore, change.elementsEqual((frame.restore ? "restore|0" : "restore|1").utf8) {
            return workspaceBound ? .windowsRestore(!frame.restore) : .macRestore(!frame.restore)
        }
        if frame.canWarn, change.elementsEqual((frame.warn ? "warn|0" : "warn|1").utf8) {
            return workspaceBound ? .windowsWarn(!frame.warn) : .macWarn(!frame.warn)
        }
        return nil
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability,
        revision: UInt64
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.general)
        else { return nil }
        let frame: Frame
        switch (host, availability) {
        case (.macOS, .macOS(let restore, let warn)) where !workspaceBound:
            frame = Frame(
                window: scope.window, session: session, revision: revision,
                restore: restore, warn: warn, canRestore: true, canWarn: true)
        case (.windows, .windows(let canRestore, let canWarn)):
            guard let owner, !owner.visiting, let workspace = owner.snapshot else { return nil }
            let preferences = workspace.preferences ?? BrowserPreferences()
            frame = Frame(
                window: scope.window, session: session, revision: revision,
                restore: canRestore && preferences.restoreSession,
                warn: QuitPreference.enabled(canWarn ? preferences.warnBeforeQuitting : nil),
                canRestore: canRestore, canWarn: canWarn)
        default:
            return nil
        }
        return Presentation(
            scope: scope, frame: frame, access: owner?.protectedAccessRevision, workspaceRevision: owner?.revision)
    }
}
