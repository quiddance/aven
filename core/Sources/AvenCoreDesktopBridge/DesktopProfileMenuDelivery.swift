import Foundation

/// One checked profile menu. The host supplies fresh evidence before interpreting any action.
final class DesktopProfileMenuDelivery<Context: Equatable> {
    enum Kind { case space, website }

    struct Opening: Equatable {
        let profiles: DesktopSpaceAccess.Profiles
        let selected: Int
        let context: Context
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let enabled: Bool
        let profiles: [String]
        let selected: Int
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let kind: Kind
    private var active: Opening?
    private var retired = false
    var isActive: Bool { active != nil }

    init(_ kind: Kind) { self.kind = kind }

    func retire() {
        active = nil
        retired = true
    }

    private func fits(_ labels: [String]) -> Bool {
        // Both menus contain one fixed action. Only Set Profile adds a separator.
        let records = labels.count + (kind == .space ? 2 : 1)
        guard records <= 256 else { return false }
        let fixed = kind == .space ? "New Profile…" : "No Website Rule"
        var bytes = 4 + 20 * records + fixed.utf8.count + 8
        for label in labels {
            guard label.utf8.count <= 256, DesktopProfilePicker.validLabel(label),
                !label.unicodeScalars.contains(where: { $0 == "\u{2028}" || $0 == "\u{2029}" })
            else { return false }
            bytes += label.utf8.count
        }
        return bytes <= 65536
    }

    func present(_ read: @autoclosure () -> Opening?) -> Data? {
        guard !retired, active == nil, let opening = read(), fits(opening.profiles.labels) else {
            retire()
            return nil
        }
        revision = 1
        let frame = Frame(
            session: session, revision: revision, enabled: !opening.profiles.ids.isEmpty,
            profiles: opening.profiles.labels, selected: opening.selected)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 128 * 1024 else {
            retire()
            return nil
        }
        active = opening
        return data
    }

    func isCurrent(_ read: @autoclosure () -> Opening?) -> Bool {
        guard let active, read() == active else {
            retire()
            return false
        }
        return true
    }

    /// Nil profile denotes the fixed action (New Profile or No Website Rule).
    func resolve(_ bytes: Data, current: @autoclosure () -> Opening?) -> (Context, UUID?)? {
        guard isCurrent(current()), let active, !active.profiles.ids.isEmpty else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if kind == .space, bytes.elementsEqual((prefix + "new").utf8) {
            retire()
            return (active.context, nil)
        }
        let action = (prefix + (kind == .space ? "assign|" : "choose|")).utf8
        guard bytes.count <= action.count + 3, bytes.starts(with: action),
            let index = Int(String(decoding: bytes.dropFirst(action.count), as: UTF8.self)),
            bytes.dropFirst(action.count).elementsEqual(String(index).utf8)
        else { return nil }
        let offset = kind == .space ? 0 : 1
        let ids = active.profiles.ids
        guard index >= 0, index < ids.count + offset else { return nil }
        retire()
        guard index != active.selected else { return nil }
        return (active.context, index < offset ? nil : ids[index - offset])
    }
}
