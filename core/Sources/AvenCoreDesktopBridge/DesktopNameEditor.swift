import AvenCore
import Foundation

/// One name form. The caller rechecks its own window and access before each
/// operation. An opening binds one exact profile and authority until retirement.
final class DesktopNameEditor<Authority: Equatable, Effect> {
    struct Profiles: Encodable {
        let labels: [String]
        var selected: Int
        var newName = ""
    }

    private struct Icons: Encodable {
        let selected: Int
        let emoji: String?
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let style, mode, name: String
        let failed: Bool
        let profiles: Profiles?
        let icons: Icons?
    }

    private struct Opening {
        let authority: Authority
        let profile: AvenProfile
        let style: String
        let editing: Bool

        func acceptsEmoji(_ text: String, selected: Int) -> Bool {
            guard selected == -1 else { return text.isEmpty }
            guard accepts(text) else { return false }
            if style == "windows" {
                return text.utf16.count <= 64 && text.utf8.count <= 128
            }
            return text.count == 1
        }

        func accepts(_ text: String) -> Bool {
            text.utf8.count <= 16384 && (style != "windows" || text.utf16.count <= 4096)
                && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
    }

    private enum Phase { case initial, active, submitted, retired }
    private var phase = Phase.initial
    private var opening: Opening?
    private var profiles: Profiles?
    private var icons: Icons?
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
        profiles = nil
        icons = nil
        draft = nil
        pending = nil
        submission = nil
    }

    func bind(
        _ authority: Authority, profile id: UUID, in workspace: Workspace, style: String, editing: Bool,
        profiles: Profiles? = nil, initialText: String? = nil, emoji: Bool = false,
        initialPreset: (AvenProfile) -> Int? = { _ in nil }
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
            self.profiles = profiles
            icons = initialPreset(profile).map { index in
                let text = editing && index == -1 ? profile.icon ?? "" : ""
                return Icons(selected: index, emoji: emoji ? text : nil)
            }
            draft = editing ? (initialText ?? profile.name) : ""
        }
        return true
    }

    func present(failedSave: Data?) -> Data? {
        guard opening != nil, failedSave == submission else { return nil }
        submission = nil
        pending = nil
        guard let data = nextFrame(failed: failedSave != nil) else {
            retire()
            return nil
        }
        revision += 1
        phase = .active
        return data
    }

    private func nextFrame(failed: Bool) -> Data? {
        guard let opening, revision < .max, let draft, opening.accepts(draft) else { return nil }
        if let icons, let text = icons.emoji, !opening.acceptsEmoji(text, selected: icons.selected) { return nil }
        let frame = Frame(
            session: session, revision: revision + 1, style: opening.style, mode: opening.editing ? "edit" : "create",
            name: draft, failed: failed, profiles: profiles, icons: icons)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 64 * 1024 else { return nil }
        return data
    }

    /// Every current edit invalidates the last ticket, even when the replacement is invalid.
    func validate(
        revision observed: UInt64, name: String, choice: (selected: Int, newName: String)? = nil,
        preset: Int? = nil, emoji: String? = nil, propose: (String, AvenProfile) -> Effect?
    ) -> UInt64? {
        guard let opening, active, observed == revision else { return nil }
        pending = nil
        draft = nil
        guard opening.accepts(name) else { return nil }
        if var profiles {
            guard let choice, (0...profiles.labels.count).contains(choice.selected), opening.accepts(choice.newName)
            else { return nil }
            profiles.selected = choice.selected
            profiles.newName = choice.newName
            self.profiles = profiles
        } else if choice != nil {
            return nil
        }
        if icons != nil {
            // Spaces always select a catalog entry, including Circle on reset.
            guard let preset, (icons?.emoji == nil) == (emoji == nil),
                SpaceSymbols.presets.indices.contains(preset)
                    || (profiles == nil && (preset == -1 || (preset == -2 && opening.style == "windows")))
            else { return nil }
            if let emoji, !opening.acceptsEmoji(emoji, selected: preset) { return nil }
            icons = Icons(selected: preset, emoji: emoji)
        } else if preset != nil || emoji != nil {
            return nil
        }
        draft = name
        // A ticket must leave room to redisplay the complete draft on failure.
        if profiles != nil || icons != nil, nextFrame(failed: true) == nil { return nil }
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
