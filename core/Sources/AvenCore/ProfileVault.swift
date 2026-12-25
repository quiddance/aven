import Foundation

/// A local backend encrypts the complete payload, including labels and site names.
package protocol ProfileVaultStorage: Sendable {
    func read(_ profile: UUID) throws -> Data?
    func write(_ data: Data, profile: UUID, hasPendingRemovals: Bool) throws
    func mayHaveRemovals(_ profile: UUID) -> Bool
    func markPending(_ profile: UUID) throws
}

package enum ProfileVaultError: Error { case invalid, unavailable, stale, duplicate, unsynchronized, unconfirmedCopy }

package struct ProfileFillPolicy: Sendable {
    package let logins: Bool
    package let contacts: Bool
    package let saveLogins: Bool
    package let payments: Bool
    package let automaticSignIn: Bool

    package var contactsOnly: Self { Self(["fillAddresses": contacts]) }

    package init(_ settings: [String: Any]) {
        logins = settings["passwordSuggestions"] as? Bool == true
        payments = settings["fillPaymentMethods"] as? Bool == true
        automaticSignIn = logins && settings["automaticSignIn"] as? Bool == true
        contacts = settings["fillAddresses"] as? Bool == true
        saveLogins = settings["offerToSavePasswords"] as? Bool == true
    }
}

/// Only the encrypted archive holds engine-specific record identities and revisions.
package struct VaultLink: Codable, Equatable, Sendable {
    package let engine: BrowserEngine
    package let key: String
    package let revision: String
    package let allowsSignIn: Bool
    package var pending = false

    package init?(engine: BrowserEngine, key: String, revision: String, allowsSignIn: Bool) {
        guard (1...160).contains(key.utf8.count), (1...160).contains(revision.utf8.count) else { return nil }
        self.engine = engine
        self.key = key
        self.revision = revision
        self.allowsSignIn = allowsSignIn
    }

    package func matches(_ other: Self) -> Bool { engine == other.engine && key == other.key }
}

package struct ProfileEntry: Identifiable, Equatable, Sendable {
    package let id: UUID
    package let profile: UUID
    package let site: String?
    package let label: String
    package let payment: Bool
    package let expired: Bool
    package let link: VaultLink?

    fileprivate func allowed(on host: String, policy: ProfileFillPolicy) -> Bool {
        if let site { return policy.logins && site == host }
        return payment ? policy.payments : policy.contacts
    }
}

