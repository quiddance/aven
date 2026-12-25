import AvenBridge
import AvenCore
import Foundation
import LocalAuthentication

package struct ProfileFillTarget: Hashable, Sendable {
    package let profile: UUID
    let tab: UUID
    let page: ObjectIdentifier
    let document: String
    let url: URL
    package let host: String
}

package enum LookupApproval { case once, remember }

/// A grant belongs to one picker opening on one document, even with remembered approval.
@MainActor
package final class ProfileLookup {
    fileprivate let target: ProfileFillTarget
    fileprivate let revision: UInt64
    fileprivate var used = false

    fileprivate init(target: ProfileFillTarget, revision: UInt64) {
        self.target = target
        self.revision = revision
    }
}

/// Native login handles are bound to a page and never expose a password to the picker.
@MainActor
package struct ProfileFillChoice: Identifiable {
    enum Source {
        case aven(ProfileEntry)
        case chromium(AVProfileLogin)
    }

    package let id = UUID()
    let target: ProfileFillTarget
    let source: Source
    package let label: String
    package let login: Bool
    package let payment: Bool
    package let automatic: Bool
    var transfer: VaultLink?
    var previous: ProfileEntry?
    fileprivate var lookup: ProfileLookup?
    package var savesToAven: Bool { transfer != nil }
    package var updatesAven: Bool { previous != nil }

    static func permitsSubmission(_ entry: ProfileEntry, saved: [AVProfileLogin]) -> Bool {
        guard let link = entry.link else { return true }
        return link.engine == .chromium && link.allowsSignIn && !link.pending
            && saved.contains { item in
                item.payment != true && item.sourceKey == link.key && item.sourceRevision == link.revision
                    && item.username.utf8.elementsEqual(entry.label.utf8) && item.allowsAutomaticSignIn
            }
    }

    static func combine(
        _ entries: [ProfileEntry], saved: [AVProfileLogin], target: ProfileFillTarget,
        policy: ProfileFillPolicy
    ) -> [Self] {
        var result: [Self] = []
        var names = Set<Data>()
        for entry in entries where entry.profile == target.profile && !entry.expired {
            if let site = entry.site {
                guard site == target.host, policy.logins else { continue }
                names.insert(Data(entry.label.utf8))
            } else if !(entry.payment ? policy.payments : policy.contacts) {
                continue
            }
            // A changed or missing provider revision cannot authorize automatic submission.
            let canSubmit = permitsSubmission(entry, saved: saved)
            result.append(
                Self(
                    target: target, source: .aven(entry), label: entry.label,
                    login: entry.site != nil, payment: entry.payment,
                    automatic: entry.site != nil && policy.automaticSignIn && canSubmit))
        }
        for item in saved {
            let card = item.payment == true
            guard card ? policy.payments : policy.logins else { continue }
            var link: VaultLink?
            if (card || policy.saveLogins), let key = item.sourceKey, let revision = item.sourceRevision {
                link = VaultLink(
                    engine: .chromium, key: key, revision: revision, allowsSignIn: item.allowsAutomaticSignIn)
            }
            if card && link == nil { continue }
            let existing = link.flatMap { candidate in
                entries.first { $0.profile == target.profile && $0.link?.matches(candidate) == true }
            }
            if let existing {
                guard let old = existing.link, !old.pending, old != link, existing.payment == card,
                    card || (existing.site == target.host && existing.label.utf8.elementsEqual(item.username.utf8))
                else { continue }
            } else if !card && !names.insert(Data(item.username.utf8)).inserted {
                continue
            }
            result.append(
                Self(
                    target: target, source: .chromium(item), label: item.username, login: !card,
                    payment: card, automatic: !card && policy.automaticSignIn && item.allowsAutomaticSignIn,
                    transfer: link, previous: existing))
        }
        return result
    }
}

extension AvenStore {
    package func profileVaultAvailable(_ id: UUID) -> Bool {
        usesProfileData(id) && (engine == nil || engine?.supportsAvenProfileData == true)
    }

    public func canSaveProfileEntry(_ url: URL, page: AVPage, profile: String) -> Bool {
        guard let id = UUID(uuidString: profile), let tab = UUID(uuidString: page.identifier),
            profileVaultAvailable(id), pages[tab] === page
        else { return false }
        return profileForSave(tab, page: page, url: url, profile: id)
    }

