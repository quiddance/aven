import Foundation
import Observation

/// The browser supplies a serialized, committed security origin. Never infer
/// permission from a typed URL, a display name, or an inherited CSS rule.
package struct SiteScriptKey: Hashable, Codable, Identifiable {
    package let profile: UUID
    package let origin: String

    package var id: Self { self }
    package var appearanceHost: String? { SiteTransparencyRule.normalizedHost(origin) }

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

// Each store belongs to one UI sequence (the native desktop workspace or the macOS main actor).
@Observable
package final class SiteScripts {
    package struct Entry: Equatable {
        package let key: SiteScriptKey
        package let code: String
        package let enabled: Bool
        fileprivate let revision: UUID
    }

    package enum Failure: Error { case invalid, stale, unavailable, full, revocationNotSaved }
    private struct Draft: Codable {
        let key: SiteScriptKey
        let code: String
        // Old drafts have no approval. Bind consent to the exact bytes, not just an enabled flag.
        let approval: Data?
    }

    private let fingerprint: ((Data) -> Data)?
    private let directory: URL?
    private var entries: [SiteScriptKey: Entry] = [:]
    package private(set) var pendingRevocations: Set<SiteScriptKey> = []
    private let maximumBytes = 4 * 1024 * 1024
    package private(set) var available = false

    // The platform supplies SHA-256, as in the collection adapter. This detects
    // a mismatched draft, not malicious writes to the local user's storage.
    private static func approvalInput(_ key: SiteScriptKey, _ code: String) -> Data {
        Data("aven-site-script-v1\0\(key.profile.uuidString)\0\(key.origin)\0\(code)".utf8)
    }

    // Existing clients without a fingerprint provider keep session-only approvals.
    // They must never silently rewrite a persistent approval from another client.
    package init(workspace: URL?, fingerprint: ((Data) -> Data)? = nil) {
        self.fingerprint = fingerprint
        directory = workspace?.appendingPathExtension("site-scripts")
        guard let directory else { return }
        let file = directory.appendingPathComponent("drafts.json")
        do {
            var loaded: [SiteScriptKey: Entry] = [:]
            for draft in try readDrafts(file) {
                let key = draft.key
                guard draft.approval == nil || fingerprint != nil else { return }
                let enabled = draft.approval.map { $0 == fingerprint?(Self.approvalInput(key, draft.code)) } ?? false
                loaded[key] = Entry(key: key, code: draft.code, enabled: enabled, revision: UUID())
            }
            entries = loaded
            available = true
        } catch { return }
    }

    private func readDrafts(_ file: URL) throws -> [Draft] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= maximumBytes else {
            throw Failure.full
        }
        let drafts = try JSONDecoder().decode([Draft].self, from: Data(contentsOf: file))
        var seen = Set<SiteScriptKey>()
        for draft in drafts {
            let key = draft.key
            guard SiteScriptKey(profile: key.profile, origin: key.origin) == key,
                Self.valid(draft.code), seen.insert(key).inserted
            else { throw Failure.invalid }
        }
        return drafts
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

    package enum RunDecision { case confirm, dispatch }

    package func runDecision(
        _ code: String, for key: SiteScriptKey, original: Entry?, confirmed: String? = nil
    ) throws -> RunDecision {
        guard available else { throw Failure.unavailable }
        guard entries[key] == original else { throw Failure.stale }
        guard Self.valid(code) else { throw Failure.invalid }
        let reviewed = confirmed ?? approvedCode(for: key)
        return reviewed?.utf8.elementsEqual(code.utf8) == true ? .dispatch : .confirm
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
            if fingerprint == nil {
                entries[key] = Entry(key: key, code: original.code, enabled: false, revision: UUID())
                return
            }
            next[key] = Entry(key: key, code: original.code, enabled: false, revision: UUID())
        case .delete:
            next[key] = nil
        }
        do {
            try save(next)
        } catch {
            // The session-only editor keeps a failed draft edit and its original revision.
            if case .saveDisabled = change, fingerprint == nil { throw error }
            // A failed revocation must block future loads in this process.
            // Report that the last durable approval may remain on disk.
            if let original, original.enabled || pendingRevocations.contains(key), next[key]?.enabled != true {
                entries[key] = Entry(key: key, code: original.code, enabled: false, revision: UUID())
                pendingRevocations.insert(key)
                throw Failure.revocationNotSaved
            }
            throw error
        }
        entries = next
    }

    package func removeProfile(_ id: UUID) throws {
        try prepareProfileRemoval(id)?()
    }

    // Clean up only this profile, even before the desktop hash adapter is attached.
    // Preserve other profiles’ exact stored approvals and pending session revocations.
    package func prepareProfileRemoval(_ id: UUID) throws -> (() throws -> Void)? {
        guard let directory else { throw Failure.unavailable }
        let file = directory.appendingPathComponent("drafts.json")
        let drafts = try readDrafts(file)
        let remaining = drafts.filter { $0.key.profile != id }
        guard remaining.count != drafts.count else {
            guard !entries.keys.contains(where: { $0.profile == id }) else { throw Failure.stale }
            return nil
        }
        let data = try JSONEncoder().encode(remaining)
        guard data.count <= maximumBytes else { throw Failure.full }
        return {
            try data.write(to: file, options: .atomic)
            self.entries = self.entries.filter { $0.key.profile != id }
            self.pendingRevocations = self.pendingRevocations.filter { $0.profile != id }
        }
    }

    private func save(_ next: [SiteScriptKey: Entry]) throws {
        guard let directory else { throw Failure.unavailable }
        let drafts = next.values.map { entry in
            Draft(
                key: entry.key, code: entry.code,
                approval: entry.enabled ? fingerprint?(Self.approvalInput(entry.key, entry.code)) : nil)
        }
        let data = try JSONEncoder().encode(drafts)
        guard data.count <= maximumBytes else { throw Failure.full }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: directory.appendingPathComponent("drafts.json"), options: .atomic)
        pendingRevocations.removeAll()
    }
}
