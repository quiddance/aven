import AvenBridge
import AvenCore
import CryptoKit
import XCTest
@testable import AvenKit

@MainActor
private final class ProfileTestEngine: PlaybackTestEngine {
    @objc var supportsAvenProfileData: Bool { true }
    var queried: [String] = []
    var attempts: [String] = []
    var result = (false, false)

    @objc(removeLinkedItem:revision:profile:site:valid:reply:)
    func removeFixture(
        _ key: String, revision: String, profile: String, site: String?, valid: @escaping () -> Bool,
        reply: @escaping (Bool, Bool) -> Void
    ) {
        guard valid() else { reply(false, false); return }
        attempts.append(profile + key + revision)
        reply(result.0, result.1)
    }

    var backendError = false
    var partial = false
    var loginRevision = "1"
    var beforeReply: (() -> Void)?

    @objc(profileItems:passwords:cards:page:document:reply:)
    func existingLogins(
        _ profile: String, passwords: Bool, cards: Bool, page: AVPage, document: String,
        reply: @escaping ([AVProfileLogin]?, Bool) -> Void
    ) {
        XCTAssertTrue(self.page === page)
        XCTAssertEqual(document, "fixture")
        queried.append(profile)
        beforeReply?()
        reply(backendError ? nil : [FixtureLogin("existing", revision: loginRevision)], partial)
    }
}

@MainActor
final class ProfileDataTests: XCTestCase {
    private let url = URL(string: "https://watch.example.test/title")!
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    func testVaultAtRestRejectsWrongProfileAndCorruption() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(size: .bits256)
        let storage = LocalVaultStorage(directory: root, key: { _, _ in key })
        let vault = ProfileVault(storage: storage)
        let profile = UUID()
        try await vault.saveLogin(
            profile: profile, url: url, username: "fixture-user", password: "test-only-password",
            replace: false, policy: ProfileFillPolicy(["offerToSavePasswords": true]))
        let file = root.appendingPathComponent(profile.uuidString + ".vault")
        var bytes = try Data(contentsOf: file)
        for text in ["fixture-user", "test-only-password", "watch.example.test"] {
            XCTAssertNil(bytes.range(of: Data(text.utf8)))
        }
        let reopened = try await ProfileVault(storage: storage).entries(profile)
        XCTAssertEqual(reopened.count, 1)
        let other = UUID()
        try bytes.write(to: root.appendingPathComponent(other.uuidString + ".vault"))
        XCTAssertThrowsError(try storage.read(other))
        bytes[0] ^= 1
        try bytes.write(to: file)
        XCTAssertThrowsError(try storage.read(profile))
        do {
            try await vault.remove(reopened[0], profile: profile)
            XCTFail("Overwrote unreadable vault")
        } catch {}
        XCTAssertTrue(try Data(contentsOf: file) == bytes)
    }

    func testHistoryProfileSharingRankingClearAndLateTitle() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let history = ProfileHistory(directory: root, now: { now })
        let profile = UUID()
        let first = now.addingTimeInterval(-10)
        try await history.record(url, title: "Skipped", profile: profile, visitedAt: first, isTitleUpdate: true)
        let skipped = try await history.matches("", profile: profile, limit: 10)
        XCTAssertTrue(skipped.isEmpty)
        try await history.record(url, title: "", profile: profile, visitedAt: first)
        try await history.record(url, title: "Title", profile: profile, visitedAt: first)
        try await history.record(url, title: "Second", profile: profile, visitedAt: now)
        try await history.record(url, title: "Stale", profile: profile, visitedAt: first, isTitleUpdate: true)
        let reopened = ProfileHistory(directory: root)
        let rows = try await reopened.matches("second", profile: profile, limit: 10)
        XCTAssertEqual(rows.first?.visitCount, 2)
        XCTAssertEqual(ProfileHistory.ranked(rows, legacy: rows).count, 1)
        let other = try await reopened.matches("", profile: UUID(), limit: 10)
        XCTAssertTrue(other.isEmpty)
        try await history.clear(profile: profile)
        try await history.record(url, title: "Late", profile: profile, visitedAt: first)
        let cleared = try await reopened.matches("", profile: profile, limit: 10)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testBothPageAdaptersFeedCommandBarWithoutChromiumHistory() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        engine.profileSettingsHandler = { _, _ in ["saveHistory": true] }
        engine.historyFailure = "Unavailable"
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.localProfiles.makeStore = { _ in .nonPersistent() }
        store.openTab(url, profileID: nil)
        let profile = store.space.profileID
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = try XCTUnwrap(engine.page)
        let now = Date()
        XCTAssertTrue(
            store.recordProfileVisit(
                url, title: "First", visited: now.timeIntervalSince1970 - 5, page: page,
                profile: profile.uuidString))
        page.mediaKind = .video
        store.pageDidChange(page.identifier)
        store.tryPlayback(try XCTUnwrap(store.playbackOption(id)))
        let playback = try XCTUnwrap(store.pages[id] as? StreamingPage)
        let visit = now.addingTimeInterval(-1)
        playback.finishedVisit(url, title: "Loading", date: visit)
        playback.finishedVisit(url, title: "Second", date: visit)
        for _ in 0..<20 {
            if let rows = try? await store.commandBarHistory(matching: "watch"), rows.first?.title == "Second" {
                XCTAssertEqual(rows.first?.visitCount, 2)
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The two engine visits did not converge")
    }

    func testHistoryImportRequiresPolicyAndUsesProfileStorage() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        let time = Int64(Date().timeIntervalSince1970 * 1_000_000) - 1000
        let data = Data(
            """
            {"Browser History":[{"url":"https://watch.example.test/","title":"Imported","time_usec":\(time)}]}
            """.utf8)
        let input = try BrowserHistoryImport(json: data, now: Date())
        engine.profileSettingsHandler = { _, _ in ["saveHistory": false] }
        do {
            _ = try await store.importHistory(input, into: profile)
            XCTFail("Ignored history policy")
        } catch {}
        engine.profileSettingsHandler = { _, _ in ["saveHistory": true] }
        let result = try await store.importHistory(input, into: profile)
        XCTAssertEqual(result.imported, 1)
        let rows = try await store.commandBarHistory(matching: "imported")
        XCTAssertEqual(rows.first?.title, "Imported")
        store.workspace.spaces[0].protection = .init(method: .password, storageVersion: 2)
        XCTAssertFalse(store.usesProfileData(profile))
    }
}

