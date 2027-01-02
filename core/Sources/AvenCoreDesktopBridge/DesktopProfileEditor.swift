import AvenCore
import Foundation

/// A single profile dialog. The host retires it after success or supplies a failed
/// result for the submitted draft. No mutation of the live workspace occurs here.
final class DesktopProfileEditor {
    typealias Navigation = DesktopSettingsNavigation
    private typealias Access = DesktopProfilePresentation.Access
    typealias Selection = DesktopProfilePresentation.Selection
    typealias MacSnapshot = DesktopProfilePresentation.MacSnapshot

    enum Mode: String { case create, edit }
    enum Availability {
        case macOS(MacSnapshot, selection: Selection)
        case windows(selection: Selection)
    }
    enum Effect: Equatable {
        case create(name: String, icon: String?)
        case edit(UUID, name: String, icon: String?)
        case cancel
    }

    private let editor = DesktopNameEditor<Access.Evidence, Effect>()
    var session: UUID { editor.session }
    var revision: UInt64 { editor.revision }

    private let access: Access
    private weak var owner: DesktopWorkspace?
    private let mode: Mode
    private let icons: Bool
    private let emoji: Bool
    private let windows: Bool

    init(navigation: Navigation, owner: DesktopWorkspace, mode: Mode, icons: Bool = false, emoji: Bool = false) {
        access = Access(.profiles, navigation: navigation, owner: owner)
        self.owner = owner
        self.mode = mode
        self.icons = icons || emoji
        self.emoji = emoji
        windows = true
    }

    init(navigation: Navigation, macSource: UUID, mode: Mode, icons: Bool = false, emoji: Bool = false) {
        access = Access(.profiles, navigation: navigation, macSource: macSource)
        self.mode = mode
        self.icons = icons || emoji
        self.emoji = emoji
        windows = false
    }

    /// Normalize only committed input. Validation independently checks the supplied draft.
    func normalizeEmoji(_ raw: String) -> String {
        DesktopIconChoice.normalize(raw, windows: windows)
    }

    func retire() { editor.retire() }

    private func originalIcon(_ profile: AvenProfile, style: String) -> String? {
        if mode == .edit, let icon = profile.icon { return icon }
        return style == "mac" ? "person.crop.circle.fill" : nil
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Workspace? {
        guard !editor.retired else { return nil }
        let facts: Access.Availability<Selection>
        switch availability {
        case .macOS(let sample, let selected): facts = .macOS(sample, selection: selected, engine: selected)
        case .windows(let selected): facts = .windows(selection: selected, engine: selected)
        }
        guard
            let (evidence, selected) = access.read(
                scope, host, admitted, facts, session: session, selection: \.self)
        else {
            retire()
            return nil
        }
        let workspace: Workspace?
        switch availability {
        case .macOS(let sample, _): workspace = sample.workspace
        case .windows: workspace = owner?.rawSnapshot
        }
        guard let workspace else {
            retire()
            return nil
        }
        func initialPreset(_ profile: AvenProfile) -> Int? {
            guard icons else { return nil }
            let icon = originalIcon(profile, style: evidence.style)
            return SpaceSymbols.presets.firstIndex { $0.symbol == icon } ?? -1
        }
        guard
            editor.bind(
                evidence, profile: selected.profile, in: workspace, style: evidence.style, editing: mode == .edit,
                emoji: emoji, initialPreset: initialPreset)
        else { return nil }
        return workspace
    }

    func present(
        from scope: Navigation.Scope, current host: Navigation.Host, admitted: Bool,
        availability: Availability, failedSave: Data? = nil
    ) -> Data? {
        guard read(scope, host, admitted, availability) != nil else { return nil }
        return editor.present(failedSave: failedSave)
    }

    func isCurrent(current host: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        guard let scope = editor.authority?.scope else { return false }
        return read(scope, host, admitted, availability) != nil && editor.active
    }

    /// Validate the initial field and every subsequent committed edit. A rejected edit
    /// must never leave an earlier name submittable.
    func validate(
        revision observed: UInt64, name: String, preset: Int? = nil, emoji: String? = nil,
        current host: Navigation.Host, admitted: Bool,
        availability: Availability
    ) -> UInt64? {
        guard let evidence = editor.authority, var copy = read(evidence.scope, host, admitted, availability)
        else { return nil }
        return editor.validate(revision: observed, name: name, preset: preset, emoji: emoji) { draft, original in
            let icon: String?
            if preset == -2 {
                // Explicit Windows reset also clears a custom opening icon.
                icon = nil
            } else if let preset, preset != -1 {
                icon = SpaceSymbols.presets[preset].symbol
            } else if let emoji {
                // WinUI passes the raw field to the shared settings draft, which trims it.
                let value = windows ? emoji.trimmingCharacters(in: .whitespacesAndNewlines) : emoji
                icon = value.isEmpty ? nil : value
            } else {
                icon = originalIcon(original, style: evidence.style)
            }
            switch mode {
            case .create:
                guard let proposed = copy.addProfile(name: draft, icon: icon, isPrivate: false) else { return nil }
                return .create(name: proposed.name, icon: proposed.icon)
            case .edit:
                guard copy.editProfile(original.id, name: draft, icon: icon) else { return nil }
                return .edit(original.id, name: BrowserEditorInput.name(draft), icon: icon)
            }
        }
    }

    func resolve(
        _ bytes: Data, current host: Navigation.Host, admitted: Bool, availability: Availability
    ) -> Effect? {
        guard isCurrent(current: host, admitted: admitted, availability: availability) else { return nil }
        return editor.resolve(bytes, cancel: .cancel)
    }
}
