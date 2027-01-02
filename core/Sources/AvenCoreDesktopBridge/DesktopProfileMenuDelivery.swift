import Foundation

/// Envelope and canonical ordinal shared by the checked sidebar menus.
enum DesktopCheckedMenu {
    static let noWebsiteRule = "No Website Rule"

    struct ProfileFrame: Encodable, Equatable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let enabled: Bool
        let profiles: [String]
        let selected: Int
    }

    static func fits(_ labels: [String], fixed: String?, separator: Bool, enclosingSeparators: Int = 0) -> Bool {
        guard (0...256).contains(enclosingSeparators) else { return false }
        let records = labels.count + (fixed == nil ? 0 : 1) + (separator ? 1 : 0) + enclosingSeparators
        guard records <= 256 else { return false }
        var bytes = 4 + 20 * records + (fixed?.utf8.count ?? 0) + 8
        for label in labels {
            guard label.utf8.count <= 256, DesktopProfilePicker.validLabel(label),
                !label.unicodeScalars.contains(where: { $0 == "\u{2028}" || $0 == "\u{2029}" })
            else { return false }
            bytes += label.utf8.count
        }
        return bytes <= 65536
    }

    static func index(_ bytes: Data, prefix: String) -> Int? {
        let action = prefix.utf8
        guard bytes.count <= action.count + 3, bytes.starts(with: action),
            let index = Int(String(decoding: bytes.dropFirst(action.count), as: UTF8.self)),
            index >= 0, bytes.dropFirst(action.count).elementsEqual(String(index).utf8)
        else { return nil }
        return index
    }
}

/// One checked profile menu. The host supplies fresh evidence before interpreting any action.
final class DesktopProfileMenuDelivery<Context: Equatable> {
    enum Kind { case space, website }

    struct Opening: Equatable {
        let profiles: DesktopSpaceAccess.Profiles
        let selected: Int
        let context: Context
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

    func present(_ read: @autoclosure () -> Opening?) -> Data? {
        presentation(read())?.bytes
    }

    func presentation(_ read: @autoclosure () -> Opening?) -> (frame: DesktopCheckedMenu.ProfileFrame, bytes: Data)? {
        let fixed = kind == .space ? "New Profile…" : DesktopCheckedMenu.noWebsiteRule
        guard !retired, active == nil, let opening = read(),
            DesktopCheckedMenu.fits(opening.profiles.labels, fixed: fixed, separator: kind == .space)
        else {
            retire()
            return nil
        }
        revision = 1
        let frame = DesktopCheckedMenu.ProfileFrame(
            session: session, revision: revision, enabled: !opening.profiles.ids.isEmpty,
            profiles: opening.profiles.labels, selected: opening.selected)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 128 * 1024 else {
            retire()
            return nil
        }
        active = opening
        return (frame, data)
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
        let action = prefix + (kind == .space ? "assign|" : "choose|")
        guard let index = DesktopCheckedMenu.index(bytes, prefix: action) else { return nil }
        let offset = kind == .space ? 0 : 1
        let ids = active.profiles.ids
        guard index < ids.count + offset else { return nil }
        retire()
        guard index != active.selected else { return nil }
        return (active.context, index < offset ? nil : ids[index - offset])
    }
}