extension ProfileDataTests {
    func testHistoryCommandAndClearAcrossEngines() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = store.space.profileID
        try await store.localProfiles.history.record(url, title: "History", profile: profile, visitedAt: Date())
        store.performCommand(.history)
        XCTAssertEqual(store.historyProfile?.id, profile)
        let rows = try await store.historyPage(profile: profile, query: "history", offset: 0)
        XCTAssertEqual(rows.map(\.url), [url])
        let before = store.localProfiles.historyRevision
        store.clearProfileHistory(profile)
        for _ in 0..<40 where store.localProfiles.historyRevision == before {
            try await Task.sleep(for: .milliseconds(5))
        }
        let after = try await store.historyPage(profile: profile, query: "", offset: 0)
        XCTAssertTrue(after.isEmpty)
    }

    func testDamagedDatabaseStillAllowsLegacySearch() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = TestEngine()
        engine.historyResults = [["url": url.absoluteString, "title": "From Chromium", "visited": 1234.0]]
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let directory = root.appendingPathComponent("workspace.json.profiles/History")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(store.space.profileID.uuidString + ".sqlite")
        let original = Data(repeating: 88, count: 5000)
        try original.write(to: file)
        let rows = try await store.commandBarHistory(matching: "watch")
        XCTAssertEqual(rows.first?.title, "From Chromium")
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertFalse(store.profileVaultAvailable(store.space.profileID))
    }

    func testFrequentDestinationsSurviveNewVisitsAndOverlappingImports() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let history = ProfileHistory(directory: root)
        let profile = UUID()
        let visits = (0..<9).map { index in
            BrowserHistoryImport.Visit(
                url.absoluteString, title: "Match",
                microseconds: Int64((now.timeIntervalSince1970 - Double(index + 1) * 60) * 1_000_000), now: now)
        }
        let batch = try ProfileHistory.HistoryImport(BrowserHistoryImport(visits + visits), now: now)
        _ = try await history.importHistory(batch, profile: profile)
        let repeated = try await history.importHistory(batch, profile: profile)
        XCTAssertEqual(repeated.imported, 0)
        for index in 0..<108 {
            try await history.record(
                url.appendingPathComponent(String(index)), title: "New", profile: profile, visitedAt: now)
        }
        let pool = try await history.suggestions("", profile: profile)
        let ranked = ProfileHistory.ranked(pool, legacy: [])
        XCTAssertEqual(ranked.first?.url, url)
        XCTAssertEqual(ranked.first?.visitCount, 9)
        let legacy = try XCTUnwrap(
            HistoryMatch(snapshot: ["url": url.absoluteString, "title": "Old", "visited": 1.0, "visits": 19]))
        let merged = ProfileHistory.ranked(pool, legacy: [legacy])
        XCTAssertEqual(merged.first?.title, "Match")
        XCTAssertEqual(merged.first?.visitCount, 19)
    }

    func testNativeSavePreflightRequiresAnOwnedSecurePage() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.openTab(url, profileID: nil)
        let profile = store.space.profileID.uuidString
        let page = try XCTUnwrap(engine.page)
        XCTAssertFalse(store.canSaveProfileEntry(url, page: page, profile: profile))
        page.connectionSecurity = .secure
        XCTAssertTrue(store.canSaveProfileEntry(url, page: page, profile: profile))
        XCTAssertFalse(store.canSaveProfileEntry(url, page: page, profile: UUID().uuidString))
        let other = TestPage(page.identifier)
        other.connectionSecurity = .secure
        other.url = url
        XCTAssertFalse(store.canSaveProfileEntry(url, page: other, profile: profile))
        let unsupported = try XCTUnwrap(URL(string: "https://watch.example.test:8443"))
        page.url = unsupported
        XCTAssertFalse(store.canSaveProfileEntry(unsupported, page: page, profile: profile))
    }
}

