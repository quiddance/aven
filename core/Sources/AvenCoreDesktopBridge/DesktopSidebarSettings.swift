import AvenCore
import Foundation

/// One inactive General pane. Apply accepted effects immediately through the original owner.
final class DesktopSidebarSettings {
    typealias Navigation = DesktopSettingsNavigation

    /// The live store supplies this evidence at presentation and again on dispatch.
    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let position: SidebarPosition
        let fullURL: Bool
    }

    enum Availability {
        case macOS(MacSnapshot)
        case windows(canPosition: Bool, canFullURL: Bool)
    }

    enum Effect: Equatable {
        case position(SidebarPosition)
        case fullURL(Bool)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let position: SidebarPosition?
        let fullURL: Bool?
    }

    private struct Presentation: Equatable {
        let scope: Navigation.Scope
        let frame: Frame
        let access: UInt64?
        let sourceRevision: UInt64
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?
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

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        guard let active else { return false }
        return read(active.scope, current, admitted, availability, revision: revision) == active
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
        if let position = frame.position {
            let next: SidebarPosition = position == .left ? .right : .left
            if change.elementsEqual("position|\(next.rawValue)".utf8) { return .position(next) }
        }
        if let fullURL = frame.fullURL, change.elementsEqual((fullURL ? "fullURL|0" : "fullURL|1").utf8) {
            return .fullURL(!fullURL)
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
        let sourceRevision: UInt64
        switch (host, availability) {
        case (.macOS, .macOS(let mac)):
            guard mac.source == macSource, mac.scope == scope else { return nil }
            sourceRevision = mac.revision
            frame = Frame(
                window: scope.window, session: session, revision: revision,
                position: mac.position, fullURL: mac.fullURL)
        case (.windows, .windows(let canPosition, let canFullURL)):
            guard canPosition || canFullURL, let owner, !owner.visiting, let workspace = owner.snapshot
            else { return nil }
            sourceRevision = owner.revision
            frame = Frame(
                window: scope.window, session: session, revision: revision,
                position: canPosition ? (workspace.sidebarPosition ?? .left) : nil,
                fullURL: canFullURL ? (workspace.preferences ?? BrowserPreferences()).showFullURL : nil)
        default:
            return nil
        }
        return Presentation(
            scope: scope, frame: frame, access: owner?.protectedAccessRevision, sourceRevision: sourceRevision)
    }
}
