import Foundation

/// Only opaque cookie identities and replica membership survive a restart.
package struct CookieJournal: Codable, Equatable {
    package private(set) var linked: Set<String> = []
    package fileprivate(set) var disputed = false
    fileprivate var installing: String?
    fileprivate var destination: BrowserEngine?
    private var members: [String: Set<BrowserEngine>]?
    package private(set) var revoked: Set<String> = []

    package init() {}

    // Old journals predate explicit membership. They only ever had these two stores.
    fileprivate func owners(_ key: String) -> Set<BrowserEngine> {
        guard linked.contains(key) else { return [] }
        return members?[key] ?? [.chromium, .webKit]
    }

    var engines: Set<BrowserEngine> {
        var result = Set(linked.flatMap { owners($0) })
        if let destination { result.insert(destination) }
        return result
    }

    fileprivate mutating func acknowledge(_ key: String, owners: Set<BrowserEngine>) {
        linked.insert(key)
        if members == nil { members = [:] }
        members?[key] = owners
    }

    fileprivate mutating func revoke(_ key: String) {
        guard linked.contains(key) else { return }
        if installing == key && destination == nil {
            // A pre-membership journal did not say which end initiated a copy.
            disputed = true
            return
        }
        if installing == key {
            installing = nil
            destination = nil
        }
        revoked.insert(key)
    }

    var valid: Bool {
        linked.count <= 512 && revoked.isSubset(of: linked)
            && (installing.map { linked.contains($0) && !revoked.contains($0) } ?? (destination == nil))
            && (members ?? [:]).allSatisfy { linked.contains($0.key) && !$0.value.isEmpty }
            && linked.allSatisfy { $0.utf8.count == 64 && $0.allSatisfy(\.isHexDigit) }
    }

    mutating func detach(_ engine: BrowserEngine) {
        if destination == engine { installing = nil; destination = nil }
        for key in linked {
            let remaining = owners(key).subtracting([engine])
            if remaining.isEmpty {
                linked.remove(key)
                revoked.remove(key)
                members?[key] = nil
                if installing == key { installing = nil; destination = nil }
            } else {
                acknowledge(key, owners: remaining)
            }
        }
    }

    fileprivate mutating func forgetRevocations() {
        for key in revoked { members?[key] = nil }
        linked.subtract(revoked)
        revoked.removeAll()
    }
}

/// Version and compatibility metadata scoped to a single host. No cookie material.
package struct ProfileCookieSnapshot {
    package let revision: UInt
    package let versions: [String: String]
    package let policies: [String: String]
    package let excluded: Set<String>

    package init(
        revision: UInt, versions: [String: String], policies: [String: String] = [:], excluded: Set<String> = []
    ) {
        self.revision = revision
        self.versions = versions
        self.policies = policies
        self.excluded = excluded
    }
}

