import AvenCore
import Foundation

/// Inactive preference switches and manager buttons. Saved items and URLs stay out of the view.
final class DesktopAutofillPresentation {
    typealias Navigation = DesktopSettingsNavigation
    typealias Access = DesktopProfileAccess<DesktopAutofillPresentation>
    typealias Selection = Access.Selection
    typealias Target = Access.Target
    typealias MacSnapshot = Access.MacSnapshot
    typealias Availability = Access.Availability<Engine>

    /// Supply the effective preferences after the existing profile policy has run.
    /// The standalone Mac snapshot has four editable categories and no website sign-in.
    struct Engine: Equatable {
        let selection: Selection
        let revision: UInt64
        let preferences: ProfileAutofillPreferences.Snapshot
        let hasEngine: Bool
        let pending: Bool
        let canOpenPages: Bool

        init(
            selection: Selection, revision: UInt64, preferences: ProfileAutofillPreferences.Snapshot,
            hasEngine: Bool, pending: Bool, canOpenPages: Bool = false
        ) {
            self.selection = selection
            self.revision = revision
            self.preferences = preferences
            self.hasEngine = hasEngine
            self.pending = pending
            self.canOpenPages = canOpenPages
        }
    }

    enum Field: String, CaseIterable {
        case passwordSuggestions, offerToSavePasswords, automaticSignIn, fillAddresses, fillPaymentMethods
    }

    enum Effect: Equatable {
        case set(Target, Field, Bool)
        case page(Target, DesktopProfileSettingsPage)
    }

    private struct Toggle: Encodable, Equatable {
        let checked: Bool
        let enabled: Bool
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let passwordSuggestions, offerToSavePasswords, automaticSignIn, fillAddresses, fillPaymentMethods: Toggle?
        let managers: Bool?

        subscript(field: Field) -> Toggle? {
            switch field {
            case .passwordSuggestions: passwordSuggestions
            case .offerToSavePasswords: offerToSavePasswords
            case .automaticSignIn: automaticSignIn
            case .fillAddresses: fillAddresses
            case .fillPaymentMethods: fillPaymentMethods
            }
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let access: Access.Evidence
        var scope: Navigation.Scope { access.scope }
        let engine: Engine
        let frame: Frame

        func effect(_ suffix: Data) -> Effect? {
            let target = Target(selection: access.selection, engineRevision: engine.revision)
            for field in Field.allCases {
                guard let toggle = frame[field], toggle.enabled,
                    suffix.elementsEqual("\(field.rawValue)|\(toggle.checked ? 0 : 1)".utf8)
                else { continue }
                return .set(target, field, !toggle.checked)
            }
            guard frame.managers == true else { return nil }
            if suffix.elementsEqual("page|passwords".utf8) { return .page(target, .passwords) }
            if suffix.elementsEqual("page|addresses".utf8) { return .page(target, .addresses) }
            if suffix.elementsEqual("page|payments".utf8) { return .page(target, .payments) }
            return nil
        }
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let access: Access

    init(navigation: Navigation, owner: DesktopWorkspace) {
        access = Access(.autofill, navigation: navigation, owner: owner)
    }

    init(navigation: Navigation, macSource: UUID) {
        access = Access(.autofill, navigation: navigation, macSource: macSource)
    }

    func retire() {
        delivery.retire()
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability)
        -> Data?
    {
        delivery.present { read(scope, current, admitted, availability) }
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
                scope, host, admitted, availability, session: session, selection: \.selection)
        else { return nil }
        if case .windows = host, !engine.hasEngine { return nil }
        let settings = engine.preferences.settings
        func toggle(_ field: Field) -> Toggle? {
            let state = AutofillPreferenceState(snapshot: settings, key: field.rawValue)
            guard state.available, engine.hasEngine || field != .automaticSignIn else { return nil }
            return Toggle(checked: state.value, enabled: !state.managed && !engine.pending)
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: evidence.style,
            passwordSuggestions: toggle(.passwordSuggestions), offerToSavePasswords: toggle(.offerToSavePasswords),
            automaticSignIn: toggle(.automaticSignIn), fillAddresses: toggle(.fillAddresses),
            fillPaymentMethods: toggle(.fillPaymentMethods),
            managers: engine.hasEngine ? engine.canOpenPages && !engine.pending : nil)
        guard (engine.hasEngine && engine.canOpenPages) || Field.allCases.contains(where: { frame[$0] != nil })
        else { return nil }
        return Presentation(access: evidence, engine: engine, frame: frame)
    }
}