@MainActor
private final class FixtureLogin: NSObject, AVProfileLogin {
    let username: String
    let allowsAutomaticSignIn: Bool
    @objc let payment: Bool
    @objc let sourceKey: String
    @objc let sourceRevision: String
    init(_ username: String, automatic: Bool = true, card: Bool = false, revision: String = "1") {
        self.payment = card
        sourceKey = card ? "card:fixture" : "login:" + username
        sourceRevision = revision
        self.username = username
        allowsAutomaticSignIn = automatic
    }
    func fill(automatic: Bool, valid: @escaping @Sendable () -> Bool, completion: @escaping @Sendable (Bool) -> Void) {
        XCTFail("Listing matching names should never fill")
        completion(false)
    }
}

extension ProfileDataTests {
    func testExistingLoginsJoinAvenChoicesWithoutImportingOrOverridingThem() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(size: .bits256)
        let vault = ProfileVault(storage: LocalVaultStorage(directory: root, key: { _, _ in key }))
        let profile = UUID()
        let target = ProfileFillTarget(
            profile: profile, tab: UUID(), page: ObjectIdentifier(self),
            document: "document", url: url, host: "watch.example.test")
        let policy = ProfileFillPolicy([
            "offerToSavePasswords": true, "passwordSuggestions": true, "automaticSignIn": true,
        ])
        try await vault.saveLogin(
            profile: profile, url: url, username: "local", password: "fixture", replace: false, policy: policy)
        let entries = try await vault.entries(profile)
        let saved = [FixtureLogin("existing"), FixtureLogin("local"), FixtureLogin("signed out", automatic: false)]
        let choices = ProfileFillChoice.combine(entries, saved: saved, target: target, policy: policy)
        XCTAssertEqual(choices.map(\.label), ["local", "existing", "signed out"])
        XCTAssertEqual(choices.map(\.automatic), [true, true, false])
        XCTAssertTrue(
            ProfileFillChoice.combine(entries, saved: saved, target: target, policy: ProfileFillPolicy([:])).isEmpty)
        let unchanged = try await vault.entries(profile)
        XCTAssertEqual(entries, unchanged)
    }
}

