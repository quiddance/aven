import Foundation
import XCTest
@testable import AvenCore

private final class FixtureStorage: ProfileVaultStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: [UUID: Data] = [:]
    func read(_ profile: UUID) throws -> Data? { lock.withLock { data[profile] } }
    func mayHaveRemovals(_ profile: UUID) -> Bool { true }
    func markPending(_ profile: UUID) throws {}
    func write(_ value: Data, profile: UUID, hasPendingRemovals: Bool = false) throws {
        lock.withLock { data[profile] = value }
    }
}

@MainActor
final class ProfileVaultTests: XCTestCase {
    private let id = UUID()
    private let url = URL(string: "https://watch.example.test/signin")!
    private let allow = ProfileFillPolicy([
        "passwordSuggestions": true, "offerToSavePasswords": true, "fillAddresses": true,
    ])
    private let deny = ProfileFillPolicy([:])

    func testLoginSelectionsRequireExactHostProfileAndCurrentRevision() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        try await vault.saveLogin(
            profile: id, url: url, username: "demo", password: "fixture", replace: false, policy: allow)
        let reopened = ProfileVault(storage: storage)
        let entries = try await reopened.choices(id, url: url, policy: allow)
        let entry = try XCTUnwrap(entries.first)
        for address in [
            "https://example.test", "https://watch.example.test:8443", "http://watch.example.test",
            "https://watch.example.test.evil.test", "https://u@watch.example.test",
        ] {
            let other = try XCTUnwrap(URL(string: address))
            let rows = try await reopened.choices(id, url: other, policy: allow)
            XCTAssertTrue(rows.isEmpty)
            do {
                try await reopened.fill(entry, profile: id, url: other, policy: allow) { _ in XCTFail("Wrong site") }
                XCTFail("Accepted wrong site")
            } catch ProfileVaultError.stale {}
        }
        do {
            try await vault.fill(entry, profile: UUID(), url: url, policy: allow) { _ in XCTFail("Wrong profile") }
            XCTFail("Accepted wrong profile")
        } catch ProfileVaultError.stale {}
        try await vault.saveLogin(
            profile: id, url: url, username: "demo", password: "new", replace: true, policy: allow)
        do {
            try await vault.fill(entry, profile: id, url: url, policy: allow) { _ in XCTFail("Stale selection") }
            XCTFail("Accepted stale selection")
        } catch ProfileVaultError.stale {}
    }

    func testAddressPolicyAndDeletion() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        do {
            try await vault.saveContact(profile: id, fields: ["name": "A", "password": "B"], policy: allow)
            XCTFail("Unexpected field")
        } catch ProfileVaultError.invalid {}
        try await vault.saveContact(profile: id, fields: ["name": "Test", "postal-code": "123"], policy: allow)
        let rows = try await vault.choices(id, url: url, policy: allow)
        let entry = try XCTUnwrap(rows.first)
        let hidden = try await vault.choices(id, url: url, policy: deny)
        XCTAssertTrue(hidden.isEmpty)
        try await vault.fill(entry, profile: id, url: url, policy: allow) { fields in
            XCTAssertEqual(fields["postal-code"], "123")
        }
        try await vault.remove(entry, profile: id)
        let remaining = try await vault.entries(id)
        XCTAssertTrue(remaining.isEmpty)
        do {
            try await vault.fill(entry, profile: id, url: url, policy: allow) { _ in XCTFail("Deleted selection") }
            XCTFail("Accepted deleted entry")
        } catch ProfileVaultError.stale {}
    }

    func testCSVIsAtomicWithQuotedFieldsAndNoOverwrites() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let csv = Data(
            """
            name,url,username,password,notes
            site,https://watch.example.test/a,"test,user","one""two",test
            site,https://watch.example.test/b,"test,user",replacement,
            site,http://watch.example.test,other,skipped,
            """.utf8)
        let result = try await vault.importLogins([csv], profile: id, policy: allow)
        XCTAssertEqual(result, ProfileImportSummary(imported: 1, skipped: 2))
        let rows = try await vault.entries(id)
        let entry = try XCTUnwrap(rows.first)
        XCTAssertEqual(entry.label, "test,user")
        try await vault.fill(entry, profile: id, url: url, policy: allow) { fields in
            XCTAssertTrue(fields["password"] == "one\"two")
        }
        let other = UUID()
        do {
            _ = try await vault.importLogins(
                [csv, Data("url,username,password\nx,y,\"".utf8)], profile: other, policy: allow)
            XCTFail("Accepted malformed export")
        } catch ProfileDataImportError.invalidFile {}
        let untouched = try await vault.entries(other)
        XCTAssertTrue(untouched.isEmpty)
        do {
            _ = try await vault.importLogins([csv], profile: other, policy: deny)
            XCTFail("Disabled import")
        } catch ProfileVaultError.unavailable {}
    }
}