    package func autofillSettings(_ profile: UUID) -> [String: Any] {
        guard profileVaultAvailable(profile) else { return engineProfileSettings[profile] ?? [:] }
        if engine == nil { return localProfiles.standaloneSettings(profile) }
        return localProfiles.settings(profile, snapshot: engineProfileSettings[profile] ?? [:])
    }

    package func setAutofillSetting(_ id: UUID, key: String, enabled: Bool) {
        if engine != nil {
            refreshProfileSettings(id, changes: [key: enabled])
        } else if !profileVaultAvailable(id) || !localProfiles.editOffline(id, key: key, enabled: enabled) {
            error = "Couldn’t save autofill settings."
        }
    }

    func requestSettings(
        _ id: UUID, engine: AVEngine, changes: [String: Any], background: Bool,
        completion: @escaping ([String: Any]?, String?) -> Void
    ) {
        guard profileVaultAvailable(id) else {
            if background { completion(nil, nil); return }
            engine.profileSettings(id.uuidString, changes: changes) { snapshot, failure in
                MainActor.assumeIsolated { completion(snapshot, failure) }
            }
            return
        }
        let profiles = localProfiles
        if !background && !changes.isEmpty { profiles.maintenance.invalidate(id) }
        let version = profiles.maintenance.version(id)
        let keys = background ? Set<String>() : Set(changes.keys)
        profiles.settingsQueue.submit(id) { [weak self] done in
            guard let self, profileVaultAvailable(id),
                !background || version == profiles.maintenance.version(id)
            else { completion(nil, nil); done(); return }
            engine.profileSettings(id.uuidString, changes: changes) { [weak self] snapshot, failure in
                MainActor.assumeIsolated {
                    defer { done() }
                    guard self?.profileVaultAvailable(id) == true else { completion(nil, nil); return }
                    if let snapshot, failure == nil {
                        profiles.recordSettings(id, snapshot: snapshot, changes: keys)
                    }
                    completion(snapshot, failure)
                }
            }
        }
    }

    func providerSettings(_ profile: UUID, changes: [String: Bool] = [:]) async throws -> [String: Any] {
        guard profileVaultAvailable(profile) else { throw ProfileVaultError.unavailable }
        guard let engine else { return localProfiles.standaloneSettings(profile) }
        let version = localProfiles.maintenance.version(profile)
        let snapshot: [String: Any]? = await withCheckedContinuation { continuation in
            requestSettings(profile, engine: engine, changes: changes, background: true) { settings, failure in
                continuation.resume(returning: failure == nil ? settings : nil)
            }
        }
        guard profileVaultAvailable(profile), let snapshot, !Task.isCancelled,
            version == localProfiles.maintenance.version(profile)
        else { throw ProfileVaultError.unavailable }
        return snapshot
    }

    func fillPolicy(_ profile: UUID, host: String? = nil) async throws -> ProfileFillPolicy {
        let snapshot = try await providerSettings(profile)
        var effective = localProfiles.autofill(profile, snapshot: snapshot)
        if let host, !localProfiles.permitsAutomaticSignIn(profile, host: host) {
            effective["automaticSignIn"] = false
        }
        return ProfileFillPolicy(effective)
    }

    // Called only after the native save prompt was accepted and Chromium rechecked the document.
    public func saveProfileFields(_ fields: [String: String], url: URL, page: AVPage, profile: String) {
        guard let id = UUID(uuidString: profile), let tab = UUID(uuidString: page.identifier),
            pages[tab] === page, profileForSave(tab, page: page, url: url, profile: id)
        else { return }
        Task {
            do {
                let policy = try await fillPolicy(id)
                guard pages[tab] === page, profileForSave(tab, page: page, url: url, profile: id) else {
                    throw ProfileVaultError.stale
                }
                if let password = fields["password"], let username = fields["username"] {
                    try await localProfiles.vault.saveLogin(
                        profile: id, url: url, username: username, password: password,
                        replace: false, policy: policy)
                } else {
                    try await localProfiles.vault.saveContact(profile: id, fields: fields, policy: policy)
                }
                localProfiles.vaultRevision = UUID()
                showToast("Saved", tabID: tab)
            } catch ProfileVaultError.duplicate {
                showToast("Login already saved. Update it in Autofill settings.", symbol: "key", tabID: tab)
            } catch {
                showToast("Couldn’t save this item", symbol: "exclamationmark.triangle", tabID: tab)
            }
        }
    }

