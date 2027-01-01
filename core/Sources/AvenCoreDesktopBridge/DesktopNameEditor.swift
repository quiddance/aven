import AvenCore
import Foundation

/// One name-only form. The caller rechecks its own window and access before each
/// operation. An opening binds one exact profile and authority until retirement.
final class DesktopNameEditor<Authority: Equatable, Effect> {
    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let style, mode, name: String
        let failed: Bool
    }

    private struct Opening {
        let authority: Authority
        let profile: AvenProfile
        let style: String
        let editing: Bool

        func accepts(_ text: String) -> Bool {
            text.utf8.count <= 16384 && (style != "windows" || text.utf16.count <= 4096)
                && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
    }

    private enum Phase { case initial, active, submitted, retired }
    private var phase = Phase.initial
    private var opening: Opening?
    private var draft: String?
    private var ticket: UInt64 = 0
    private var pending: Effect?
    private var submission: Data?

    let session = UUID()
    private(set) var revision: UInt64 = 0
    var authority: Authority? { opening?.authority }
    var active: Bool { phase == .active }
    var retired: Bool { phase == .retired }

    func retire() {
        phase = .retired
        opening = nil
        draft = nil
        pending = nil
        submission = nil
    }

    func bind(
        _ authority: Authority, profile id: UUID, in workspace: Workspace, style: String, editing: Bool
    ) -> Bool {
        guard !retired else { return false }
        let matches = workspace.profiles.filter { $0.id == id }
        guard matches.count == 1, let profile = matches.first else {
            retire()
            return false
        }
        if let opening {
            guard authority == opening.authority, style == opening.style, editing == opening.editing,
                profile == opening.profile, profile.name.utf8.elementsEqual(opening.profile.name.utf8),
                profile.icon.map({ Data($0.utf8) }) == opening.profile.icon.map({ Data($0.utf8) })
            else {
                retire()
                return false
            }
        } else {
            opening = Opening(authority: authority, profile: profile, style: style, editing: editing)
            draft = editing ? profile.name : ""
        }
        return true
    }

    func present(failedSave: Data?) -> Data? {
        guard let opening, failedSave == submission else { return nil }
        submission = nil
        pending = nil
        guard revision < .max, let draft, opening.accepts(draft) else {
            retire()
            return nil
        }
        revision += 1
        let frame = Frame(
            session: session, revision: revision, style: opening.style, mode: opening.editing ? "edit" : "create",
            name: draft, failed: failedSave != nil)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 64 * 1024 else {
            retire()
            return nil
        }
        phase = .active
        return data
    }

    /// Every current edit invalidates the last ticket, even when the replacement is invalid.
    func validate(
        revision observed: UInt64, name: String, propose: (String, AvenProfile) -> Effect?
    ) -> UInt64? {
        guard let opening, active, observed == revision else { return nil }
        pending = nil
        draft = opening.accepts(name) ? name : nil
        guard let draft, ticket < .max, let effect = propose(draft, opening.profile) else { return nil }
        pending = effect
        ticket += 1
        return ticket
    }

    func resolve(_ bytes: Data, cancel: Effect) -> Effect? {
        guard active else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if bytes.elementsEqual((prefix + "cancel").utf8) {
            retire()
            return cancel
        }
        guard let effect = pending, bytes.elementsEqual((prefix + "save|\(ticket)").utf8) else { return nil }
        pending = nil
        submission = bytes
        phase = .submitted
        return effect
    }
}