extension ProfileDataTests {
    func testExistingProviderQueriesOnlyForActivePermittedPage() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        engine.profileSettingsHandler = { _, _ in ["passwordSuggestions": false] }
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.openTab(url, profileID: nil)
        let page = try XCTUnwrap(engine.page)
        page.url = url
        page.connectionSecurity = .secure
        page.loading = false
        let target = try XCTUnwrap(store.fillTarget)
        let disabled = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
        XCTAssertTrue(disabled.choices.isEmpty)
        XCTAssertTrue(engine.queried.isEmpty)
        engine.profileSettingsHandler = { _, _ in ["passwordSuggestions": true, "automaticSignIn": true] }
        let results = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
        XCTAssertEqual(engine.queried, [target.profile.uuidString])
        XCTAssertEqual(results.choices.map(\.label), ["existing"])
        XCTAssertEqual(results.choices.map(\.automatic), [false])
        XCTAssertFalse(results.unavailable)
        engine.partial = true
        let partiallyLoaded = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
        XCTAssertTrue(partiallyLoaded.unavailable)
        XCTAssertEqual(partiallyLoaded.choices.map(\.label), ["existing"])
        engine.partial = false
        engine.backendError = true
        let failed = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
        XCTAssertTrue(failed.unavailable)
        XCTAssertTrue(failed.choices.isEmpty)
        engine.backendError = false
        let directory = root.appendingPathComponent("workspace.json.profiles/Vault")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent(target.profile.uuidString + ".vault"),
            withIntermediateDirectories: false)
        let partial = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
        XCTAssertTrue(partial.unavailable)
        XCTAssertEqual(partial.choices.map(\.label), ["existing"])
        engine.profileSettingsHandler = { _, _ in ["passwordSuggestions": true, "offerToSavePasswords": true] }
        let broken = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
        XCTAssertTrue(broken.unavailable)
        XCTAssertTrue(broken.choices.isEmpty)
        engine.beforeReply = { page.accessLocked = true }
        do {
            _ = try await store.fillChoices(target, lookup: store.beginLookup(target, approval: .once))
            XCTFail("Accepted late results")
        } catch ProfileVaultError.stale {}
        XCTAssertNil(store.fillTarget)
    }

    func testFailedAutofillWriteKeepsPreviousChoices() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let profiles = LocalProfiles(workspace: file)
        let id = UUID()
        let snapshot = ["automaticSignIn": true, "fillPaymentMethods": true]
        try FileManager.default.createDirectory(
            at: file.appendingPathExtension("engines"), withIntermediateDirectories: true)
        XCTAssertFalse(profiles.setAutofill(id, key: "automaticSignIn", enabled: true, snapshot: snapshot))
        XCTAssertFalse(profiles.permitsAutomaticSignIn(id, host: "watch.example.test"))
        XCTAssertFalse(profiles.setAutofill(id, key: "fillPaymentMethods", enabled: false, snapshot: snapshot))
        XCTAssertTrue(profiles.permitsPayments(id))
        XCTAssertNotNil(profiles.failure)
    }

    func testAvenPaymentAndSignInChoicesSurviveReopeningOnlyTheirProfile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        engine.profileSettingsHandler = { _, changes in
            ["automaticSignIn": true, "fillPaymentMethods": changes["fillPaymentMethods"] as? Bool ?? true]
        }
        let file = root.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown() }
        let id = store.space.profileID
        store.refreshProfileSettings(id)
        let snapshot = try XCTUnwrap(store.engineProfileSettings[id])
        XCTAssertEqual(snapshot["automaticSignIn"] as? Bool, true)
        XCTAssertFalse(store.localProfiles.permitsAutomaticSignIn(id, host: "watch.example.test"))
        XCTAssertTrue(store.localProfiles.setAutofill(id, key: "automaticSignIn", enabled: true, snapshot: snapshot))
        XCTAssertTrue(
            store.localProfiles.setAutofill(id, key: "fillPaymentMethods", enabled: false, snapshot: snapshot))
        XCTAssertEqual(store.engineProfileSettings[id]?["fillPaymentMethods"] as? Bool, true)
        let reopened = LocalProfiles(workspace: file)
        XCTAssertTrue(reopened.permitsAutomaticSignIn(id, host: "watch.example.test"))
        XCTAssertFalse(reopened.permitsPayments(id))
        let other = UUID()
        XCTAssertFalse(reopened.permitsAutomaticSignIn(other, host: "watch.example.test"))
        XCTAssertTrue(reopened.permitsPayments(other))
        let managed = reopened.autofill(
            id,
            snapshot: [
                "automaticSignIn": false, "managedAutofillSettings": ["automaticSignIn"], "fillPaymentMethods": true,
            ])
        XCTAssertEqual(managed["automaticSignIn"] as? Bool, false)
        XCTAssertEqual(managed["fillPaymentMethods"] as? Bool, false)
    }
}