/// Values are delivered only for the selection the user made. Replacements invalidate old selections.
package actor ProfileVault {
    private struct Record: Codable {
        let id: UUID
        let site: String?
        let label: String
        let fields: [String: String]
        var link: VaultLink?

        func entry(_ profile: UUID) -> ProfileEntry {
            ProfileEntry(
                id: id, profile: profile, site: site, label: label, payment: fields["cc-number"] != nil,
                expired: fields["cc-number"] != nil && ProfilePayment(fields) == nil, link: link)
        }
    }

    private struct Archive: Codable {
        let profile: UUID
        let version: Int
        var records: [Record]
        var removals: [VaultRemoval]?
    }

    private let storage: any ProfileVaultStorage
    // Only the owning actor writes this archive. Avoid reopening an idle vault on every visit.
    private var settled = Set<UUID>()
    private var creating: [UUID: UUID] = [:]
    private var nextReceipt = [UUID: UUID]()
    package static let contactKeys = [
        "name", "email", "tel", "address-line1", "address-line2", "address-level2", "address-level1", "postal-code",
        "country",
    ]

    package init(storage: any ProfileVaultStorage) { self.storage = storage }

    private func load(_ profile: UUID) throws -> Archive {
        guard let data = try storage.read(profile) else { return Archive(profile: profile, version: 1, records: []) }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.profile == profile, archive.version == 1 else { throw ProfileVaultError.unavailable }
        // Older or restored archives can lack the hint. Repair it only on an otherwise needed read.
        if archive.removals?.contains(where: \.pending) == true {
            settled.remove(profile)
            if !storage.mayHaveRemovals(profile) { try? storage.markPending(profile) }
        }
        return archive
    }

    private func commit(_ archive: Archive) throws {
        // Replacements receive fresh IDs. Never delete or replace the record between native
        // admission and confirmation, including from a different window.
        if let entry = creating[archive.profile], !archive.records.contains(where: { $0.id == entry }) {
            throw ProfileVaultError.stale
        }
        let data = try JSONEncoder().encode(archive)
        guard archive.records.count <= 10_000, data.count <= 16 * 1024 * 1024 else { throw ProfileVaultError.invalid }
        let pending = archive.removals?.contains(where: \.pending) == true
        try storage.write(data, profile: archive.profile, hasPendingRemovals: pending)
        if pending {
            settled.remove(archive.profile)
        } else {
            settled.insert(archive.profile)
        }
    }

    package func entries(_ profile: UUID) throws -> [ProfileEntry] {
        try load(profile).records.map { $0.entry(profile) }
    }

    package func choices(_ profile: UUID, url: URL, policy: ProfileFillPolicy, includeRenewals: Bool = false) throws
        -> [ProfileEntry]
    {
        guard let host = ProfileSite.host(url), policy.logins || policy.contacts || policy.payments else { return [] }
        return try load(profile).records.compactMap { record in
            let entry = record.entry(profile)
            guard entry.allowed(on: host, policy: policy), !entry.expired || (includeRenewals && entry.link != nil)
            else { return nil }
            return entry
        }
    }

    package func fill(
        _ choice: ProfileEntry, profile: UUID, url: URL, policy: ProfileFillPolicy,
        deliver: @MainActor @Sendable ([String: String]) -> Void
    ) async throws {
        guard choice.profile == profile, let host = ProfileSite.host(url), choice.allowed(on: host, policy: policy),
            let record = try load(profile).records.first(where: { $0.id == choice.id }),
            record.entry(profile) == choice, !choice.payment || ProfilePayment(record.fields) != nil,
            !Task.isCancelled
        else { throw ProfileVaultError.stale }
        var fields = record.fields
        if choice.payment, let card = ProfilePayment(fields) {
            fields["cc-exp"] = card.month + "/" + card.year.suffix(2)
        }
        await deliver(fields)
    }

    private static func login(_ url: URL, username: String, password: String) -> Record? {
        guard let host = ProfileSite.host(url), username.utf8.count <= 1024, (1...8192).contains(password.utf8.count),
            !username.contains(where: { $0.isNewline }), !username.contains("\0"), !password.contains("\0")
        else { return nil }
        return Record(id: UUID(), site: host, label: username, fields: ["username": username, "password": password])
    }

    // A user-approved transfer is a compare-and-swap against the listing they saw.
    // A late selection can neither replace an intervening edit nor recreate a removed entry.
    package func adopt(
        profile: UUID, url: URL, fields: [String: String], link: VaultLink,
        replacing previous: ProfileEntry?, policy: ProfileFillPolicy
    ) throws -> ProfileEntry {
        guard !link.pending, ProfileSite.host(url) != nil else { throw ProfileVaultError.invalid }
        var record: Record
        if fields["cc-number"] != nil {
            guard policy.payments, let card = ProfilePayment(fields) else { throw ProfileVaultError.invalid }
            record = Record(id: UUID(), site: nil, label: card.label, fields: card.fields)
        } else {
            guard policy.logins, policy.saveLogins, Set(fields.keys) == ["username", "password"],
                let username = fields["username"], let password = fields["password"],
                let login = Self.login(url, username: username, password: password)
            else { throw ProfileVaultError.invalid }
            record = login
        }
        record.link = link
        var archive = try load(profile)
        guard
            archive.removals?.contains(where: {
                $0.link.matches(link) && ($0.pending || $0.link.revision == link.revision)
            }) != true
        else { throw ProfileVaultError.stale }
        let matching = archive.records.firstIndex { candidate in
            if let site = record.site {
                return candidate.site == site && candidate.label.utf8.elementsEqual(record.label.utf8)
            }
            return candidate.fields["cc-number"] == record.fields["cc-number"]
        }
        if let previous {
            guard previous.profile == profile, let old = previous.link, old.matches(link), !old.pending,
                let index = matching, archive.records[index].entry(profile) == previous
            else { throw ProfileVaultError.stale }
            archive.records[index] = record
        } else {
            guard matching == nil, !archive.records.contains(where: { $0.link?.matches(link) == true })
            else { throw ProfileVaultError.duplicate }
            archive.records.append(record)
        }
        try Task.checkCancellation()
        try commit(archive)
        return record.entry(profile)
    }

    package func createSuggestion(
        for entry: ProfileEntry, write: @MainActor @Sendable () async -> VaultLink?
    ) async throws {
        guard entry.link == nil, entry.payment || entry.site != nil, creating[entry.profile] == nil,
            try entries(entry.profile).contains(entry)
        else { throw ProfileVaultError.stale }
        creating[entry.profile] = entry.id
        defer { creating[entry.profile] = nil }
        guard !Task.isCancelled, let link = await write() else { throw ProfileVaultError.unconfirmedCopy }
        try attach(link, to: entry)
    }

    // Only associate a provider's confirmed creation with the exact input that was saved.
    // A newer edit, an existing link or a pending deletion wins over a delayed acknowledgement.
    package func attach(_ link: VaultLink, to entry: ProfileEntry) throws {
        guard entry.link == nil, !link.pending, entry.payment || entry.site != nil else {
            throw ProfileVaultError.invalid
        }
        var archive = try load(entry.profile)
        guard let index = archive.records.firstIndex(where: { $0.entry(entry.profile) == entry }),
            !archive.records.contains(where: { $0.link?.matches(link) == true }),
            archive.removals?.contains(where: {
                $0.link.matches(link) && ($0.pending || $0.link.revision == link.revision)
            }) != true
        else { throw ProfileVaultError.stale }
        archive.records[index].link = link
        try commit(archive)
    }

    // Only the exact committed edit may acknowledge a replica write.
    package func acknowledge(_ entry: ProfileEntry, revision: String) throws {
        guard let pending = entry.link, pending.pending,
            let link = VaultLink(
                engine: pending.engine, key: pending.key, revision: revision, allowsSignIn: pending.allowsSignIn)
        else { throw ProfileVaultError.invalid }
        var archive = try load(entry.profile)
        guard let index = archive.records.firstIndex(where: { $0.entry(entry.profile) == entry }) else {
            throw ProfileVaultError.stale
        }
        archive.records[index].link = link
        try commit(archive)
    }

    @discardableResult
    package func saveLogin(
        profile: UUID, url: URL, username: String, password: String, replace: Bool, policy: ProfileFillPolicy
    ) throws -> ProfileEntry {
        guard policy.saveLogins, var record = Self.login(url, username: username, password: password),
            let host = record.site
        else { throw ProfileVaultError.invalid }
        var archive = try load(profile)
        if let index = archive.records.firstIndex(where: {
            $0.site == host && $0.label.utf8.elementsEqual(username.utf8)
        }) {
            guard replace else { throw ProfileVaultError.duplicate }
            record.link = archive.records[index].link
            record.link?.pending = true
            archive.records[index] = record
        } else {
            archive.records.append(record)
        }
        try commit(archive)
        return record.entry(profile)
    }

    package func saveContact(profile: UUID, fields: [String: String], policy: ProfileFillPolicy) throws {
        let fields = fields.filter { !$0.value.isEmpty }
        guard policy.contacts,
            let label = fields["name"] ?? fields["email"] ?? fields["tel"] ?? fields["address-line1"],
            fields.allSatisfy({
                Self.contactKeys.contains($0.key) && $0.value.utf8.count <= 1024 && !$0.value.contains("\0")
            })
        else { throw ProfileVaultError.invalid }
        var archive = try load(profile)
        guard !archive.records.contains(where: { $0.site == nil && $0.fields == fields }) else { return }
        archive.records.append(Record(id: UUID(), site: nil, label: label, fields: fields))
        try commit(archive)
    }

    @discardableResult
    package func savePayment(profile: UUID, fields: [String: String], policy: ProfileFillPolicy) throws -> ProfileEntry
    {
        guard policy.payments, let card = ProfilePayment(fields) else { throw ProfileVaultError.invalid }
        var archive = try load(profile)
        var record = Record(id: UUID(), site: nil, label: card.label, fields: card.fields)
        if let index = archive.records.firstIndex(where: { $0.fields["cc-number"] == card.number }) {
            record.link = archive.records[index].link
            record.link?.pending = true
            archive.records[index] = record
        } else {
            archive.records.append(record)
        }
        try commit(archive)
        return record.entry(profile)
    }

    @discardableResult
    package func remove(_ choice: ProfileEntry, profile: UUID) throws -> VaultRemoval? {
        guard choice.profile == profile else { throw ProfileVaultError.stale }
        var archive = try load(profile)
        guard let index = archive.records.firstIndex(where: { $0.entry(profile) == choice }) else {
            throw ProfileVaultError.stale
        }
        archive.records.remove(at: index)
        let removal = choice.link.flatMap { link in
            link.pending
                ? nil : VaultRemoval(id: choice.id, profile: profile, site: choice.site, link: link, pending: true)
        }
        if let removal { remember(removal, in: &archive) }
        try commit(archive)
        return removal
    }

    private func remember(_ removal: VaultRemoval, in archive: inout Archive) {
        var receipts = archive.removals ?? []
        receipts.removeAll { $0.id == removal.id }
        receipts.append(removal)
        // Bound old acknowledgements. Never discard a pending deletion.
        archive.removals = receipts.filter(\.pending) + receipts.filter { !$0.pending }.suffix(1000)
    }

    package func removals(_ profile: UUID) throws -> [VaultRemoval] {
        try load(profile).removals ?? []
    }

    // Limit work per navigation and rotate past unavailable records, even as earlier requests finish.
    package func removalBatch(_ profile: UUID, engine: BrowserEngine) throws -> [VaultRemoval] {
        guard !settled.contains(profile), storage.mayHaveRemovals(profile) else { return [] }
        let pending = try removals(profile).filter(\.pending)
        if pending.isEmpty { settled.insert(profile) }
        let eligible = pending.filter { $0.profile == profile && $0.link.engine == engine }
        guard !eligible.isEmpty else { return [] }
        let start = eligible.firstIndex { $0.id == nextReceipt[profile] } ?? 0
        let count = min(4, eligible.count)
        nextReceipt[profile] = eligible[(start + count) % eligible.count].id
        return (0..<count).map { eligible[(start + $0) % eligible.count] }
    }

    // A verified conflicting revision retires the old request without removing the new item.
    package func finishRemoval(_ removal: VaultRemoval) throws {
        var archive = try load(removal.profile)
        guard removal.pending, archive.removals?.contains(removal) == true else { return }
        var finished = removal
        finished.pending = false
        remember(finished, in: &archive)
        try commit(archive)
    }

    // An explicit engine removal includes the identity and revision that were deleted.
    // An empty search result, filtered suggestion list or unreachable engine is never a deletion.
    @discardableResult
    package func removedByEngine(_ engine: BrowserEngine, key: String, revision: String, profile: UUID) throws -> Bool {
        var archive = try load(profile)
        func matches(_ link: VaultLink) -> Bool {
            link.engine == engine && link.key == key && link.revision == revision && !link.pending
        }
        if var receipt = archive.removals?.first(where: { $0.pending && matches($0.link) }) {
            receipt.pending = false
            remember(receipt, in: &archive)
        } else if let index = archive.records.firstIndex(where: { $0.link.map(matches) == true }),
            let link = archive.records[index].link
        {
            let record = archive.records.remove(at: index)
            remember(
                VaultRemoval(id: record.id, profile: profile, site: record.site, link: link, pending: false),
                in: &archive)
        } else {
            return false
        }
        try commit(archive)
        return true
    }
}

