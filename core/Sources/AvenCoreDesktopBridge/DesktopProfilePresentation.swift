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
        case addProvider(Target, SearchProvider)
        case suggestions(Target, Bool)
        case ask(Target, Bool)
        case chooseFolder(Target)
        case page(Target, DesktopProfileSettingsPage)
    }

    private struct CustomProvider: Encodable, Equatable {
        let name: String
        let queryURL: String

        static let limit = 256
        static let nameBytes = 255
        static let addressBytes = 16 * 1024

        init(_ provider: SearchProvider) {
            name = provider.name
            queryURL = provider.queryURL
        }

        static func accepts(_ provider: SearchProvider) -> Bool {
            DesktopProfilePresentation.validText(provider.name, limit: nameBytes)
                && DesktopProfilePresentation.validText(provider.queryURL, limit: addressBytes)
        }

        // Canonically equivalent Unicode may still identify different URL bytes.
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.utf8.elementsEqual(rhs.name.utf8) && lhs.queryURL.utf8.elementsEqual(rhs.queryURL.utf8)
        }
    }

    private struct ProviderEditor: Equatable {
        let scope: Navigation.Scope
        let selection: Selection
        let style: String
        let accessRevision: UInt64?

        init?(_ evidence: Access.Evidence) {
            guard evidence.customProviders != nil else { return nil }
            scope = evidence.scope
            selection = evidence.selection
            style = evidence.style
            accessRevision = evidence.accessRevision
        }
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        var revision: UInt64
        let style: String
        let ask: Bool?
        let folder: String?
        let pages: Bool?
        let engines: [String]?
        let selected: Int?
        let suggestions: Bool?
        let manage: Bool?
        var customProviders: [CustomProvider]?
        var resumeProviderDraft: UInt64?

        static let byteLimit = 128 * 1024

        func canAppend(_ provider: SearchProvider) -> Bool {
            guard revision < .max, let customProviders, customProviders.count < CustomProvider.limit,
                CustomProvider.accepts(provider)
            else { return false }
            var next = self
            next.revision += 1
            // A successful save clears the editor on the successor frame.
            next.resumeProviderDraft = nil
            next.customProviders?.append(CustomProvider(provider))
            return next.fits
        }

        var fits: Bool {
            guard let data = try? JSONEncoder().encode(self) else { return false }
            return data.count <= Self.byteLimit
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let access: Access.Evidence
        var scope: Navigation.Scope { access.scope }
        let engineRevision: UInt64
        let searchRevision: UInt64?
        let providerKeys: [UUID]
        var frame: Frame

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
    private var token: UInt64 = 0
    private var pending: SearchProvider?
    private var draft: (editor: ProviderEditor, resumedFrom: UInt64?)?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        access = Access(.profiles, navigation: navigation, owner: owner)
    }

    init(navigation: Navigation, macSource: UUID) {
        access = Access(.profiles, navigation: navigation, macSource: macSource)
    }

    func retire() {
        draft = nil
        consumeFrame()
    }

    /// A sibling action also consumes this frame. Only a still-authorized
    /// provider editor can carry its unsaved input into the next presentation.
    func consumeFrame() {
        pending = nil
        delivery.retire()
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability,
        resetProviderDraft: Bool = false
    ) -> Data? {
        pending = nil
        let previous = resetProviderDraft ? nil : draft?.editor
        draft = nil
        let data = delivery.present {
            guard var next = read(scope, current, admitted, availability) else { return nil }
            if let editor = ProviderEditor(next.access) {
                if editor == previous {
                    next.frame.resumeProviderDraft = revision - 1
                    if !next.frame.fits { next.frame.resumeProviderDraft = nil }
                }
                draft = (editor, next.frame.resumeProviderDraft)
            }
            return next
        }
        guard let data, data.count <= Frame.byteLimit else {
            retire()
            return nil
        }
        return data
    }

    // A consumed action may still be awaiting a save result. Observe loss of
    // access even when delivery has no active action and would skip its read.
    private func reader(_ current: Navigation.Host, _ admitted: Bool, _ availability: Availability)
        -> (Navigation.Scope) -> Presentation?
    {
        guard let draft else { return { self.read($0, current, admitted, availability) } }
        guard var latest = read(draft.editor.scope, current, admitted, availability),
            ProviderEditor(latest.access) == draft.editor
        else {
            retire()
            return { _ in nil }
        }
        latest.frame.resumeProviderDraft = draft.resumedFrom
        return { $0 == latest.scope ? latest : nil }
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        let matches = delivery.isCurrent(reader(current, admitted, availability))
        if !matches { pending = nil }
        return matches
    }

    /// Only the current editor can withdraw or replace its proposal. Keep the
    /// validated template here so the view sends back only a one-shot token.
    func validateProvider(
        _ name: String, queryURL: String, revision: UInt64, current: Navigation.Host, admitted: Bool,
        availability: Availability
    ) -> (token: UInt64, duplicate: Bool)? {
        // Even a late edit can carry the first observation of revoked access.
        let refresh = reader(current, admitted, availability)
        guard revision == self.revision else { return nil }
        pending = nil
        var observed: Presentation?
        guard
            delivery.isCurrent({
                observed = refresh($0)
                return observed
            }), let observed, let saved = observed.access.customProviders
        else { return nil }
        guard Self.validText(name, limit: CustomProvider.nameBytes) else { return (0, false) }

        // Both core checks depend only on the selected profile's saved providers.
        var preferences = ProfilePreferences()
        preferences.searchProviders = saved
        guard token < .max, Self.validText(queryURL, limit: CustomProvider.addressBytes),
            let provider = preferences.validatedProvider(name, address: queryURL, editing: nil),
            !saved.contains(where: { $0.id == provider.id }), observed.frame.canAppend(provider)
        else { return (0, preferences.hasSearchProvider(named: name)) }
        token += 1
        pending = provider
        return (token, false)
    }

    func resolve(
        _ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability,
        stageRemoval: ((DesktopProviderRemoval) -> Void)? = nil
    ) -> Effect? {
        let proposal = pending
        return delivery.resolve(
            data,
            accepts: { _ in
                pending = nil
                return true
            },
            read: reader(current, admitted, availability)
        ) { presentation, action in
            // Delivery has rechecked the complete ordered provider identities,
            // exact template bytes, permissions and frame used for validation.
            guard let proposal, action.elementsEqual("addProvider|\(token)".utf8) else {
                let result = presentation.effect(action)
                if case .confirmRemoveProvider(let target, let id) = result, let stageRemoval,
                    let provider = presentation.access.customProviders?.first(where: { $0.id == id })
                {
                    // Bind at action admission. Reopening by UUID alone could target
                    // a changed address or a replacement selection.
                    let dialog = DesktopProviderRemoval(
                        target: target, provider: provider, style: presentation.access.style
                    ) { [weak self] host, admitted, facts in
                        guard let self, self.draft != nil else { return false }
                        return self.reader(host, admitted, facts)(presentation.scope) == presentation
                    }
                    stageRemoval(dialog)
                }
                return result
            }
            let target = Target(selection: presentation.access.selection, engineRevision: presentation.engineRevision)
            return .addProvider(target, proposal)
        }
    }

    private static func validText(_ label: String, limit: Int) -> Bool {
        label.utf8.count <= limit && label.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
            && !label.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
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

        func validLabel(_ label: String) -> Bool {
            Self.validText(label, limit: 255)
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
            guard saved.count <= CustomProvider.limit, Set(saved.map(\.id)).count == saved.count,
                saved.allSatisfy(CustomProvider.accepts)
            else { return nil }
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: evidence.style,
            ask: engine.ask, folder: engine.folder, pages: engine.pages ? true : nil,
            engines: providers.isEmpty ? nil : providers.map(\.name), selected: selected,
            suggestions: search?.suggestions, manage: search?.manage == true ? true : nil,
            customProviders: evidence.customProviders?.map(CustomProvider.init))
        return Presentation(
            access: evidence, engineRevision: engine.revision,
            searchRevision: search?.revision, providerKeys: keys,
            frame: frame)
    }
}