extension ProfileDataTests {
    func testPickerShowsSingleUseMigrationAndKeepsMigratedEntriesIndependent() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(size: .bits256)
        let storage = LocalVaultStorage(directory: root, key: { _, _ in key })
        let vault = ProfileVault(storage: storage)
        let id = UUID()
        let target = ProfileFillTarget(
            profile: id, tab: UUID(), page: ObjectIdentifier(self), document: "test", url: url,
            host: "watch.example.test")
        let policy = ProfileFillPolicy([
            "passwordSuggestions": true, "offerToSavePasswords": true, "fillPaymentMethods": true,
            "automaticSignIn": true,
        ])
        let native = [FixtureLogin("one"), FixtureLogin("•••• 4242", automatic: false, card: true)]
        let first = ProfileFillChoice.combine([], saved: native, target: target, policy: policy)
        XCTAssertEqual(first.map(\.savesToAven), [true, true])
        XCTAssertEqual(first.map(\.payment), [false, true])
        _ = try await vault.adopt(
            profile: id, url: url, fields: ["username": "one", "password": "fixture"],
            link: XCTUnwrap(first[0].transfer), replacing: nil, policy: policy)
        _ = try await vault.adopt(
            profile: id, url: url,
            fields: ["cc-number": "4242424242424242", "cc-name": "demo", "cc-exp-month": "02", "cc-exp-year": "2099"],
            link: XCTUnwrap(first[1].transfer), replacing: nil, policy: policy)
        let file = root.appendingPathComponent(id.uuidString + ".vault")
        let sealed = try Data(contentsOf: file)
        for value in ["4242424242424242", "card:fixture", "login:one"] {
            XCTAssertNil(sealed.range(of: Data(value.utf8)))
        }
        let entries = try await ProfileVault(storage: storage).entries(id)
        let offline = ProfileFillChoice.combine(entries, saved: [], target: target, policy: policy)
        XCTAssertEqual(offline.count, 2)
        XCTAssertTrue(offline.allSatisfy { !$0.savesToAven && !$0.automatic })
        let unchanged = ProfileFillChoice.combine(entries, saved: native, target: target, policy: policy)
        XCTAssertEqual(unchanged.count, 2)
        XCTAssertTrue(unchanged[0].automatic)
        let changed = ProfileFillChoice.combine(
            entries, saved: [FixtureLogin("one", automatic: false, revision: "2")], target: target, policy: policy)
        XCTAssertEqual(changed.count, 3)
        XCTAssertTrue(changed.last?.updatesAven == true)
        XCTAssertTrue(changed.allSatisfy { !$0.automatic })
    }
}

extension ProfileDataTests {
    func testTransferCallbackFollowsTheExactPageIntoSecondaryWindow() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let primary = AvenStore(engine: ProfileTestEngine(), stateURL: root.appendingPathComponent("workspace.json"))
        let windows = RegularWindows(primary: primary)
        primary.openTab(url, profileID: nil)
        let child = primary.makeRegularWindowStore()
        child.configureTabWindow([], spaceID: primary.space.id)
        windows.add(child)
        defer { windows.remove(child); child.shutdown(); primary.shutdown() }
        let id = try XCTUnwrap(primary.selectedTab?.id)
        let page = try XCTUnwrap(primary.pages[id])
        XCTAssertTrue(primary.transferStore(for: page) === primary)
        XCTAssertTrue(primary.moveTabToWindow(id, to: child))
        windows.activate(child)
        XCTAssertTrue(primary.transferStore(for: page) === child)
        XCTAssertNil(primary.transferStore(for: TestPage(page.identifier)))
    }
}

extension ProfileDataTests {
    func testChangedProviderRevisionDuringAuthenticationPreventsSubmission() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ProfileTestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.openTab(url, profileID: nil)
        let page = try XCTUnwrap(engine.page)
        page.url = url
        page.connectionSecurity = .secure
        page.loading = false
        let target = try XCTUnwrap(store.fillTarget)
        let key = SymmetricKey(size: .bits256)
        let vault = ProfileVault(
            storage: LocalVaultStorage(directory: root.appendingPathComponent("test"), key: { _, _ in key }))
        let item = try await vault.adopt(
            profile: target.profile, url: url, fields: ["username": "existing", "password": "test"],
            link: XCTUnwrap(VaultLink(engine: .chromium, key: "login:existing", revision: "1", allowsSignIn: true)),
            replacing: nil, policy: ProfileFillPolicy(["passwordSuggestions": true, "offerToSavePasswords": true]))
        let current = await store.confirmLinkedSubmission(
            item, target: target, lookup: store.beginLookup(target, approval: .once), page: page)
        XCTAssertTrue(current)
        engine.loginRevision = "2"
        let changed = await store.confirmLinkedSubmission(
            item, target: target, lookup: store.beginLookup(target, approval: .once), page: page)
        XCTAssertFalse(changed)
        engine.backendError = true
        let offline = await store.confirmLinkedSubmission(
            item, target: target, lookup: store.beginLookup(target, approval: .once), page: page)
        XCTAssertFalse(offline)
    }
}