extension ProfileVault {
    private struct Account: Hashable {
        let host: String
        let username: Data
    }

    package func importTransfer(_ batch: ProfileVaultTransfer, profile: UUID, policy: ProfileFillPolicy) throws
        -> ProfileImportSummary
    {
        var archive = try load(profile)
        var logins = Set(
            archive.records.compactMap { record in
                record.site.map { Account(host: $0, username: Data(record.label.utf8)) }
            })
        var numbers = Set(archive.records.compactMap { $0.fields["cc-number"] })
        let before = archive.records.count
        for item in batch.items {
            try Task.checkCancellation()
            switch item {
            case .login(let url, let username, let password):
                guard policy.saveLogins, let record = Self.login(url, username: username, password: password),
                    let host = record.site, logins.insert(Account(host: host, username: Data(username.utf8))).inserted
                else { continue }
                archive.records.append(record)
            case .payment(let candidate):
                guard policy.payments, let card = ProfilePayment(candidate.fields), numbers.insert(card.number).inserted
                else { continue }
                archive.records.append(Record(id: UUID(), site: nil, label: card.label, fields: card.fields))
            }
        }
        let imported = archive.records.count - before
        try Task.checkCancellation()
        if imported > 0 { try commit(archive) }
        return ProfileImportSummary(imported: imported, skipped: batch.count - imported)
    }