    private func profileForSave(_ tab: UUID, page: AVPage, url: URL, profile: UUID) -> Bool {
        guard usesProfileData(profile), self.profile(forTab: tab) == profile, !page.accessLocked,
            let host = ProfileSite.host(url), let committed = page.committedURL,
            ProfileSite.host(committed) == host, page.connectionSecurity == .secure
        else { return false }
        return true
    }

    package var fillTarget: ProfileFillTarget? {
        guard let id = selectedTab?.id, let profile = profileForFilling(id),
            let page = pageForDisplay(id), let url = page.committedURL, let host = ProfileSite.host(url),
            let document = page.profileDocument, !document.isEmpty,
            page.url == url, !page.accessLocked, !page.loading, page.failure == nil,
            page.connectionSecurity == .secure, readerArticle == nil, librarySection == nil
        else { return nil }
        return ProfileFillTarget(
            profile: profile, tab: id, page: ObjectIdentifier(page), document: document, url: url, host: host)
    }

    private func profileForFilling(_ id: UUID) -> UUID? {
        guard let profile = profile(forTab: id), profileVaultAvailable(profile) else { return nil }
        return profile
    }

    package func setSavedItemSharing(_ enabled: Bool, profile: UUID) -> Bool {
        guard profileVaultAvailable(profile) else { return false }
        if enabled && localProfiles.access(profile) != .off { return true }
        return localProfiles.setAccess(enabled ? .ask : .off, for: profile)
    }

    package func forgetLookupApproval(_ profile: UUID) -> Bool {
        guard profileVaultAvailable(profile), localProfiles.access(profile) == .remembered else { return false }
        return localProfiles.setAccess(.ask, for: profile)
    }

    package func beginLookup(_ target: ProfileFillTarget, approval: LookupApproval? = nil) -> ProfileLookup? {
        guard fillTarget == target else { return nil }
        switch localProfiles.access(target.profile) {
        case .off: return nil
        case .ask:
            guard let approval else { return nil }
            if approval == .remember && !localProfiles.setAccess(.remembered, for: target.profile) { return nil }
        case .remembered: break
        }
        return ProfileLookup(target: target, revision: localProfiles.accessRevision(target.profile))
    }

    private func valid(_ lookup: ProfileLookup?, for target: ProfileFillTarget) -> Bool {
        guard let lookup else { return false }
        return lookup.target == target && fillTarget == target && localProfiles.access(target.profile) != .off
            && lookup.revision == localProfiles.accessRevision(target.profile)
    }

    private func current(_ choice: ProfileFillChoice) -> Bool {
        if !choice.login && !choice.payment { return fillTarget == choice.target }
        return valid(choice.lookup, for: choice.target)
    }

    private func providerItems(
        _ target: ProfileFillTarget, lookup: ProfileLookup?, page: AVPage, passwords: Bool, cards: Bool
    ) async -> ([AVProfileLogin], Bool) {
        guard passwords || cards, let engine, valid(lookup, for: target) else { return ([], false) }
        return await withCheckedContinuation { continuation in
            guard
                engine.profileItems?(
                    target.profile.uuidString, passwords: passwords, cards: cards, page: page,
                    document: target.document,
                    reply: { items, partial in
                        continuation.resume(returning: (items ?? [], partial || items == nil))
                    }) != nil
            else { continuation.resume(returning: ([], false)); return }
        }
    }

    func confirmLinkedSubmission(_ entry: ProfileEntry, target: ProfileFillTarget, lookup: ProfileLookup?, page: AVPage)
        async -> Bool
    {
        guard entry.link != nil else { return true }
        let (current, partial) = await providerItems(target, lookup: lookup, page: page, passwords: true, cards: false)
        return !partial && valid(lookup, for: target) && ProfileFillChoice.permitsSubmission(entry, saved: current)
    }

