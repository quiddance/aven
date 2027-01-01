import AvenCore
import Foundation

/// Inactive Profiles controls for a single Settings window. Only Frame crosses into the view.
final class DesktopProfilePresentation {
    typealias Navigation = DesktopSettingsNavigation

    /// Mint a new generation for *every* Settings profile selection, including a return.
    struct Selection: Equatable {
        let profile: UUID
        let generation: UUID
    }

    /// Bind engine observations to the selection that requested them. Omit managed,
    /// loading or unavailable actions. Pass only an approved basename or "Choose…".
    struct Engine {
        let selection: Selection
        let revision: UInt64
        let ask: Bool?
        let folder: String?
        let pages: Bool
    }

    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let workspace: Workspace
        let profile: UUID
        let accessible: Bool
    }

    enum Availability {
        case macOS(MacSnapshot, selection: Selection, engine: Engine)
        case windows(selection: Selection, engine: Engine)
    }

    enum Effect: Equatable {
        case ask(UUID, Bool)
        case chooseFolder(UUID)
        case page(UUID, DesktopProfileSettingsPage)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let ask: Bool?
        let folder: String?
        let pages: Bool?
    }

    private struct Presentation: Equatable {
        let scope: Navigation.Scope
        let selection: Selection
        let ownerRevision: UInt64
        let accessRevision: UInt64?
        let engineRevision: UInt64
        let frame: Frame

        func effect(_ suffix: Data) -> Effect? {
            let target = selection.profile
            if let ask = frame.ask, suffix.elementsEqual((ask ? "ask|0" : "ask|1").utf8) {
                return .ask(target, !ask)
            }
            if frame.folder != nil, suffix.elementsEqual("folder|choose".utf8) {
                return .chooseFolder(target)
            }
            guard frame.pages == true else { return nil }
            switch String(decoding: suffix, as: UTF8.self) {
            case "page|privacy": return .page(target, .privacy)
            case "page|cookies": return .page(target, .cookies)
            case "page|passwords": return .page(target, .passwords)
            case "page|payments": return .page(target, .payments)
            case "page|notifications": return .page(target, .notifications)
            case "page|clearData": return .page(target, .clearData)
            default: return nil
            }
        }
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
        guard revision < .max else { return nil }
        revision += 1
        guard let next = read(scope, current, admitted, availability),
            let data = try? JSONEncoder().encode(next.frame)
        else { return nil }
        active = next
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        guard let active else { return false }
        return read(active.scope, current, admitted, availability) == active
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        guard let active else { return nil }
        let prefix = "1|\(active.scope.window.uuidString)|\(session.uuidString)|\(revision)|".utf8
        guard data.starts(with: prefix) else { return nil }
        retire()
        guard data.count <= 128, read(active.scope, current, admitted, availability) == active else { return nil }
        return active.effect(data.dropFirst(prefix.count))
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.profiles)
        else { return nil }
        let style: String
        let selection: Selection
        let engine: Engine
        let ownerRevision: UInt64
        switch (host, availability) {
        case (.macOS, .macOS(let mac, let current, let facts)):
            guard mac.source == macSource, mac.scope == scope, mac.profile == current.profile, mac.accessible,
                mac.workspace.profiles.contains(where: { $0.id == current.profile })
            else { return nil }
            style = "mac"
            selection = current
            engine = facts
            ownerRevision = mac.revision
        case (.windows, .windows(let current, let facts)):
            guard let owner, !owner.visiting, owner.profileIsAccessible(current.profile) else { return nil }
            style = "windows"
            selection = current
            engine = facts
            ownerRevision = owner.revision
        default: return nil
        }
        guard selection == engine.selection, selection.profile != scope.window, selection.profile != session,
            engine.ask != nil || engine.folder != nil || engine.pages
        else {
            return nil
        }
        if let folder = engine.folder {
            guard folder.utf8.count <= 255, folder != ".", folder != "..",
                folder.unicodeScalars.contains(where: { !$0.properties.isWhitespace }),
                !folder.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
                folder.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil,
                folder.range(of: selection.profile.uuidString, options: .caseInsensitive) == nil
            else { return nil }
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: style,
            ask: engine.ask, folder: engine.folder, pages: engine.pages ? true : nil)
        return Presentation(
            scope: scope, selection: selection, ownerRevision: ownerRevision,
            accessRevision: owner?.protectedAccessRevision, engineRevision: engine.revision, frame: frame)
    }
}