extension ProfileVaultTests {
    private var card: [String: String] {
        ["cc-name": "Test Person", "cc-number": "4242 4242 4242 4242", "cc-exp-month": "9", "cc-exp-year": "2099"]
    }

    func testPaymentValidationAndMaskedSelection() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let cards = ProfileFillPolicy(["fillPaymentMethods": true])
        try await vault.savePayment(profile: id, fields: card, policy: cards)
        let reopened = ProfileVault(storage: storage)
        let rows = try await reopened.entries(id)
        let entry = try XCTUnwrap(rows.first)
        XCTAssertTrue(entry.payment)
        XCTAssertEqual(entry.label, "•••• 4242 · 09/99")
        let hidden = try await vault.choices(id, url: url, policy: allow)
        XCTAssertTrue(hidden.isEmpty)
        let separate = try await reopened.entries(UUID())
        XCTAssertTrue(separate.isEmpty)
        do {
            try await vault.fill(entry, profile: id, url: url, policy: deny) { _ in XCTFail("Disabled card") }
            XCTFail("Ignored policy")
        } catch ProfileVaultError.stale {}
        try await reopened.fill(entry, profile: id, url: url, policy: cards) { fields in
            XCTAssertTrue(fields["cc-number"] == "4242424242424242")
            XCTAssertEqual(fields["cc-exp-month"], "09")
            XCTAssertNil(fields["cc-csc"])
        }
        var replacement = card
        replacement["cc-exp-month"] = "10"
        try await reopened.savePayment(profile: id, fields: replacement, policy: cards)
        let updated = try await vault.entries(id)
        XCTAssertEqual(updated.count, 1)
        XCTAssertNotEqual(updated.first?.id, entry.id)
        do {
            try await vault.fill(entry, profile: id, url: url, policy: cards) { _ in XCTFail("Old card") }
            XCTFail("Stale card was selectable")
        } catch ProfileVaultError.stale {}
    }

    func testInvalidPaymentsAndSecurityCodesAreNeverSaved() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let cards = ProfileFillPolicy(["fillPaymentMethods": true])
        for (field, value) in [
            ("cc-number", "4242424242424243"), ("cc-number", "1111"), ("cc-number", "0000000000000000"),
            ("cc-exp-month", "13"), ("cc-exp-month", "0"), ("cc-exp-year", "2001"), ("cc-csc", "123"), ("pin", "1234"),
        ] {
            var fields = card
            fields[field] = value
            do {
                try await vault.savePayment(profile: id, fields: fields, policy: cards)
                XCTFail("Unexpected payment record")
            } catch ProfileVaultError.invalid {}
        }
        do {
            try await vault.savePayment(profile: id, fields: card, policy: deny)
            XCTFail("Disabled save")
        } catch ProfileVaultError.invalid {}
        let result = try await vault.entries(id)
        XCTAssertTrue(result.isEmpty)
    }

    func testExplicitProfileSignInAndPaymentChoicesSurviveRestartAndRespectPolicy() throws {
        var preferences = ProfileAutofillPreferences()
        let snapshot: [String: Any] = [
            "automaticSignIn": true, "fillPaymentMethods": true, "passwordSuggestions": true,
        ]
        XCTAssertFalse(ProfileFillPolicy(preferences.effective(snapshot)).automaticSignIn)
        var managed = snapshot
        managed["managedAutofillSettings"] = ["automaticSignIn"]
        XCTAssertFalse(preferences.set("automaticSignIn", enabled: true, snapshot: managed))
        XCTAssertFalse(preferences.automaticSignIn)
        XCTAssertTrue(preferences.set("automaticSignIn", enabled: true, snapshot: snapshot))
        XCTAssertTrue(preferences.set("fillPaymentMethods", enabled: false, snapshot: snapshot))
        var local = LocalEngineProfiles()
        local.setAutofill(preferences, for: id)
        let decoded = try JSONDecoder().decode(LocalEngineProfiles.self, from: JSONEncoder().encode(local))
        let saved = decoded.autofill(id)
        let policy = ProfileFillPolicy(saved.effective(snapshot))
        XCTAssertTrue(policy.automaticSignIn)
        XCTAssertFalse(policy.payments)
        XCTAssertFalse(decoded.autofill(UUID()).automaticSignIn)
        let disabled = ProfileFillPolicy(saved.effective(["automaticSignIn": false, "passwordSuggestions": true]))
        XCTAssertTrue(disabled.automaticSignIn)
        XCTAssertFalse(ProfileFillPolicy(saved.effective(managed)).automaticSignIn)
        XCTAssertFalse(ProfileFillPolicy(saved.effective(["automaticSignIn": true])).automaticSignIn)
    }
}