    package func fillChoices(_ target: ProfileFillTarget, lookup: ProfileLookup? = nil) async throws -> (
        choices: [ProfileFillChoice], unavailable: Bool
    ) {
        func checkAccess() throws {
            guard !Task.isCancelled, fillTarget == target, lookup == nil || valid(lookup, for: target)
            else { throw ProfileVaultError.stale }
        }
        try checkAccess()
        guard lookup?.used != true else { throw ProfileVaultError.stale }
        lookup?.used = true
        let settings = try await fillPolicy(target.profile, host: target.host)
        let policy = lookup == nil ? settings.contactsOnly : settings
        try checkAccess()
        guard let page = pageForDisplay(target.tab) else { throw ProfileVaultError.stale }
        let entries = try? await localProfiles.vault.choices(
            target.profile, url: target.url, policy: policy, includeRenewals: true)
        try checkAccess()
        if lookup == nil {
            return (ProfileFillChoice.combine(entries ?? [], saved: [], target: target, policy: policy), entries == nil)
        }
        let saved = await providerItems(
            target, lookup: lookup, page: page, passwords: policy.logins, cards: policy.payments)
        try checkAccess()
        let removed = try? await localProfiles.vault.removals(target.profile)
        try checkAccess()
        let items = saved.0.filter { item in
            guard let key = item.sourceKey else { return true }
            return removed?.contains {
                $0.link.engine == .chromium && $0.link.key == key
                    && ($0.pending || $0.link.revision == item.sourceRevision)
            } != true
        }
        var choices = ProfileFillChoice.combine(entries ?? [], saved: items, target: target, policy: policy)
        for index in choices.indices { choices[index].lookup = lookup }
        return (entries == nil ? choices.filter { !$0.savesToAven } : choices, entries == nil || saved.1)
    }

    private func fillFeedback(for target: ProfileFillTarget) -> @Sendable (Bool) -> Void {
        { [weak self] filled in
            guard !filled else { return }
            Task { @MainActor in
                if self?.fillTarget == target {
                    self?.showToast("Select a matching field and try again", symbol: "key")
                }
            }
        }
    }

    package func fill(_ choice: ProfileFillChoice, in target: ProfileFillTarget) {
        guard current(choice), choice.target == target else { return }
        Task {
            do {
                guard current(choice) else { return }
                if choice.login || choice.payment {
                    let context = LAContext()
                    let operation =
                        choice.payment
                        ? "Fill this payment card on " : (choice.automatic ? "Sign in on " : "Fill a saved login on ")
                    guard
                        try await context.evaluatePolicy(
                            .deviceOwnerAuthentication,
                            localizedReason: (choice.savesToAven
                                ? "Save on this Mac and " + operation.lowercased() : operation) + target.host)
                    else { return }
                }
                let policy = try await fillPolicy(target.profile, host: target.host)
                guard current(choice), let page = pageForDisplay(target.tab),
                    page.nativeView.window?.isKeyWindow == true
                else { throw ProfileVaultError.stale }
                let automatic = choice.automatic && policy.automaticSignIn
                let report = fillFeedback(for: target)
                switch choice.source {
                case .chromium(let login):
                    guard choice.payment ? policy.payments : policy.logins,
                        choice.transfer == nil || choice.payment || policy.saveLogins,
                        authorizedProfileItem == nil
                    else { throw ProfileVaultError.stale }
                    if choice.savesToAven { authorizedProfileItem = choice }
                    defer { if authorizedProfileItem?.id == choice.id { authorizedProfileItem = nil } }
                    let filled = await login.fill(
                        automatic: automatic,
                        valid: { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self, self.current(choice),
                                    self.pageForDisplay(target.tab)?.nativeView.window?.isKeyWindow == true,
                                    !choice.savesToAven || self.authorizedProfileItem?.id == choice.id
                                else { return false }
                                return !automatic
                                    || self.localProfiles.permitsAutomaticSignIn(target.profile, host: target.host)
                            }
                        })
                    // Once receiveItem consumes the selection it reports transfer and form failures.
                    if !choice.savesToAven || authorizedProfileItem?.id == choice.id { report(filled) }
                case .aven(let entry):
                    let submit =
                        automatic
                        ? await confirmLinkedSubmission(entry, target: target, lookup: choice.lookup, page: page)
                        : false
                    guard current(choice) else { return }
                    try await localProfiles.vault.fill(entry, profile: target.profile, url: target.url, policy: policy)
                    {
                        [weak self, weak page] fields in
                        guard let self, let page, self.current(choice),
                            page.nativeView.window?.isKeyWindow == true,
                            !entry.payment || self.localProfiles.permitsPayments(target.profile)
                        else { return }
                        page.fillProfileFields?(
                            fields, url: target.url, document: target.document,
                            automaticSignIn: submit
                                && self.localProfiles.permitsAutomaticSignIn(target.profile, host: target.host),
                            completion: report)
                    }
                }
            } catch { showToast("Autofill unavailable", symbol: "key") }
        }
    }

    package func canCreateSuggestion(_ id: UUID) -> Bool {
        profileVaultAvailable(id) && engine?.createLinkedItem != nil
    }

    package func savePayment(_ fields: [String: String], profile: UUID, suggest: Bool = false) async throws {
        let policy = try await fillPolicy(profile)
        guard let card = ProfilePayment(fields) else { throw ProfileVaultError.invalid }
        let entry = try await localProfiles.vault.savePayment(profile: profile, fields: card.fields, policy: policy)
        try await publishEdit(entry, fields: card.fields, suggest: suggest)
    }

    package func profileEntries(_ id: UUID) async throws -> [ProfileEntry] {
        guard usesProfileData(id) else { throw ProfileVaultError.unavailable }
        let result = try await localProfiles.vault.entries(id)
        guard usesProfileData(id), !Task.isCancelled else { throw ProfileVaultError.stale }
        return result
    }

    package func removeEntry(_ entry: ProfileEntry, profile: UUID) async throws {
        guard usesProfileData(profile) else { throw ProfileVaultError.unavailable }
        let removal = try await localProfiles.vault.remove(entry, profile: profile)
        localProfiles.vaultRevision = UUID()
        if let removal { try await retryRemoval(removal) }
    }

    package func saveEntry(
        profile: UUID, site: String?, fields: [String: String], replace: Bool, suggest: Bool = false
    ) async throws {
        let policy = try await fillPolicy(profile)
        if let site {
            guard let host = ProfileSite.parse(site), let url = URL(string: "https://" + host),
                let password = fields["password"]
            else { throw ProfileVaultError.invalid }
            let entry = try await localProfiles.vault.saveLogin(
                profile: profile, url: url, username: fields["username"] ?? "",
                password: password, replace: replace, policy: policy)
            try await publishEdit(
                entry, fields: ["username": fields["username"] ?? "", "password": password], suggest: suggest)
        } else {
            try await localProfiles.vault.saveContact(profile: profile, fields: fields, policy: policy)
            localProfiles.vaultRevision = UUID()
        }
    }
}

