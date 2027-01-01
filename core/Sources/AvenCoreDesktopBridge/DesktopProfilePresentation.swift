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

    /// Keep the key stable for one provider identity. The host retains its keyword
    /// and URL and supplies only a reviewed display name, never a keyword fallback.
    struct Provider {
        let key: UUID
        let name: String
    }

    struct Search {
        // Search and download observations arrive independently, even for the same profile.
        let selection: Selection
        let revision: UInt64
        /// Include only the current engine and permitted alternatives. An empty
        /// list with no selection omits the chooser independently of other actions.
        let providers: [Provider]
        let selected: UUID?
        let suggestions: Bool?
        let manage: Bool
    }

    /// Bind engine observations to the selection that requested them. Omit managed,
    /// loading or unavailable actions. Pass only an approved basename or "Choose…".
    struct Engine {
        let selection: Selection
        let revision: UInt64
        let ask: Bool?
        let folder: String?
        let pages: Bool
        let search: Search?

        init(
            selection: Selection, revision: UInt64, ask: Bool?, folder: String?, pages: Bool,
            search: Search? = nil
        ) {
            self.selection = selection
            self.revision = revision
            self.ask = ask
            self.folder = folder
            self.pages = pages
            self.search = search
        }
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

    /// Keep the observed selection and revision through dispatch and any picker completion.
    struct Target: Equatable {
        let selection: Selection
        let engineRevision: UInt64
    }

    enum Effect: Equatable {
        case engine(Target, UUID)
        case suggestions(Target, Bool)
        case ask(Target, Bool)
        case chooseFolder(Target)
        case page(Target, DesktopProfileSettingsPage)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let ask: Bool?
        let folder: String?
        let pages: Bool?
        let engines: [String]?
        let selected: Int?
        let suggestions: Bool?
        let manage: Bool?
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        let selection: Selection
        let ownerRevision: UInt64
        let accessRevision: UInt64?
        let engineRevision: UInt64
        let searchRevision: UInt64?
        let providerKeys: [UUID]
        let frame: Frame

        func effect(_ suffix: Data) -> Effect? {
            let target = Target(selection: selection, engineRevision: engineRevision)
            if let searchRevision {
                let search = Target(selection: selection, engineRevision: searchRevision)
                let prefix = "engine|".utf8
                if suffix.starts(with: prefix) {
                    let value = suffix.dropFirst(prefix.count)
                    guard let index = Int(String(decoding: value, as: UTF8.self)),
                        value.elementsEqual(String(index).utf8), providerKeys.indices.contains(index),
                        index != frame.selected
                    else { return nil }
                    return .engine(search, providerKeys[index])
                }
                if let old = frame.suggestions, suffix.elementsEqual((old ? "suggestions|0" : "suggestions|1").utf8) {
                    return .suggestions(search, !old)
                }
                if frame.manage == true, suffix.elementsEqual("manage|open".utf8) {
                    return .page(search, .search)
                }
            }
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

    func retire() {
        delivery.retire()
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability)
        -> Data?
    {
        let data = delivery.present { read(scope, current, admitted, availability) }
        guard let data, data.count <= 128 * 1024 else {
            retire()
            return nil
        }
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        delivery.isCurrent { read($0, current, admitted, availability) }
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        delivery.resolve(data, read: { read($0, current, admitted, availability) }) {
            $0.effect($1)
        }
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
        let search = engine.search
        let providers = search?.providers ?? []
        guard selection == engine.selection, selection.profile != scope.window, selection.profile != session,
            search == nil || search?.selection == selection, providers.count <= 256,
            engine.ask != nil || engine.folder != nil || engine.pages || !providers.isEmpty
                || search?.suggestions != nil || search?.manage == true
        else { return nil }

        func validLabel(_ label: String) -> Bool {
            label.utf8.count <= 255 && label.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
                && !label.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
                && (!label.contains("-")
                    || label.range(
                        of: "[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", options: .regularExpression) == nil)
        }
        if let folder = engine.folder {
            guard validLabel(folder), folder != ".", folder != "..",
                folder.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil
            else { return nil }
        }
        let keys = providers.map(\.key)
        let selected = (search?.selected).flatMap { keys.firstIndex(of: $0) }
        guard providers.isEmpty == (search?.selected == nil), providers.isEmpty || selected != nil,
            Set(keys).count == keys.count,
            providers.allSatisfy({ validLabel($0.name) && !$0.name.contains("://") })
        else { return nil }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: style,
            ask: engine.ask, folder: engine.folder, pages: engine.pages ? true : nil,
            engines: providers.isEmpty ? nil : providers.map(\.name), selected: selected,
            suggestions: search?.suggestions, manage: search?.manage == true ? true : nil)
        return Presentation(
            scope: scope, selection: selection, ownerRevision: ownerRevision,
            accessRevision: owner?.protectedAccessRevision, engineRevision: engine.revision,
            searchRevision: search?.revision, providerKeys: keys,
            frame: frame)
    }
}