extension ProfileVaultTests {
    func testAdoptedLoginSurvivesWithoutProviderAndRejectsDelayedUpdates() async throws {
        let storage = FixtureStorage()
        let original = ProfileVault(storage: storage)
        let old = try XCTUnwrap(VaultLink(engine: .chromium, key: "login:17", revision: "1", allowsSignIn: false))
        let new = try XCTUnwrap(VaultLink(engine: .chromium, key: old.key, revision: "2", allowsSignIn: false))
        let fields = ["username": "fixture", "password": "one"]
        let choice = try await original.adopt(
            profile: id, url: url, fields: fields, link: old,
            replacing: nil, policy: allow)
        let vault = ProfileVault(storage: storage)
        let reopened = try await vault.choices(id, url: url, policy: allow)
        XCTAssertEqual(reopened, [choice])
        try await vault.fill(choice, profile: id, url: url, policy: allow) { XCTAssertEqual($0, fields) }
        let next = ["username": "fixture", "password": "two"]
        let updated = try await vault.adopt(
            profile: id, url: url, fields: next, link: new, replacing: choice, policy: allow)
        try await vault.fill(updated, profile: id, url: url, policy: allow) { XCTAssertEqual($0, next) }
        do {
            _ = try await vault.adopt(
                profile: id, url: url, fields: fields, link: old, replacing: choice, policy: allow)
            XCTFail("A late update replaced the current entry")
        } catch ProfileVaultError.stale {}
        try await vault.remove(updated, profile: id)
        do {
            _ = try await vault.adopt(
                profile: id, url: url, fields: fields, link: old, replacing: updated, policy: allow)
            XCTFail("A late update restored an entry")
        } catch ProfileVaultError.stale {}
        let empty = try await vault.entries(id)
        XCTAssertTrue(empty.isEmpty)
    }

    func testLinkedCardRejectsExtraFieldsAndPreservesUnconfirmedLocalEdit() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let policy = ProfileFillPolicy(["fillPaymentMethods": true])
        let card = ["cc-number": "4242 4242 4242 4242", "cc-name": "Test", "cc-exp-month": "1", "cc-exp-year": "2099"]
        let source = try XCTUnwrap(VaultLink(engine: .chromium, key: "card:demo", revision: "v1", allowsSignIn: false))
        for (values, permission) in [(card, deny), (card.merging(["cc-csc": "123"]) { _, n in n }, policy)] {
            do {
                _ = try await vault.adopt(
                    profile: id, url: url, fields: values, link: source, replacing: nil, policy: permission)
                XCTFail("Accepted a restricted transfer")
            } catch ProfileVaultError.invalid {}
        }
        let transfer = try await vault.adopt(
            profile: id, url: url, fields: card, link: source, replacing: nil, policy: policy)
        XCTAssertEqual(transfer.label, "•••• 4242 · 01/99")
        let first = try await vault.savePayment(profile: id, fields: card, policy: policy)
        let changed = card.merging(["cc-exp-month": "7"]) { _, value in value }
        let edit = try await vault.savePayment(profile: id, fields: changed, policy: policy)
        XCTAssertEqual(edit.link?.pending, true)
        do {
            try await vault.acknowledge(first, revision: "stale")
            XCTFail("Accepted old acknowledgement")
        } catch ProfileVaultError.stale {}
        do {
            _ = try await vault.adopt(
                profile: id, url: url, fields: card, link: source, replacing: edit, policy: policy)
            XCTFail("A pending edit should win")
        } catch ProfileVaultError.stale {}
        try await vault.acknowledge(edit, revision: "v2")
        let current = try await vault.entries(id)
        XCTAssertEqual(current.count, 1)
        XCTAssertEqual(current.first?.link?.revision, "v2")
        XCTAssertEqual(current.first?.link?.pending, false)
        XCTAssertEqual(current.first?.label, "•••• 4242 · 07/99")
    }

    func testMigrationNeverAdoptsOverLocalOrOtherProfileData() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let link = try XCTUnwrap(VaultLink(engine: .chromium, key: "login:17", revision: "v1", allowsSignIn: true))
        let fields = ["username": "Test", "password": "example"]
        let item = try await vault.saveLogin(
            profile: id, url: url, username: "Test", password: "original", replace: false, policy: allow)
        do {
            _ = try await vault.adopt(profile: id, url: url, fields: fields, link: link, replacing: nil, policy: allow)
            XCTFail("Overwrote existing Aven record")
        } catch ProfileVaultError.duplicate {}
        do {
            _ = try await vault.adopt(
                profile: UUID(), url: url, fields: fields, link: link, replacing: item, policy: allow)
            XCTFail("Cross profile")
        } catch ProfileVaultError.stale {}
        try await vault.fill(item, profile: id, url: url, policy: allow) { XCTAssertEqual($0["password"], "original") }
    }
}