    package func importLogins(file: URL, profile: UUID, policy: ProfileFillPolicy) throws -> ProfileImportSummary {
        guard file.isFileURL, policy.saveLogins else { throw ProfileVaultError.unavailable }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: ProfileLoginImport.byteLimit + 1) else {
            throw ProfileDataImportError.invalidFile
        }
        return try importLogins([data], profile: profile, policy: policy)
    }

    package func importLogins(_ batches: [Data], profile: UUID, policy: ProfileFillPolicy) throws
        -> ProfileImportSummary
    {
        guard policy.saveLogins else { throw ProfileVaultError.unavailable }
        var archive = try load(profile)
        var existing = Set(
            archive.records.compactMap { record in
                record.site.map { Account(host: $0, username: Data(record.label.utf8)) }
            })
        var (count, imported, bytes) = (0, 0, 0)
        for data in batches {
            bytes += data.count
            guard bytes <= ProfileLoginImport.byteLimit else { throw WorkspaceMigrationError.oversizedFile }
            try ProfileLoginImport.read(data) { address, username, password in
                count += 1
                guard count <= 10_000 else { throw WorkspaceMigrationError.oversizedFile }
                guard address.utf8.count <= 8192, let url = URL(string: address),
                    let record = Self.login(url, username: username, password: password), let host = record.site,
                    existing.insert(Account(host: host, username: Data(username.utf8))).inserted
                else { return }
                archive.records.append(record)
                imported += 1
            }
        }
        try Task.checkCancellation()
        if imported > 0 { try commit(archive) }
        return ProfileImportSummary(imported: imported, skipped: count - imported)
    }
}
