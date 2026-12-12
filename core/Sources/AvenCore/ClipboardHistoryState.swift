import Foundation

public struct ClipboardEntry: Identifiable, Equatable, Sendable {
    public enum Content: Equatable, Sendable { case text(String), image(Data), file(URL, identity: String) }
    public let id: UUID
    public let content: Content
    public let createdAt: Date
    public let expiresAt: Date?
    public let profileID: UUID?
    public var isTemporary: Bool { expiresAt != nil }
    public var text: String? { if case .text(let text) = content { return text }; return nil }
    package init(id: UUID, content: Content, createdAt: Date, expiresAt: Date?, profileID: UUID?) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.profileID = profileID
    }

    var cost: Int {
        switch content {
        case .text(let text): text.utf8.count;
        case .image(let bytes): bytes.count;
        case .file: 1024
        }
    }
}

package struct ClipboardHistoryState: Sendable {
    package private(set) var entries: [ClipboardEntry] = []
    package init() {}

    @discardableResult
    package mutating func insert(
        _ content: ClipboardEntry.Content, profile: UUID?, temporary: Bool, now: Date, id: UUID = UUID()
    ) -> ClipboardEntry {
        expire(now: now)
        entries.removeAll { $0.content == content && $0.profileID == profile }
        let entry = ClipboardEntry(
            id: id, content: content, createdAt: now,
            expiresAt: temporary ? now.addingTimeInterval(ClipboardPrivacy.temporaryLifetime) : nil,
            profileID: profile)
        entries.insert(entry, at: 0)
        var bytes = 0
        entries = Array(
            entries.prefix(50).prefix {
                bytes += $0.cost
                return bytes <= 48 * 1024 * 1024
            })
        return entry
    }

    package mutating func expire(now: Date) {
        entries.removeAll { $0.expiresAt.map { $0 <= now } == true }
    }
    package mutating func clear() { entries.removeAll() }
    package mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
    package mutating func removeProfiles(_ profiles: Set<UUID>) {
        entries.removeAll { $0.profileID.map(profiles.contains) == true }
    }
    package func visible(now: Date, isPrivate: Bool, isProfileAccessible: (UUID) -> Bool) -> [ClipboardEntry] {
        guard !isPrivate else { return [] }
        return entries.filter {
            ($0.expiresAt.map { $0 > now } ?? true) && ($0.profileID.map(isProfileAccessible) ?? true)
        }
    }
    package mutating func imageClassified(_ id: UUID, personal: Bool?, now: Date) {
        expire(now: now)
        guard personal == false, let index = entries.firstIndex(where: { $0.id == id }),
            case .image = entries[index].content
        else { return }
        let entry = entries[index]
        entries[index] = ClipboardEntry(
            id: entry.id, content: entry.content, createdAt: entry.createdAt, expiresAt: nil, profileID: entry.profileID
        )
    }
}