extension ProfileVaultTests {
    func testRenewalCanReplaceAnExpiredLinkedCardWithoutMakingItFillable() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let policy = ProfileFillPolicy(["fillPaymentMethods": true])
        let old = try XCTUnwrap(VaultLink(engine: .chromium, key: "card:fixture", revision: "1", allowsSignIn: false))
        let new = try XCTUnwrap(VaultLink(engine: .chromium, key: old.key, revision: "2", allowsSignIn: false))
        let card = ["cc-number": "4242424242424242", "cc-name": "Test", "cc-exp-month": "1", "cc-exp-year": "2099"]
        _ = try await vault.adopt(profile: id, url: url, fields: card, link: old, replacing: nil, policy: policy)
        let json = try XCTUnwrap(String(data: XCTUnwrap(storage.read(id)), encoding: .utf8))
        try storage.write(Data(json.replacingOccurrences(of: "\"2099\"", with: "\"2001\"").utf8), profile: id)
        let fillable = try await vault.choices(id, url: url, policy: policy)
        XCTAssertTrue(fillable.isEmpty)
        let candidates = try await vault.choices(id, url: url, policy: policy, includeRenewals: true)
        let expired = try XCTUnwrap(candidates.first)
        XCTAssertTrue(expired.expired)
        do {
            try await vault.fill(expired, profile: id, url: url, policy: policy) { _ in XCTFail("Expired card") }
            XCTFail("Accepted expired card")
        } catch ProfileVaultError.stale {}
        let renewed = try await vault.adopt(
            profile: id, url: url, fields: card, link: new, replacing: expired, policy: policy)
        XCTAssertFalse(renewed.expired)
        let current = try await vault.choices(id, url: url, policy: policy)
        XCTAssertEqual(current, [renewed])
    }
}