extension ProfileDataTests {
    func testStandaloneVaultAndPolicyReopenWithoutChromium() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let key = SymmetricKey(size: .bits256)
        let backend = LocalVaultStorage(directory: root, key: { _, _ in key })
        let store = AvenStore(engine: nil, stateURL: file)
        store.ownedProfiles = LocalProfiles(workspace: file, vault: ProfileVault(storage: backend))
        let id = store.space.profileID
        XCTAssertTrue(store.profileVaultAvailable(id))
        let initial = try await store.fillPolicy(id)
        XCTAssertFalse(initial.logins)
        for name in ["offerToSavePasswords", "passwordSuggestions", "fillPaymentMethods", "fillAddresses"] {
            store.setAutofillSetting(id, key: name, enabled: true)
        }
        try await store.saveEntry(
            profile: id, site: "watch.example.test",
            fields: ["username": "fixture", "password": "fixture"], replace: false)
        try await store.saveEntry(profile: id, site: nil, fields: ["name": "Fixture"], replace: false)
        try await store.savePayment(
            [
                "cc-name": "Fixture", "cc-number": "4242424242424242",
                "cc-exp-month": "12", "cc-exp-year": "2099",
            ], profile: id)
        try store.workspace.save(to: file)
        store.shutdown()
        let reopened = AvenStore(engine: nil, stateURL: file)
        defer { reopened.shutdown() }
        reopened.ownedProfiles = LocalProfiles(workspace: file, vault: ProfileVault(storage: backend))
        let policy = try await reopened.fillPolicy(id)
        XCTAssertTrue(policy.saveLogins && policy.logins && policy.contacts && policy.payments)
        XCTAssertFalse(policy.automaticSignIn)
        let entries = try await reopened.profileEntries(id)
        XCTAssertEqual(entries.count, 3)
        try await reopened.removeEntry(entries[0], profile: id)
        let remaining = try await reopened.profileEntries(id)
        XCTAssertEqual(remaining.count, 2)
        XCTAssertNil(reopened.maintainProfile(id))
    }

    func testReconnectAppliesOfflineDisableAndRefreshesBothWindows() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let engine = ProfileTestEngine()
        var enabled = true
        var writes = 0
        engine.profileSettingsHandler = { _, changes in
            if let value = changes["fillAddresses"] as? Bool {
                XCTAssertFalse(value)
                enabled = value
                writes += 1
            }
            return ["fillAddresses": enabled, "saveHistory": false]
        }
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown() }
        let id = store.space.profileID
        store.refreshProfileSettings(id)
        let second = AvenStore(engine: engine, stateURL: file, mirror: store.workspace, shared: store)
        defer { second.shutdown() }
        XCTAssertTrue(store.localProfiles.editOffline(id, key: "fillAddresses", enabled: false))
        XCTAssertEqual(store.autofillSettings(id)["fillAddresses"] as? Bool, false)
        let work = try XCTUnwrap(store.maintainProfile(id))
        XCTAssertNil(second.maintainProfile(id))
        await work.value
        XCTAssertEqual(writes, 1)
        XCTAssertFalse(enabled)
        XCTAssertEqual(store.autofillSettings(id)["fillAddresses"] as? Bool, false)
        XCTAssertEqual(second.autofillSettings(id)["fillAddresses"] as? Bool, false)
        XCTAssertTrue(engine.queried.isEmpty)
        engine.profileSettingsHandler = { _, _ in nil }
        do {
            _ = try await store.fillPolicy(id); XCTFail("Provider failure must not use cached authorization")
        } catch ProfileVaultError.unavailable {}
    }

    func testCompletedVisitRecoversConfirmedRemovalAfterRestartWithoutHistory() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let key = SymmetricKey(size: .bits256)
        let backend = LocalVaultStorage(directory: root, key: { _, _ in key })
        let engine = ProfileTestEngine()
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown() }
        let id = store.space.profileID
        let vault = ProfileVault(storage: backend)
        store.ownedProfiles = LocalProfiles(workspace: file, vault: vault)
        let link = try XCTUnwrap(
            VaultLink(engine: .chromium, key: "login:fixture", revision: "r1", allowsSignIn: false))
        let entry = try await vault.adopt(
            profile: id, url: url, fields: ["username": "fixture", "password": "fixture"],
            link: link, replacing: nil,
            policy: ProfileFillPolicy(["passwordSuggestions": true, "offerToSavePasswords": true]))
        engine.profileSettingsHandler = { _, _ in nil }
        do { try await store.removeEntry(entry, profile: id); XCTFail("Provider offline") } catch ProfileRemovalError
            .pending
        {}
        XCTAssertTrue(engine.attempts.isEmpty)
        XCTAssertTrue(backend.mayHaveRemovals(id))
        let restoredDirectory = root.appendingPathComponent("restore")
        try FileManager.default.createDirectory(at: restoredDirectory, withIntermediateDirectories: true)
        let vaultName = id.uuidString + ".vault"
        try FileManager.default.copyItem(
            at: root.appendingPathComponent(vaultName),
            to: restoredDirectory.appendingPathComponent(vaultName))
        let restored = LocalVaultStorage(directory: restoredDirectory, key: { _, _ in key })
        XCTAssertFalse(restored.mayHaveRemovals(id))
        _ = try await ProfileVault(storage: restored).entries(id)
        XCTAssertTrue(restored.mayHaveRemovals(id))
        store.ownedProfiles = LocalProfiles(workspace: file, vault: ProfileVault(storage: backend))
        engine.profileSettingsHandler = { _, _ in ["saveHistory": false] }
        engine.result = (false, true)
        store.openTab(url, profileID: nil)
        let page = try XCTUnwrap(engine.page)
        page.url = url
        page.loading = false
        store.pageDidChange(page.identifier)
        for _ in 0..<80 {
            if try await store.pendingRemovals(id).isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let pending = try await store.pendingRemovals(id)
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(engine.attempts, [id.uuidString + link.key + link.revision])
        XCTAssertFalse(backend.mayHaveRemovals(id))
        XCTAssertTrue(engine.queried.isEmpty)
        XCTAssertNil(store.maintainProfile(id))
        store.workspace.spaces[0].protection = .init(method: .password, storageVersion: 2)
        XCTAssertFalse(store.profileVaultAvailable(id))
        XCTAssertNil(store.maintainProfile(id))
    }
}

