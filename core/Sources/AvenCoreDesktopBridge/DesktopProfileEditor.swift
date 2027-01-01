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

    private struct Opening: Equatable {
        let evidence: Access.Evidence
        let profile: AvenProfile

        func accepts(_ text: String) -> Bool {
            text.utf8.count <= 16384 && (evidence.style != "windows" || text.utf16.count <= 4096)
                && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let style, mode, name: String
        let failed: Bool
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0

    private enum Phase { case initial, active, submitted, retired }
    private var phase = Phase.initial
    private let access: Access
    private weak var owner: DesktopWorkspace?
    private let mode: Mode
    private var opening: Opening?
    private var draft: String?
    private var ticket: UInt64 = 0
    private var pending: Effect?
    private var submission: Data?

    init(navigation: Navigation, owner: DesktopWorkspace, mode: Mode) {
        access = Access(.profiles, navigation: navigation, owner: owner)
        self.owner = owner
        self.mode = mode
    }

    init(navigation: Navigation, macSource: UUID, mode: Mode) {
        access = Access(.profiles, navigation: navigation, macSource: macSource)
        self.mode = mode
    }

    func retire() {
        phase = .retired
        opening = nil
        draft = nil
        pending = nil
        submission = nil
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Workspace? {
        guard phase != .retired else { return nil }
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
        let matches = workspace.profiles.filter { $0.id == selected.profile }
        guard matches.count == 1, let profile = matches.first else {
            retire()
            return nil
        }
        let current = Opening(evidence: evidence, profile: profile)
        if let opening {
            guard current == opening, profile.name.utf8.elementsEqual(opening.profile.name.utf8),
                profile.icon.map({ Data($0.utf8) }) == opening.profile.icon.map({ Data($0.utf8) })
            else {
                retire()
                return nil
            }
        } else {
            opening = current
            draft = mode == .edit ? profile.name : ""
        }
        return workspace
    }

    func present(
        from scope: Navigation.Scope, current host: Navigation.Host, admitted: Bool,
        availability: Availability, failedSave: Data? = nil
    ) -> Data? {
        guard read(scope, host, admitted, availability) != nil, let opening,
            failedSave == submission
        else { return nil }
        submission = nil
        pending = nil
        guard revision < .max, let draft, opening.accepts(draft) else {
            retire()
            return nil
        }
        revision += 1
        let frame = Frame(
            session: session, revision: revision, style: opening.evidence.style, mode: mode.rawValue,
            name: draft, failed: failedSave != nil)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 64 * 1024 else {
            retire()
            return nil
        }
        phase = .active
        return data
    }

    func isCurrent(current host: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        guard let opening else { return false }
        return read(opening.evidence.scope, host, admitted, availability) != nil && phase == .active
    }

    /// Validate the initial field and every subsequent committed edit. A rejected edit
    /// must never leave an earlier name submittable.
    func validate(
        revision observed: UInt64, name: String, current host: Navigation.Host, admitted: Bool,
        availability: Availability
    ) -> UInt64? {
        guard let opening, var copy = read(opening.evidence.scope, host, admitted, availability),
            phase == .active, observed == revision
        else { return nil }
        pending = nil
        draft = opening.accepts(name) ? name : nil
        guard let draft, ticket < .max else { return nil }
        let fallback = opening.evidence.style == "mac" ? "person.crop.circle.fill" : nil
        switch mode {
        case .create:
            guard let proposed = copy.addProfile(name: draft, icon: fallback, isPrivate: false) else { return nil }
            pending = .create(name: proposed.name, icon: proposed.icon)
        case .edit:
            let original = opening.profile
            let icon = original.icon ?? fallback
            guard copy.editProfile(original.id, name: draft, icon: icon) else { return nil }
            pending = .edit(original.id, name: BrowserEditorInput.name(draft), icon: icon)
        }
        ticket += 1
        return ticket
    }

    func resolve(
        _ bytes: Data, current host: Navigation.Host, admitted: Bool, availability: Availability
    ) -> Effect? {
        guard isCurrent(current: host, admitted: admitted, availability: availability) else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if bytes.elementsEqual((prefix + "cancel").utf8) {
            retire()
            return .cancel
        }
        guard let effect = pending, bytes.elementsEqual((prefix + "save|\(ticket)").utf8) else { return nil }
        pending = nil
        submission = bytes
        phase = .submitted
        return effect
    }
}