extension ProfileVaultTests {
    func testOneTransferKeepsExistingAccountsAndAppliesBothPolicies() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let all = ProfileFillPolicy([
            "offerToSavePasswords": true, "fillPaymentMethods": true, "passwordSuggestions": true,
        ])
        var batch = ProfileVaultTransfer()
        try batch.login(url, username: "first", password: "fixture")
        try batch.login(url, username: "first", password: "other")
        try batch.payment(number: "4242 4242 4242 4242", name: "Test", expiry: "2099-01")
        try batch.payment(number: "4242424242424242", name: "Duplicate", expiry: "2099-02")
        try batch.payment(number: "4242424242424242", name: "Invalid", expiry: "1990-01")
        try batch.login(URL(string: "http://example.test/")!, username: "fixture", password: "ignored")
        let result = try await vault.importTransfer(batch, profile: id, policy: all)
        XCTAssertEqual(result, ProfileImportSummary(imported: 2, skipped: 4))
        let reopened = ProfileVault(storage: storage)
        let entries = try await reopened.entries(id)
        XCTAssertEqual(entries.map(\.label), ["first", "•••• 4242 · 01/99"])
        XCTAssertTrue(entries.allSatisfy { $0.link == nil })
        try await reopened.fill(entries[0], profile: id, url: url, policy: all) {
            XCTAssertEqual($0["password"], "fixture")
        }
        let repeated = try await reopened.importTransfer(batch, profile: id, policy: all)
        XCTAssertEqual(repeated.imported, 0)
        let other = UUID()
        let limited = try await vault.importTransfer(batch, profile: other, policy: allow)
        XCTAssertEqual(limited.imported, 1)
        let denied = try await vault.importTransfer(batch, profile: UUID(), policy: deny)
        XCTAssertEqual(denied.imported, 0)
    }

    func testLinkedRemovalSurvivesRestartBlocksResurrectionAndAcknowledgesOnlyExactIdentity() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let source = try XCTUnwrap(VaultLink(engine: .chromium, key: "login:demo", revision: "r1", allowsSignIn: true))
        let fields = ["username": "test", "password": "fixture_password"]
        let saved = try await vault.adopt(
            profile: id, url: url, fields: fields, link: source, replacing: nil, policy: allow)
        let removed = try await vault.remove(saved, profile: id)
        let receipt = try XCTUnwrap(removed)
        XCTAssertTrue(receipt.pending)
        let reopened = ProfileVault(storage: storage)
        let receipts = try await reopened.removals(id)
        XCTAssertEqual(receipts, [receipt])
        XCTAssertNil(try storage.read(id)?.range(of: Data("fixture_password".utf8)))
        let stale = try await reopened.removedByEngine(.chromium, key: source.key, revision: "r2", profile: id)
        XCTAssertFalse(stale)
        for attempt in 0...1 {
            do {
                _ = try await reopened.adopt(
                    profile: id, url: url, fields: fields, link: source, replacing: nil, policy: allow)
                XCTFail("Recreated deleted entry")
            } catch ProfileVaultError.stale {}
            let didChange = try await reopened.removedByEngine(
                .chromium, key: source.key, revision: source.revision, profile: id)
            XCTAssertEqual(didChange, attempt == 0)
        }
        let acknowledged = try await reopened.removals(id)
        XCTAssertEqual(acknowledged.first?.pending, false)
    }

    func testNativeCardRemovalDoesNotRemoveNewerLocalEditsOrAnotherProfile() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let source = try XCTUnwrap(VaultLink(engine: .chromium, key: "card:demo", revision: "v1", allowsSignIn: false))
        let fields = ["cc-name": "Test", "cc-number": "4242424242424242", "cc-exp-month": "07", "cc-exp-year": "2099"]
        let payments = ProfileFillPolicy(["fillPaymentMethods": true])
        let other = UUID()
        for profile in [other, id] {
            _ = try await vault.adopt(
                profile: profile, url: url, fields: fields, link: source, replacing: nil, policy: payments)
        }
        let invalid = try await vault.removedByEngine(.webKit, key: source.key, revision: source.revision, profile: id)
        XCTAssertFalse(invalid)
        let stale = try await vault.removedByEngine(.chromium, key: source.key, revision: "old", profile: id)
        XCTAssertFalse(stale)
        let deleted = try await vault.removedByEngine(
            .chromium, key: source.key, revision: source.revision, profile: id)
        XCTAssertTrue(deleted)
        let empty = try await vault.entries(id)
        XCTAssertTrue(empty.isEmpty)
        let update = try await vault.savePayment(profile: other, fields: fields, policy: payments)
        XCTAssertTrue(update.link?.pending == true)
        let ignored = try await vault.removedByEngine(
            .chromium, key: source.key, revision: source.revision, profile: other)
        XCTAssertFalse(ignored)
        let unchanged = try await vault.entries(other)
        XCTAssertEqual(unchanged, [update])
    }
}