/// Only the presentation that admitted the original menu event may construct this request.
final class DesktopProviderRemoval {
    typealias Navigation = DesktopSettingsNavigation
    typealias Availability = DesktopProfilePane.Availability
    typealias Target = DesktopProfilePresentation.Target

    enum Effect: Equatable {
        case cancel
        case remove(Target, UUID)
    }

    private struct Request {
        let proposal: Effect
        let style, name: String
        let matches: (Navigation.Host, Bool, DesktopProfilePresentation.Availability) -> Bool
    }

    private let confirmation = DesktopRemovalConfirmation<Request>()
    private var pending: Request?
    var session: UUID { confirmation.session }

    fileprivate init(
        target: Target, provider: SearchProvider, style: String,
        matches: @escaping (Navigation.Host, Bool, DesktopProfilePresentation.Availability) -> Bool
    ) {
        pending = Request(proposal: .remove(target, provider.id), style: style, name: provider.name, matches: matches)
    }

    func retire() {
        pending = nil
        confirmation.retire()
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        guard let request = pending ?? confirmation.active,
            request.matches(current, admitted && availability.grantsSelection, availability.body)
        else {
            retire()
            return false
        }
        return true
    }

    func present(current: Navigation.Host, admitted: Bool, availability: Availability) -> Data? {
        guard isCurrent(current: current, admitted: admitted, availability: availability) else { return nil }
        defer { pending = nil }
        return confirmation.present {
            guard let pending else { return nil }
            return (pending, pending.style, pending.name)
        }
    }

    func resolve(_ bytes: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        guard let request = confirmation.active else {
            retire()
            return nil
        }
        guard isCurrent(current: current, admitted: admitted, availability: availability),
            let reply = confirmation.resolve(bytes)
        else { return nil }
        return reply == .cancel ? .cancel : request.proposal
    }
}
