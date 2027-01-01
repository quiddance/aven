import AvenCore
import Foundation

/// Inactive Profiles controls for a single Settings window. Only Frame crosses into the view.
final class DesktopProfilePresentation {
    typealias Navigation = DesktopSettingsNavigation

    typealias Access = DesktopProfileAccess<DesktopProfilePresentation>
    typealias Selection = Access.Selection
    typealias Target = Access.Target
    typealias MacSnapshot = Access.MacSnapshot
    typealias Availability = Access.Availability<Engine>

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
        let customProviders: Bool

        init(
            selection: Selection, revision: UInt64, ask: Bool?, folder: String?, pages: Bool,
            search: Search? = nil, customProviders: Bool = false
        ) {
            self.selection = selection
            self.revision = revision
            self.ask = ask
            self.folder = folder
            self.pages = pages
            self.search = search
            self.customProviders = customProviders
        }
    }

    enum Effect: Equatable {
        case engine(Target, UUID)
        case confirmRemoveProvider(Target, UUID)
        case suggestions(Target, Bool)
        case ask(Target, Bool)
        case chooseFolder(Target)
        case page(Target, DesktopProfileSettingsPage)
    }

    private struct CustomProvider: Encodable, Equatable {
        let name: String
        let queryURL: String

        // Canonically equivalent Unicode may still identify different URL bytes.
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.utf8.elementsEqual(rhs.name.utf8) && lhs.queryURL.utf8.elementsEqual(rhs.queryURL.utf8)
        }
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
        let customProviders: [CustomProvider]?
    }

    private struct Presentation: DesktopSettingsEvidence {
        let access: Access.Evidence
        var scope: Navigation.Scope { access.scope }
        let engineRevision: UInt64
        let searchRevision: UInt64?
        let providerKeys: [UUID]
        let frame: Frame

        func effect(_ suffix: Data) -> Effect? {
            let target = Target(selection: access.selection, engineRevision: engineRevision)
            func row(_ prefix: String, in indices: Range<Int>) -> Int? {
                guard suffix.starts(with: prefix.utf8) else { return nil }
                let value = suffix.dropFirst(prefix.utf8.count)
                guard let index = Int(String(decoding: value, as: UTF8.self)),
                    value.elementsEqual(String(index).utf8), indices.contains(index)
                else { return nil }
                return index
            }
            if let saved = access.customProviders, let index = row("removeProvider|", in: saved.indices) {
                return .confirmRemoveProvider(target, saved[index].id)
            }
            if let searchRevision {
                let search = Target(selection: access.selection, engineRevision: searchRevision)
                if let index = row("engine|", in: providerKeys.indices), index != frame.selected {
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
    private let access: Access

    init(navigation: Navigation, owner: DesktopWorkspace) {
        access = Access(.profiles, navigation: navigation, owner: owner)
    }

    init(navigation: Navigation, macSource: UUID) {
        access = Access(.profiles, navigation: navigation, macSource: macSource)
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
        guard
            let (evidence, engine) = access.read(
                scope, host, admitted, availability, session: session, selection: \.selection,
                customProviders: \.customProviders)
        else { return nil }
        let search = engine.search
        let providers = search?.providers ?? []
        guard search == nil || search?.selection == evidence.selection, providers.count <= 256,
            engine.ask != nil || engine.folder != nil || engine.pages || !providers.isEmpty
                || search?.suggestions != nil || search?.manage == true || engine.customProviders
        else { return nil }

        func validText(_ label: String, limit: Int) -> Bool {
            label.utf8.count <= limit && label.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
                && !label.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        }
        func validLabel(_ label: String) -> Bool {
            validText(label, limit: 255)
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
        if let saved = evidence.customProviders {
            guard saved.count <= 256, Set(saved.map(\.id)).count == saved.count,
                saved.allSatisfy({ validText($0.name, limit: 255) && validText($0.queryURL, limit: 16 * 1024) })
            else { return nil }
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: evidence.style,
            ask: engine.ask, folder: engine.folder, pages: engine.pages ? true : nil,
            engines: providers.isEmpty ? nil : providers.map(\.name), selected: selected,
            suggestions: search?.suggestions, manage: search?.manage == true ? true : nil,
            customProviders: evidence.customProviders?.map { CustomProvider(name: $0.name, queryURL: $0.queryURL) })
        return Presentation(
            access: evidence, engineRevision: engine.revision,
            searchRevision: search?.revision, providerKeys: keys,
            frame: frame)
    }
}
