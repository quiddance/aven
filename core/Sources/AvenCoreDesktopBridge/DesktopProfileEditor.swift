import AvenCore
import Foundation

/// A single name-only dialog. The host retires it after success or supplies a failed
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

    init(navigation: Navigation, owner: DesktopWorkspace, mode: Mode) {
        access = Access(.profiles, navigation: navigation, owner: owner)
        self.owner = owner
        self.mode = mode
    }

    init(navigation: Navigation, macSource: UUID, mode: Mode) {
        access = Access(.profiles, navigation: navigation, macSource: macSource)
        self.mode = mode
    }

    func retire() { editor.retire() }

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
        guard
            editor.bind(
                evidence, profile: selected.profile, in: workspace, style: evidence.style, editing: mode == .edit)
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
        revision observed: UInt64, name: String, current host: Navigation.Host, admitted: Bool,
        availability: Availability
    ) -> UInt64? {
        guard let evidence = editor.authority, var copy = read(evidence.scope, host, admitted, availability)
        else { return nil }
        return editor.validate(revision: observed, name: name) { draft, original in
            let fallback = evidence.style == "mac" ? "person.crop.circle.fill" : nil
            switch mode {
            case .create:
                guard let proposed = copy.addProfile(name: draft, icon: fallback, isPrivate: false) else { return nil }
                return .create(name: proposed.name, icon: proposed.icon)
            case .edit:
                let icon = original.icon ?? fallback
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