extension ProfileVaultTests {
    func testRemovalConflictPreservesNewerChromiumRevisionAndRejectsLateReceipt() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let old = try XCTUnwrap(VaultLink(engine: .chromium, key: "login:id", revision: "v1", allowsSignIn: true))
        let fresh = try XCTUnwrap(VaultLink(engine: .chromium, key: old.key, revision: "v2", allowsSignIn: false))
        let fields = ["username": "demo", "password": "test"]
        let item = try await vault.adopt(
            profile: id, url: url, fields: fields, link: old, replacing: nil, policy: allow)
        let removal = try await vault.remove(item, profile: id)
        let pending = try XCTUnwrap(removal)
        try await vault.finishRemoval(pending)
        let reopened = ProfileVault(storage: storage)
        let updated = try await reopened.adopt(
            profile: id, url: url, fields: fields, link: fresh, replacing: nil, policy: allow)
        try await reopened.finishRemoval(pending)
        _ = try await reopened.removedByEngine(.chromium, key: old.key, revision: old.revision, profile: id)
        let entries = try await reopened.entries(id)
        XCTAssertEqual(entries, [updated])
    }
}

extension ProfileVaultTests {
    func testOfflineChoicesExcludeUnrelatedSettingsAndOnlyReplayRestrictions() throws {
        let old = try JSONDecoder().decode(
            ProfileAutofillPreferences.self, from: Data(#"{"automaticSignIn":false}"#.utf8))
        var preferences = old
        let native: [String: Any] = [
            "passwordSuggestions": true, "fillAddresses": true, "fillPaymentMethods": false,
            "managedAutofillSettings": ["fillAddresses", "unknownPath"], "downloadPath": "sensitive",
        ]
        preferences.observe(native)
        XCTAssertFalse(preferences.editOffline("fillAddresses", enabled: false))
        XCTAssertFalse(preferences.editOffline("downloadPath", enabled: true))
        XCTAssertTrue(preferences.editOffline("fillPaymentMethods", enabled: true))
        XCTAssertTrue(preferences.editOffline("passwordSuggestions", enabled: false))
        let data = try JSONEncoder().encode(preferences)
        for name in ["unknownPath", "sensitive", "downloadPath"] { XCTAssertNil(data.range(of: Data(name.utf8))) }
        var reopened = try JSONDecoder().decode(ProfileAutofillPreferences.self, from: data)
        XCTAssertEqual(reopened.restrictions(native), ["passwordSuggestions": false])
        var locked = native
        locked["managedAutofillSettings"] = ["passwordSuggestions"]
        reopened.observe(locked)
        XCTAssertTrue(reopened.restrictions(locked).isEmpty)
        XCTAssertFalse(ProfileFillPolicy(reopened.effective(locked)).logins)
        reopened.observe(native, explicitlyChanged: ["passwordSuggestions"])
        XCTAssertTrue(reopened.restrictions(native).isEmpty)
        XCTAssertFalse(ProfileFillPolicy(reopened.standalone).payments)
    }

    func testBoundedRemovalRecoveryRotatesAndWakesAfterAnotherRemoval() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let idle = try await vault.removalBatch(id, engine: .chromium)
        XCTAssertTrue(idle.isEmpty)
        for index in 0..<6 {
            let link = try XCTUnwrap(
                VaultLink(engine: .chromium, key: "login:\(index)", revision: "v1", allowsSignIn: false))
            let entry = try await vault.adopt(
                profile: id, url: url,
                fields: ["username": "\(index)", "password": "fixture"], link: link, replacing: nil, policy: allow)
            try await vault.remove(entry, profile: id)
        }
        let first = try await vault.removalBatch(id, engine: .chromium)
        XCTAssertEqual(first.count, 4)
        let other = try await vault.removalBatch(id, engine: .webKit)
        XCTAssertTrue(other.isEmpty)
        try await vault.finishRemoval(first[1])
        let second = try await vault.removalBatch(id, engine: .chromium)
        XCTAssertEqual(second.first?.link.key, "login:4")
        XCTAssertEqual(Set((first + second).map(\.id)).count, 6)
        var attempts = ProfileMaintenance()
        XCTAssertTrue(attempts.claim(first[0]))
        XCTAssertFalse(attempts.claim(first[0]))
        attempts.release(first[0])
        XCTAssertTrue(attempts.claim(first[0]))
    }

    func testSettingsWritesSerializeWithinProfileAndMaintenanceThrottlesAcrossWindows() {
        let queue = ProfileSettingsQueue()
        var calls: [Int] = []
        var complete: (@MainActor @Sendable () -> Void)?
        queue.submit(id) { done in
            calls.append(1); complete = done
        }
        queue.submit(id) { done in
            calls.append(2); done()
        }
        queue.submit(UUID()) { done in
            calls.append(3); done()
        }
        XCTAssertEqual(calls, [1, 3])
        complete?()
        XCTAssertEqual(calls, [1, 3, 2])
        var attempts = ProfileMaintenance()
        let now = ContinuousClock.now
        XCTAssertTrue(attempts.begin(id, now: now))
        XCTAssertFalse(attempts.begin(id, now: now.advanced(by: .seconds(60))))
        attempts.finish(id, now: now)
        XCTAssertFalse(attempts.begin(id, now: now.advanced(by: .seconds(29))))
        XCTAssertTrue(attempts.begin(UUID(), now: now))
        XCTAssertTrue(attempts.begin(id, now: now.advanced(by: .seconds(30))))
    }
}

extension ProfileVaultTests {
    func testCreatedSuggestionRequiresExactUnchangedEntryAndUniqueLink() async throws {
        let storage = FixtureStorage()
        let vault = ProfileVault(storage: storage)
        let link = try XCTUnwrap(
            VaultLink(engine: .chromium, key: "login:fixture", revision: "v1", allowsSignIn: false))
        let old = try await vault.saveLogin(
            profile: id, url: url, username: "test", password: "fixture",
            replace: false, policy: allow)
        let current = try await vault.saveLogin(
            profile: id, url: url, username: "test", password: "changed",
            replace: true, policy: allow)
        do { try await vault.attach(link, to: old); XCTFail("Stale creation") } catch ProfileVaultError.stale {}
        try await vault.attach(link, to: current)
        let saved = try await ProfileVault(storage: storage).entries(id)
        let linked = try XCTUnwrap(saved.first)
        XCTAssertEqual(linked.link, link)
        let other = try await vault.saveLogin(
            profile: id, url: url, username: "other", password: "fixture",
            replace: false, policy: allow)
        do { try await vault.attach(link, to: other); XCTFail("Duplicate native identity") } catch ProfileVaultError
            .stale
        {}
        let receipt = try await vault.remove(linked, profile: id)
        XCTAssertEqual(receipt?.link, link)
        do { try await vault.attach(link, to: other); XCTFail("Reused a pending removal") } catch ProfileVaultError
            .stale
        {}
        try await vault.finishRemoval(XCTUnwrap(receipt))
        do { try await vault.attach(link, to: other); XCTFail("Revived an old revision") } catch ProfileVaultError.stale
        {}
    }