extension ProfileDataTests {
    func testLookupRequiresConsentPerOpeningAndCanRememberOrRevoke() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let engine = ProfileTestEngine()
        engine.profileSettingsHandler = { _, _ in
            ["passwordSuggestions": true, "fillPaymentMethods": true, "fillAddresses": true]
        }
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown() }
        store.openTab(url, profileID: nil)
        let page = try XCTUnwrap(engine.page)
        page.url = url
        page.connectionSecurity = .secure
        page.loading = false
        let target = try XCTUnwrap(store.fillTarget)
        let id = target.profile
        XCTAssertEqual(store.localProfiles.access(id), .ask)
        XCTAssertNil(store.beginLookup(target))
        let addresses = try await store.fillChoices(target)
        XCTAssertTrue(addresses.choices.isEmpty)
        XCTAssertTrue(engine.queried.isEmpty)
        let once = try XCTUnwrap(store.beginLookup(target, approval: .once))
        let first = try await store.fillChoices(target, lookup: once)
        XCTAssertEqual(first.choices.map(\.label), ["existing"])
        XCTAssertNil(store.beginLookup(target))
        do {
            _ = try await store.fillChoices(target, lookup: once); XCTFail("Reused one-shot approval")
        } catch ProfileVaultError.stale {}
        XCTAssertEqual(engine.queried.count, 1)
        XCTAssertNotNil(store.beginLookup(target, approval: .remember))
        let reopened = LocalProfiles(workspace: file)
        XCTAssertEqual(reopened.access(id), .remembered)
        XCTAssertEqual(reopened.access(UUID()), .ask)
        let remembered = try XCTUnwrap(store.beginLookup(target))
        engine.beforeReply = { [weak store] in
            XCTAssertEqual(store?.setSavedItemSharing(false, profile: id), true)
        }
        do {
            _ = try await store.fillChoices(target, lookup: remembered); XCTFail("Revoked during lookup")
        } catch ProfileVaultError.stale {}
        XCTAssertEqual(LocalProfiles(workspace: file).access(id), .off)
        XCTAssertNil(store.beginLookup(target, approval: .remember))
        XCTAssertTrue(store.setSavedItemSharing(true, profile: id))
        XCTAssertNil(store.beginLookup(target))
        XCTAssertEqual(LocalProfiles(workspace: file).access(id), .ask)
        XCTAssertEqual(engine.queried.count, 2)
    }

    func testStaleDocumentCannotApproveAndFailedPermissionWriteDoesNotGrantAccess() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let engine = ProfileTestEngine()
        let store = AvenStore(engine: engine, stateURL: file)
        defer { store.shutdown() }
        store.openTab(url, profileID: nil)
        let page = try XCTUnwrap(engine.page)
        page.url = url
        page.connectionSecurity = .secure
        page.loading = false
        let target = try XCTUnwrap(store.fillTarget)
        page.accessLocked = true
        XCTAssertNil(store.beginLookup(target, approval: .remember))
        page.accessLocked = false
        let blocked = root.appendingPathComponent("blocked")
        store.ownedProfiles = LocalProfiles(workspace: blocked)
        try FileManager.default.createDirectory(
            at: blocked.appendingPathExtension("engines"), withIntermediateDirectories: true)
        XCTAssertNil(store.beginLookup(target, approval: .remember))
        XCTAssertNil(store.beginLookup(target))
        XCTAssertTrue(engine.queried.isEmpty)
    }
}

