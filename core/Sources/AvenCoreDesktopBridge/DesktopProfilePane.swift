import Foundation

/// One publication and one action across the Profiles header and preferences.
final class DesktopProfilePane {
    typealias Navigation = DesktopSettingsNavigation
    typealias Picker = DesktopProfilePicker
    typealias Body = DesktopProfilePresentation

    struct Availability {
        let body: Body.Availability
        /// Mac supplies per-profile grants from the same snapshot. Windows
        /// checks the live workspace instead.
        let accessible: Set<UUID>

        fileprivate var picker: Picker.Availability {
            switch body {
            case .macOS(let snapshot, let selected, _):
                .macOS(snapshot, selection: selected, accessible: accessible)
            case .windows(let selected, _):
                .windows(selection: selected)
            }
        }

        var grantsSelection: Bool {
            if case .macOS(_, let selected, _) = body { return accessible.contains(selected.profile) }
            return true
        }
    }

    enum Effect: Equatable {
        case picker(Picker.Effect)
        case body(Body.Effect)
    }

    private let picker: Picker
    private let body: Body
    private(set) var providerRemoval: DesktopProviderRemoval?
    var pickerSession: UUID { picker.session }
    var session: UUID { body.session }
    var revision: UInt64 { body.revision }

    init(navigation: Navigation, owner: DesktopWorkspace) {
        picker = Picker(navigation: navigation, owner: owner)
        body = Body(navigation: navigation, owner: owner)
    }

    init(navigation: Navigation, macSource: UUID) {
        picker = Picker(navigation: navigation, macSource: macSource)
        body = Body(navigation: navigation, macSource: macSource)
    }

    private func closeConfirmation() {
        providerRemoval?.retire()
        providerRemoval = nil
    }

    func retire() {
        closeConfirmation()
        picker.retire()
        body.retire()
    }

    private func consume() {
        picker.retire()
        body.consumeFrame()
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool,
        availability: Availability, resetProviderDraft: Bool = false
    ) -> (picker: Data, body: Data)? {
        closeConfirmation()
        // Always advance both revisions, including on a refused presentation.
        let header = picker.present(
            from: scope, current: current, admitted: admitted, availability: availability.picker)
        let controls = body.present(
            from: scope, current: current, admitted: admitted && header != nil, availability: availability.body,
            resetProviderDraft: resetProviderDraft)
        guard let header, let controls, pickerSession != session, picker.revision == revision else {
            retire()
            return nil
        }
        return (header, controls)
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        if let providerRemoval,
            !providerRemoval.isCurrent(current: current, admitted: admitted, availability: availability)
        {
            closeConfirmation()
        }
        // Even after consumption the editor must observe access loss before a refresh.
        guard
            body.isCurrent(
                current: current, admitted: admitted && availability.grantsSelection, availability: availability.body),
            picker.isCurrent(current: current, admitted: admitted, availability: availability.picker)
        else {
            consume()
            return false
        }
        return true
    }

    func validateProvider(
        _ name: String, queryURL: String, revision: UInt64, current: Navigation.Host, admitted: Bool,
        availability: Availability
    ) -> (token: UInt64, duplicate: Bool)? {
        guard isCurrent(current: current, admitted: admitted, availability: availability) else { return nil }
        return body.validateProvider(
            name, queryURL: queryURL, revision: revision, current: current, admitted: admitted,
            availability: availability.body)
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        guard isCurrent(current: current, admitted: admitted, availability: availability) else { return nil }
        if let action = picker.resolve(data, current: current, admitted: admitted, availability: availability.picker) {
            if case .select = action { retire() } else { consume() }
            return .picker(action)
        }
        if let action = body.resolve(
            data, current: current, admitted: admitted, availability: availability.body,
            stageRemoval: { self.providerRemoval = $0 })
        {
            consume()
            return .body(action)
        }
        // Malformed actions in a matching envelope consume it. Foreign and
        // delayed envelopes leave both deliveries and any proposal intact.
        _ = isCurrent(current: current, admitted: admitted, availability: availability)
        return nil
    }
}