    func testCreatedPaymentUsesConfirmedLinkOnEdit() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let policy = ProfileFillPolicy(["fillPaymentMethods": true])
        var card = ["cc-number": "4242424242424242", "cc-name": "Test", "cc-exp-month": "11", "cc-exp-year": "2099"]
        let entry = try await vault.savePayment(profile: id, fields: card, policy: policy)
        let link = try XCTUnwrap(VaultLink(engine: .chromium, key: "card:fixture", revision: "v1", allowsSignIn: false))
        try await vault.attach(link, to: entry)
        card["cc-name"] = "Updated"
        let updated = try await vault.savePayment(profile: id, fields: card, policy: policy)
        XCTAssertTrue(updated.link?.pending == true)
        XCTAssertEqual(updated.link?.key, link.key)
        try await vault.acknowledge(updated, revision: "v2")
        let saved = try await vault.entries(id)
        XCTAssertEqual(saved.first?.link?.revision, "v2")
    }
}

extension ProfileVaultTests {
    func testNativeCreationSerializesConcurrentEditsAndFailureReleasesEntry() async throws {
        let vault = ProfileVault(storage: FixtureStorage())
        let entry = try await vault.saveLogin(
            profile: id, url: url, username: "test", password: "fixture",
            replace: false, policy: allow)
        let profile = id
        do {
            try await vault.createSuggestion(for: entry) {
                do {
                    try await vault.remove(entry, profile: profile); XCTFail("Removed an in-flight save")
                } catch ProfileVaultError.stale {} catch { XCTFail("Unexpected failure") }
                return nil
            }
            XCTFail("Expected the native save to fail")
        } catch ProfileVaultError.unconfirmedCopy {}
        let after = try await vault.entries(id)
        XCTAssertEqual(after, [entry])
        let receipt = try await vault.remove(entry, profile: id)
        XCTAssertNil(receipt)
    }
}
