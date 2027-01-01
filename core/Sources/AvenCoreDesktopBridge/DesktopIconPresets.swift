import AvenCore
import Foundation

/// Preset-only Settings preview. The host owns artwork, custom designs and any actual save.
final class DesktopIconPresets {
    typealias Navigation = DesktopSettingsNavigation

    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let preferences: BrowserPreferences
    }

    enum Availability {
        case mac(MacSnapshot, enabled: Bool)
        /// Valid ICOs and readable previews are independent capabilities.
        case windows(enabled: Bool, readable: Bool, available: Set<AppIconPreset>, artwork: Set<AppIconPreset>)
    }

    enum Effect: Equatable {
        case preview(AppIconPreset)
        case apply(expected: AppIconPreset, requested: AppIconPreset)
    }

    private struct Choice: Encodable, Equatable {
        let preset: AppIconPreset
        let artwork: Bool
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let current, preview: AppIconPreset?
        let enabled: Bool
        let choices: [Choice]
        let canApply: Bool

        func effect(_ action: Data) -> Effect? {
            guard enabled, let current else { return nil }
            if let choice = choices.first(where: { action.elementsEqual("select|\($0.preset.rawValue)".utf8) }) {
                return style == "mac" ? .apply(expected: current, requested: choice.preset) : .preview(choice.preset)
            }
            guard style == "windows" else { return nil }
            if action.elementsEqual("reset|1".utf8), choices.contains(where: { $0.preset == .ivory }) {
                return .preview(.ivory)
            }
            if action.elementsEqual("apply|1".utf8), canApply, let preview {
                return .apply(expected: current, requested: preview)
            }
            return nil
        }
    }

    private struct Source: Equatable {
        let scope: Navigation.Scope
        let revision: UInt64
        let access: UInt64?
        let current: AppIconPreset?
        let enabled: Bool
        let choices: [Choice]
    }

    private struct Presentation: DesktopSettingsEvidence {
        let source: Source
        let frame: Frame
        var scope: Navigation.Scope { source.scope }
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?
    private var pending: (source: Source, preset: AppIconPreset)?
    var revision: UInt64 { delivery.revision }
    var session: UUID { delivery.session }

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
        pending = nil
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability
    ) -> Data? {
        delivery.present { read(scope, current, admitted, availability) }
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        checked(current, admitted, availability) != nil
    }

    private func checked(_ current: Navigation.Host, _ admitted: Bool, _ availability: Availability) -> Presentation? {
        // Observe revocation even between a consumed preview and its next frame.
        let latest = read(navigation.snapshot.scope, current, admitted, availability)
        guard delivery.isCurrent({ _ in latest }) else {
            delivery.retire()
            return nil
        }
        return latest
    }

    func resolve(_ bytes: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        guard let latest = checked(current, admitted, availability) else { return nil }
        return delivery.resolve(bytes, read: { _ in latest }) { presentation, action in
            let effect = presentation.frame.effect(action)
            if case .preview(let choice) = effect {
                pending = (presentation.source, choice)
            } else {
                pending = nil
            }
            return effect
        }
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.icon), let source = source(scope, host, availability)
        else {
            pending = nil
            return nil
        }
        if pending?.source != source { pending = nil }
        let preview = pending?.preset ?? source.current
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: macSource == nil ? "windows" : "mac",
            current: source.current, preview: preview, enabled: source.enabled, choices: source.choices,
            canApply: macSource == nil && source.enabled && source.choices.contains { $0.preset == preview })
        return Presentation(source: source, frame: frame)
    }

    private func source(_ scope: Navigation.Scope, _ host: Navigation.Host, _ availability: Availability) -> Source? {
        let preferences: BrowserPreferences
        let revision: UInt64
        let access: UInt64?
        let readable, enabled: Bool
        let choices: [Choice]
        switch (host, availability) {
        case (.macOS, .mac(let mac, let editable)):
            guard mac.scope == scope, mac.source == macSource else { return nil }
            preferences = mac.preferences
            revision = mac.revision
            access = nil
            readable = true
            enabled = editable
            choices = AppIconPreset.allCases.map { Choice(preset: $0, artwork: true) }
        case (.windows, .windows(let editable, let loaded, let available, let artwork)):
            guard let owner, !owner.visiting, let workspace = owner.snapshot,
                owner.spaceIsAccessible(workspace.selectedSpaceID)
            else { return nil }
            preferences = workspace.preferences ?? BrowserPreferences()
            revision = owner.revision
            access = owner.protectedAccessRevision
            readable = loaded
            enabled = editable && loaded
            choices = AppIconPreset.allCases.filter(available.contains).map {
                Choice(preset: $0, artwork: artwork.contains($0))
            }
        default: return nil
        }
        // The fallback preset alone cannot represent a saved or active custom design.
        guard preferences.savedIcon == nil, let preset = AppIconPreset(rawValue: preferences.icon) else { return nil }
        return Source(
            scope: scope, revision: revision, access: access, current: readable ? preset : nil,
            enabled: enabled, choices: choices)
    }
}