extension AvenStore {
    func transferStore(for page: AVPage) -> AvenStore? {
        guard let tab = UUID(uuidString: page.identifier), engineOwner.pages[tab] === page else { return nil }
        if let windows = engineOwner.regularWindows { return windows.displayStore(for: tab) }
        return engineOwner
    }

    // Only the active, device-authenticated picker selection can be committed by a native adapter.
    public func acceptProfileItem(
        _ fields: [String: String], key: String, profile: String, page: AVPage,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        guard let store = transferStore(for: page) else { completion(false); return }
        store.receiveItem(fields, key: key, profile: profile, page: page, completion: completion)
    }

    private func receiveItem(
        _ fields: [String: String], key: String, profile: String, page: AVPage,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        guard let choice = authorizedProfileItem, let link = choice.transfer, link.key == key,
            choice.target.profile.uuidString == profile, choice.target.page == ObjectIdentifier(page),
            current(choice), page.nativeView.window?.isKeyWindow == true,
            choice.payment == (fields["cc-number"] != nil),
            choice.payment || fields["username"]?.utf8.elementsEqual(choice.label.utf8) == true
        else { completion(false); return }
        authorizedProfileItem = nil
        let target = choice.target
        Task {
            do {
                let policy = try await fillPolicy(target.profile, host: target.host)
                guard current(choice), page.nativeView.window?.isKeyWindow == true else {
                    throw ProfileVaultError.stale
                }
                let entry = try await localProfiles.vault.adopt(
                    profile: target.profile, url: target.url,
                    fields: fields, link: link, replacing: choice.previous, policy: policy)
                localProfiles.vaultRevision = UUID()
                guard current(choice), page.nativeView.window?.isKeyWindow == true else {
                    throw ProfileVaultError.stale
                }
                let automatic = choice.automatic && policy.automaticSignIn
                try await localProfiles.vault.fill(entry, profile: target.profile, url: target.url, policy: policy) {
                    [weak self, weak page] values in
                    guard let self, let page, self.current(choice), page.nativeView.window?.isKeyWindow == true,
                        !entry.payment || self.localProfiles.permitsPayments(target.profile),
                        let fill = page.fillProfileFields
                    else { completion(false); return }
                    fill(
                        values, target.url, target.document,
                        automatic && self.localProfiles.permitsAutomaticSignIn(target.profile, host: target.host),
                        { [report = self.fillFeedback(for: target)] filled in
                            completion(filled)
                            report(filled)
                        })
                }
            } catch ProfileVaultError.duplicate {
                completion(false)
                showToast("Already saved. Choose the existing item in Autofill.", symbol: "key")
            } catch {
                completion(false)
                showToast(
                    "Couldn’t save this item. Check your saved details.", symbol: "exclamationmark.triangle")
            }
        }
    }

