import AvenCore
import Combine
import WebKit

@MainActor
package final class LocalProfiles: ObservableObject {
    private let file: URL
    @Published package var historyRevision = UUID()
    @Published package var vaultRevision = UUID()
    let history: ProfileHistory
    let vault: ProfileVault
    @Published private var local = LocalEngineProfiles()
    @Published package private(set) var failure: String?
    @Published package private(set) var clearing = Set<UUID>()
    private struct Site: Hashable {
        let profile: UUID
        let host: String
    }
    @Published private var paused: Set<Site> = []
    private var coordinators: [UUID: AvenProfileCoordinator] = [:]
    private var readable = false
    // The observer and every playback view for this replica must use the same live store.
    private var webKitStores: [UUID: WKWebsiteDataStore] = [:]
    var makeStore: (UUID) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: $0) }

    var maintenance = ProfileMaintenance()
    let settingsQueue = ProfileSettingsQueue()
    @Published private var liveSettings: [UUID: ProfileAutofillPreferences.Snapshot] = [:]

    init(workspace: URL, vault: ProfileVault? = nil) {
        file = workspace.appendingPathExtension("engines")
        let directory = workspace.appendingPathExtension("profiles")
        history = ProfileHistory(directory: directory.appendingPathComponent("History"))
        self.vault =
            vault ?? ProfileVault(storage: LocalVaultStorage(directory: directory.appendingPathComponent("Vault")))
        do {
            local = try LocalEngineProfiles.read(file)
            readable = true
        } catch {
            failure = "Couldn’t read browsing settings. Playback switching is unavailable."
        }
    }

    private var accessRevisions: [UUID: UInt64] = [:]

    func accessRevision(_ id: UUID) -> UInt64 { accessRevisions[id] ?? 0 }

    package func access(_ id: UUID) -> SavedItemAccess {
        readable ? local.autofill(id).access : .off
    }

    func setAccess(_ value: SavedItemAccess, for id: UUID) -> Bool {
        guard readable else { return false }
        var preferences = local.autofill(id)
        guard preferences.access != value else { return true }
        preferences.setAccess(value)
        guard persistAutofill(preferences, id) else { return false }
        accessRevisions[id, default: 0] &+= 1
        return true
    }

    func standaloneSettings(_ id: UUID) -> [String: Any] {
        guard readable else { return [:] }
        return local.autofill(id).standalone
    }

    func editOffline(_ id: UUID, key: String, enabled: Bool) -> Bool {
        guard readable else { return false }
        var preferences = local.autofill(id)
        guard preferences.editOffline(key, enabled: enabled) else { return false }
        return persistAutofill(preferences, id)
    }

    func recordSettings(_ id: UUID, snapshot: [String: Any], changes: Set<String> = []) {
        let current = ProfileAutofillPreferences.Snapshot(snapshot)
        if liveSettings[id] != current { liveSettings[id] = current }
        guard readable else { return }
        var preferences = local.autofill(id)
        preferences.observe(snapshot, explicitlyChanged: changes)
        _ = persistAutofill(preferences, id)
    }

    private func persistAutofill(_ preferences: ProfileAutofillPreferences, _ id: UUID) -> Bool {
        if local.autofill(id) == preferences { return true }
        var next = local
        next.setAutofill(preferences, for: id)
        return save(next)
    }

    func restrictions(_ id: UUID, snapshot: [String: Any]) -> [String: Bool] {
        guard readable else { return [:] }
        return local.autofill(id).restrictions(snapshot)
    }

    package func settings(_ id: UUID, snapshot: [String: Any]) -> [String: Any] {
        local.autofill(id).applyingRestrictions(liveSettings[id]?.settings ?? snapshot)
    }

    package func autofill(_ profile: UUID, snapshot: [String: Any]) -> [String: Any] {
        guard readable else {
            return snapshot.merging(["automaticSignIn": false, "fillPaymentMethods": false]) { _, disabled in disabled }
        }
        return local.autofill(profile).effective(snapshot)
    }

    package func setAutofill(_ profile: UUID, key: String, enabled: Bool, snapshot: [String: Any]) -> Bool {
        guard readable else { return false }
        var preferences = local.autofill(profile)
        guard preferences.set(key, enabled: enabled, snapshot: snapshot) else { return false }
        return persistAutofill(preferences, profile)
    }

    func permitsAutomaticSignIn(_ id: UUID, host: String) -> Bool {
        readable && local.autofill(id).automaticSignIn && !local.removing(id) && !signedOutSites(id).contains(host)
            && !pausedSites(id).contains(host)
    }
    func permitsPayments(_ id: UUID) -> Bool { readable && local.autofill(id).payments != false }

    package func rules(_ id: UUID) -> StreamingRules { local.rules(id) }
    package func hasData(_ id: UUID) -> Bool { local.stores(id)[.webKit] != nil }

    @discardableResult
    private func save(_ next: LocalEngineProfiles) -> Bool {
        guard readable else { return false }
        do {
            try next.write(file)
            local = next
            failure = nil
            return true
        } catch {
            failure = "Couldn’t save browsing settings."
            return false
        }
    }

    package func set(_ rules: StreamingRules, for id: UUID) {
        var next = local
        next.setRules(rules, for: id)
        save(next)
    }

    func replica(_ id: UUID, engine: BrowserEngine) -> ProfileReplica? {
        guard readable, !local.removing(id), !clearing.contains(id) else { return nil }
        var next = local
        let identifier = next.prepare(id, engine: engine)
        guard next == local || save(next) else { return nil }
        let replica = ProfileReplica(profile: id, engine: engine, store: identifier)
        if let coordinator = coordinators[id], !coordinator.register(replica) { return nil }
        return replica
    }

    func webKitStoreID(_ id: UUID) -> UUID? { local.stores(id)[.webKit] }

    func existingStore(_ id: UUID) -> WKWebsiteDataStore? {
        guard readable, !local.removing(id), !clearing.contains(id), let identifier = webKitStoreID(id)
        else { return nil }
        if let store = webKitStores[identifier] { return store }
        let store = makeStore(identifier)
        guard store.identifier == identifier || !store.isPersistent else { return nil }
        webKitStores[identifier] = store
        return store
    }

    func dataStore(_ id: UUID) -> WKWebsiteDataStore? {
        guard replica(id, engine: .webKit) != nil else { return nil }
        return existingStore(id)
    }

    package func removalTarget(_ profile: UUID) -> BrowserEngine? { local.removalTarget(profile) }

    func linkedSites(_ profile: UUID) -> [String] {
        local.journals(profile).filter { !$0.value.linked.isEmpty }.keys.sorted()
    }

    package func pausedSites(_ profile: UUID) -> [String] {
        let persistent = local.journals(profile).filter { $0.value.disputed }.keys
        return Set(paused.filter { $0.profile == profile }.map(\.host)).union(persistent).sorted()
    }

    package func signedOutSites(_ profile: UUID) -> [String] {
        local.journals(profile).filter { !$0.value.revoked.isEmpty }.keys.sorted()
    }

    func stopSessions(where matches: (UUID, String) -> Bool) {
        for (profile, coordinator) in coordinators {
            coordinator.stop { matches(profile, $0) }
        }
    }

    func session(
        profile: UUID, host: String, allowed: @escaping () -> Bool,
        connect: (
            [BrowserEngine: ProfileReplica], @escaping (BrowserEngine, String?) -> Void,
            @escaping ([ProfileEngineAdapter]) -> Void
        ) -> Void
    ) -> ProfileCookieSession? {
        let site = Site(profile: profile, host: host)
        guard readable, allowed(), !local.removing(profile), !clearing.contains(profile) else { return nil }
        let stores = local.stores(profile)
        let coordinator = coordinators[profile] ?? AvenProfileCoordinator(id: profile)
        for (engine, store) in stores {
            guard coordinator.register(ProfileReplica(profile: profile, engine: engine, store: store)) else {
                return nil
            }
        }
        coordinators[profile] = coordinator
        let bindings = coordinator.replicas
        return coordinator.session(
            host: host,
            journal: local.journals(profile)[host] ?? CookieJournal(),
            allowed: { [weak self] in
                self?.local.stores(profile) == stores && self?.clearing.contains(profile) == false && allowed()
            },
            persist: { [weak self] journal in
                guard let self, local.stores(profile) == stores else { return false }
                if (local.journals(profile)[host] ?? CookieJournal()) == journal { return true }
                var next = local
                guard next.record(journal, profile: profile, host: host) else { return false }
                return save(next)
            },
            status: { [weak self] success in
                guard let self else { return }
                if success { if paused.contains(site) { paused.remove(site) } } else { paused.insert(site) }
            },
            connect: { changed, reply in connect(bindings, changed, reply) })
    }

    func clear(_ id: UUID) async {
        guard let identifier = local.stores(id)[.webKit], clearing.insert(id).inserted else { return }
        defer { clearing.remove(id) }
        var detached = local
        guard detached.beginRemoval(id, engine: .webKit), save(detached) else { return }
        stopSessions { profile, _ in profile == id }
        coordinators[id] = nil
        webKitStores[identifier] = nil
        paused = paused.filter { $0.profile != id }
        do {
            try await WKWebsiteDataStore.remove(forIdentifier: identifier)
            var next = local
            next.finishRemoval(id, engine: .webKit)
            save(next)
        } catch {
            // Keep the profile-specific removal marker and identifier for retry.
            return
        }
    }
}

extension AvenStore {
    package var localProfiles: LocalProfiles { engineOwner.ownedProfiles }
}