/// One verified mutation at a time across the complete set of registered engines.
package struct ProfileCookieCoordinator {
    package enum Step: Equatable {
        case settled, conflict
        case copy(String, from: BrowserEngine, to: BrowserEngine)
        case delete(String, from: BrowserEngine)
    }
    private struct Transfer {
        let key: String
        let version: String
        let sources: Set<BrowserEngine>
        let target: BrowserEngine
    }

    package private(set) var journal: CookieJournal
    private struct Progress {
        var expected: [BrowserEngine: String]
        var desired: String
    }

    private var progress: [String: Progress] = [:]
    private var pending: Transfer?

    package init(_ journal: CookieJournal = CookieJournal()) { self.journal = journal }

    package mutating func deleted(_ key: String, by engine: BrowserEngine) {
        if journal.owners(key).contains(engine) {
            journal.revoke(key)
        }
    }

    package mutating func reconcile(
        _ snapshots: [BrowserEngine: ProfileCookieSnapshot], allowNewSignIn: Bool = false
    ) -> Step {
        let engines = Set(snapshots.keys)
        guard !engines.isEmpty, journal.engines.isSubset(of: engines),
            snapshots.values.allSatisfy({ $0.revision > 0 })
        else { return .conflict }
        if engines.count == 1 && journal == CookieJournal() { return .settled }
        let keys = journal.linked.union(snapshots.values.flatMap { $0.versions.keys })
        var blockedOwners: Set<String> = []
        var copies: [Transfer] = []
        let write = pending
        pending = nil
        var conflict = false
        for key in keys.sorted() {
            let rows = snapshots.compactMapValues { $0.versions[key] }
            let present = Set(rows.keys)
            var owners = journal.owners(key)
            let blocked = Set(snapshots.filter { $0.value.excluded.contains(key) }.keys)
            let policies = Set(present.map { snapshots[$0]?.policies[key] ?? "" })
            if journal.installing == key && journal.destination == nil {
                // A legacy first copy can be acknowledged only on complete agreement.
                guard !journal.disputed, owners.isSubset(of: present), Set(rows.values).count == 1,
                    policies.count == 1, blocked.isEmpty
                else {
                    journal.disputed = true
                    continue
                }
                journal.installing = nil
                journal.acknowledge(key, owners: owners)
            }
            if policies.count > 1 || !blocked.isEmpty {
                // An unrelated adapter must neither join a disputed account nor
                // prevent logout between compatible, previously verified owners.
                if !blocked.union(present).isSubset(of: owners) { journal.disputed = true }
                let ownerPolicies = Set(present.intersection(owners).map { snapshots[$0]?.policies[key] ?? "" })
                if ownerPolicies.count > 1 || !blocked.isDisjoint(with: owners) {
                    blockedOwners.insert(key)
                } else if !owners.isSubset(of: present) {
                    journal.revoke(key)
                }
                conflict = true
                continue
            }
            let verified = write.flatMap { transfer in
                transfer.key == key && rows[transfer.target] == transfer.version ? transfer.target : nil
            }
            if journal.revoked.contains(key) {
                // Logout may precede the acknowledgement. Only erase an exact echo.
                if let verified { journal.acknowledge(key, owners: owners.union([verified])) }
                continue
            }
            if journal.disputed && owners.isEmpty { continue }
            if journal.installing == key {
                if let target = journal.destination {
                    // A pending destination can acquire an independent login. It becomes
                    // an owner only on verified echo or agreement with all known owners.
                    let agrees =
                        rows[target].map { version in
                            owners.allSatisfy { rows[$0] == version }
                        } ?? false
                    if verified == target || agrees {
                        owners.insert(target)
                        journal.acknowledge(key, owners: owners)
                    } else if rows[target] != nil {
                        journal.disputed = true
                    } else if owners.isSubset(of: present) {
                        // Destination rejected the first copy. Preserve the source.
                        conflict = true
                        continue
                    }
                }
                journal.installing = nil
                journal.destination = nil
            }
            if !owners.isSubset(of: present) { journal.revoke(key); continue }
            if journal.disputed { continue }
            if let write, write.key == key, rows[write.target] == write.version {
                // Acknowledgement advances only the participants of this write. Other
                // engines can still legitimately report the previous version.
                var state = progress[key] ?? Progress(expected: [:], desired: write.version)
                for engine in write.sources.union([write.target]) { state.expected[engine] = write.version }
                state.desired = write.version
                progress[key] = state
            }
            let versions = Set(rows.values)
            if versions.count == 1, present == engines, let version = versions.first {
                progress[key] = Progress(expected: rows, desired: version)
                journal.acknowledge(key, owners: engines)
                continue
            }
            var candidates = versions
            if versions.count > 1, let state = progress[key] {
                candidates = Set(rows.filter { state.expected[$0.key] != $0.value }.values)
                if candidates.isEmpty { candidates.insert(state.desired) }
            }
            guard candidates.count == 1, let version = candidates.first else {
                if owners.isEmpty || !present.isSubset(of: owners) { journal.disputed = true }
                conflict = true
                continue
            }
            let sources = Set(rows.filter { $0.value == version }.keys)
            // A newly registered engine with a different existing account has no baseline.
            if versions.count > 1 && !sources.isSubset(of: owners) {
                journal.disputed = true
                continue
            }
            if let target = engines.subtracting(sources).min() {
                copies.append(Transfer(key: key, version: version, sources: sources, target: target))
            }
        }
        // No single replica carries the proposed state. Avoid merging different accounts.
        let sources = copies.reduce(engines) { $0.intersection($1.sources) }
        if sources.isEmpty { journal.disputed = true }
        for key in journal.revoked.sorted() where !blockedOwners.contains(key) {
            progress[key] = nil
            let owners = journal.owners(key)
            if engines.subtracting(owners).contains(where: { snapshots[$0]?.versions[key] != nil }) {
                journal.disputed = true
            }
            if let target = owners.sorted().first(where: { snapshots[$0]?.versions[key] != nil }) {
                return .delete(key, from: target)
            }
        }
        guard !conflict, !journal.disputed else { return .conflict }
        if allowNewSignIn { journal.forgetRevocations() }
        guard let transfer = copies.first, let source = sources.min() else { return .settled }
        let key = transfer.key
        let owners = journal.owners(key).union(transfer.sources)
        if !owners.contains(transfer.target) {
            journal.installing = key
            journal.destination = transfer.target
        }
        journal.acknowledge(key, owners: owners)
        pending = transfer
        return .copy(key, from: source, to: transfer.target)
    }
}