extension ProfileDataTests {
    func testRememberedAccessReusesConsentAcrossSitesWindowsAndRelaunchUntilRevoked() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let engine = ProfileTestEngine()
        engine.profileSettingsHandler = { _, _ in ["passwordSuggestions": true, "fillPaymentMethods": true] }
        func open(_ url: URL, in store: AvenStore) throws -> ProfileFillTarget {
            store.openTab(url, profileID: nil)
            let page = try XCTUnwrap(engine.page)
            page.url = url
            page.connectionSecurity = .secure
            page.loading = false
            return try XCTUnwrap(store.fillTarget)
        }
        let store = AvenStore(engine: engine, stateURL: file)
        let first = try open(url, in: store)
        XCTAssertNil(store.beginLookup(first))
        let grant = try XCTUnwrap(store.beginLookup(first, approval: .remember))
        let initial = try await store.fillChoices(first, lookup: grant)
        XCTAssertEqual(initial.choices.count, 1)
        let id = first.profile
        let otherSite = try open(XCTUnwrap(URL(string: "https://other.example.test/")), in: store)
        let reused = try XCTUnwrap(store.beginLookup(otherSite))
        _ = try await store.fillChoices(otherSite, lookup: reused)
        XCTAssertNotNil(store.localProfiles.replica(id, engine: .webKit))
        XCTAssertNotNil(store.localProfiles.replica(id, engine: .chromium))
        store.refreshProfileSettings(id)
        try store.workspace.save(to: file)
        store.shutdown()

        let reopened = AvenStore(engine: engine, stateURL: file)
        defer { reopened.shutdown() }
        let target = try open(url, in: reopened)
        XCTAssertEqual(target.profile, id)
        XCTAssertEqual(reopened.localProfiles.access(id), .remembered)
        let approval = try XCTUnwrap(reopened.beginLookup(target))
        let choices = try await reopened.fillChoices(target, lookup: approval)
        XCTAssertEqual(choices.choices.count, 1)
        let inFlight = try XCTUnwrap(reopened.beginLookup(target))
        let second = AvenStore(engine: engine, stateURL: file, mirror: reopened.workspace, shared: reopened)
        defer { second.shutdown() }
        XCTAssertEqual(second.localProfiles.access(id), .remembered)
        XCTAssertTrue(second.setSavedItemSharing(true, profile: id))
        XCTAssertNotNil(reopened.beginLookup(target))
        XCTAssertTrue(second.forgetLookupApproval(id))
        XCTAssertNil(reopened.beginLookup(target))
        XCTAssertEqual(LocalProfiles(workspace: file).access(id), .ask)
        XCTAssertNotNil(reopened.beginLookup(target, approval: .remember))
        do {
            _ = try await reopened.fillChoices(target, lookup: inFlight); XCTFail("Reused a revoked grant")
        } catch ProfileVaultError.stale {}
        XCTAssertEqual(engine.queried, Array(repeating: id.uuidString, count: 3))
    }

    func testIdleVaultDoesNotRequestItsDeviceKeyWhileBrowsingAfterRestart() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(size: .bits256)
        let storage = LocalVaultStorage(directory: root, key: { _, _ in key })
        let id = UUID()
        let vault = ProfileVault(storage: storage)
        try await vault.saveLogin(
            profile: id, url: url, username: "test", password: "fixture",
            replace: false, policy: ProfileFillPolicy(["offerToSavePasswords": true]))
        let locked = LocalVaultStorage(
            directory: root,
            key: { _, _ in
                XCTFail("Unneeded access during ordinary browsing")
                throw ProfileVaultError.unavailable
            })
        let batch = try await ProfileVault(storage: locked).removalBatch(id, engine: .chromium)
        XCTAssertTrue(batch.isEmpty)
    }
}