    // Only publish the new values entered by the user. Never enumerate or export archive contents.
    private func publishEdit(_ entry: ProfileEntry, fields: [String: String], suggest: Bool) async throws {
        localProfiles.vaultRevision = UUID()
        if entry.link == nil && suggest {
            do { try await createSuggestion(entry, fields: fields) } catch { throw ProfileVaultError.unconfirmedCopy }
            return
        }
        guard let link = entry.link, link.pending, link.engine == .chromium else { return }
        do { try await confirmEdit(entry, link: link, fields: fields) } catch { throw ProfileVaultError.unsynchronized }
    }

    private func createSuggestion(_ entry: ProfileEntry, fields: [String: String]) async throws {
        let id = entry.profile
        guard canCreateSuggestion(id), let engine, !Task.isCancelled else { throw ProfileVaultError.stale }
        let reason =
            entry.payment
            ? "Also save this card for built-in payment suggestions on this Mac"
            : "Also save this login for built-in suggestions on " + (entry.site ?? "")
        guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason),
            !Task.isCancelled
        else { throw ProfileVaultError.stale }
        let policy = try await fillPolicy(id)
        guard entry.payment ? policy.payments : policy.saveLogins else { throw ProfileVaultError.stale }
        let version = localProfiles.maintenance.version(id)
        try await localProfiles.vault.createSuggestion(for: entry) { [weak self] in
            guard let self, self.canCreateSuggestion(id), !Task.isCancelled else { return nil }
            return await withCheckedContinuation { continuation in
                guard
                    engine.createLinkedItem?(
                        id.uuidString, site: entry.site, fields: fields,
                        valid: { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self, self.canCreateSuggestion(id),
                                    self.localProfiles.maintenance.version(id) == version
                                else { return false }
                                return !entry.payment || self.localProfiles.permitsPayments(id)
                            }
                        },
                        reply: { key, revision in
                            guard let key, let revision else { continuation.resume(returning: nil); return }
                            continuation.resume(
                                returning: VaultLink(
                                    engine: .chromium, key: key,
                                    revision: revision, allowsSignIn: false))
                        }) != nil
                else { continuation.resume(returning: nil); return }
            }
        }
        localProfiles.vaultRevision = UUID()
    }

    private func confirmEdit(_ entry: ProfileEntry, link: VaultLink, fields: [String: String]) async throws {
        guard usesProfileData(entry.profile), let engine else {
            throw ProfileVaultError.stale
        }
        let approved = try await LAContext().evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Also update the original saved item on this Mac")
        guard approved, !Task.isCancelled, usesProfileData(entry.profile),
            try await localProfiles.vault.entries(entry.profile).contains(entry)
        else { throw ProfileVaultError.stale }
        let revision: String? = await withCheckedContinuation { continuation in
            guard
                engine.updateLinkedItem?(
                    link.key, revision: link.revision, profile: entry.profile.uuidString,
                    site: entry.site, fields: fields,
                    valid: { [weak self] in
                        MainActor.assumeIsolated { self?.usesProfileData(entry.profile) == true }
                    }, reply: { continuation.resume(returning: $0) }) != nil
            else { continuation.resume(returning: nil); return }
        }
        guard let revision else { throw ProfileVaultError.stale }
        try await localProfiles.vault.acknowledge(entry, revision: revision)
        localProfiles.vaultRevision = UUID()
    }
}
