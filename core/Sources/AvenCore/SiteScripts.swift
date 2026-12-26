import Foundation
import Observation

/// The browser supplies a serialized, committed security origin. Never infer
/// permission from a typed URL, a display name, or an inherited CSS rule.
package struct SiteScriptKey: Hashable, Codable, Identifiable {
    package let profile: UUID
    package let origin: String

    package var id: Self { self }

    package init?(profile: UUID, origin: String) {
        guard origin.utf8.count <= 512, let url = URL(string: origin),
            url.scheme == "https", let host = url.host, !host.isEmpty,
            host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || ".-:[]".utf8.contains($0) }),
            url.port.map({ (1...65535).contains($0) && $0 != 443 }) ?? true,
            origin == "https://" + host + (url.port.map { ":\($0)" } ?? "")
        else { return nil }
        self.profile = profile
        self.origin = origin
    }
}

@MainActor @Observable
package final class SiteScripts {
    package struct Entry: Equatable {
        package let key: SiteScriptKey
        package let code: String
        package let enabled: Bool
        fileprivate let revision: UUID
    }

    package enum Failure: Error { case invalid, stale, unavailable, full }
    private struct Draft: Codable {
        let key: SiteScriptKey
        let code: String
    }

    // Only drafts reach disk. An approval lives in this regular browsing
    // session, bound to the exact revision the user confirmed.
    private let directory: URL?
    private var entries: [SiteScriptKey: Entry] = [:]
    private let maximumBytes = 4 * 1024 * 1024
    package private(set) var available = false

    package init(workspace: URL?) {
        directory = workspace?.appendingPathExtension("site-scripts")
        guard let directory else { return }
        let file = directory.appendingPathComponent("drafts.json")
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= maximumBytes else {
                    return
                }
                let drafts = try JSONDecoder().decode([Draft].self, from: Data(contentsOf: file))
                var loaded: [SiteScriptKey: Entry] = [:]
                for draft in drafts {
                    let key = draft.key
                    guard SiteScriptKey(profile: key.profile, origin: key.origin) == key,
                        Self.valid(draft.code), loaded[key] == nil
                    else { return }
                    loaded[key] = Entry(key: key, code: draft.code, enabled: false, revision: UUID())
                }
                entries = loaded
            }
            available = true
        } catch { return }
    }

    package static func valid(_ code: String) -> Bool {
        code.utf8.count <= 100_000 && !code.contains("\0")
            && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package func list(profile: UUID) -> [Entry] {
        entries.values.filter { $0.key.profile == profile }.sorted { $0.key.origin < $1.key.origin }
    }

    package func entry(for key: SiteScriptKey) -> Entry? { entries[key] }

    package func approvedCode(for key: SiteScriptKey) -> String? {
        guard let entry = entries[key], entry.enabled else { return nil }
        return entry.code
    }

    package enum Change {
        case saveDisabled(String)
        case confirmed(String)
        case disable
        case delete
    }

    package func apply(_ change: Change, to key: SiteScriptKey, replacing original: Entry?) throws {
        guard available else { throw Failure.unavailable }
        guard entries[key] == original else { throw Failure.stale }
        var next = entries
        switch change {
        case .confirmed(let code), .saveDisabled(let code):
            guard Self.valid(code) else { throw Failure.invalid }
            let enable: Bool
            if case .confirmed = change { enable = true } else { enable = false }
            next[key] = Entry(key: key, code: code, enabled: enable, revision: UUID())
        case .disable:
            guard let original else { throw Failure.stale }
            entries[key] = Entry(key: key, code: original.code, enabled: false, revision: UUID())
            return
        case .delete:
            // Revoke access even if the draft cannot be erased.
            if let original, original.enabled {
                entries[key] = Entry(key: key, code: original.code, enabled: false, revision: UUID())
            }
            next[key] = nil
        }
        try save(next)
        entries = next
    }

    package func removeProfile(_ id: UUID) throws {
        guard available else { throw Failure.unavailable }
        guard entries.values.contains(where: { $0.key.profile == id }) else { return }
        let remaining = entries.filter { $0.key.profile != id }
        try save(remaining)
        entries = remaining
    }

    private func save(_ next: [SiteScriptKey: Entry]) throws {
        guard let directory else { throw Failure.unavailable }
        let data = try JSONEncoder().encode(next.values.map { Draft(key: $0.key, code: $0.code) })
        guard data.count <= maximumBytes else { throw Failure.full }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: directory.appendingPathComponent("drafts.json"), options: .atomic)
    }
}
