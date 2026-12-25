import AuthenticationServices
import AvenBridge
import AvenCore
import Foundation
import LocalAuthentication

/// The only input here is the file selected in the system panel. No browser directories or databases.
enum VaultTransferFile {
    static func read(_ file: URL) throws -> ProfileVaultTransfer {
        guard file.isFileURL else { throw ProfileDataImportError.invalidFile }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ProfileDataImportError.invalidFile
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let input = try handle.read(upToCount: ProfileVaultTransfer.byteLimit + 1),
            input.count <= ProfileVaultTransfer.byteLimit
        else { throw ProfileDataImportError.invalidFile }
        var batch = ProfileVaultTransfer()
        if file.pathExtension.lowercased() == "csv" {
            try batch.passwordsCSV(input)
        } else if #available(macOS 26, *), file.pathExtension.lowercased() == "json" {
            let transfer = try JSONDecoder().decode(ASExportedCredentialData.self, from: input)
            guard transfer.formatVersion == .v1, transfer.accounts.count == 1, let account = transfer.accounts.first,
                account.items.count <= 10_000
            else { throw ProfileDataImportError.unsupportedFormat }
            for item in account.items {
                for credential in item.credentials {
                    switch credential {
                    case .basicAuthentication(let login):
                        guard let urls = item.scope?.urls, urls.count == 1, let url = urls.first,
                            let password = login.password?.value
                        else { try batch.skip(); continue }
                        try batch.login(url, username: login.userName?.value ?? "", password: password)
                    case .creditCard(let card):
                        // Never pass the verification number, PIN or arbitrary extension fields to the vault.
                        try batch.payment(
                            number: card.number?.value ?? "", name: card.fullName?.value ?? "",
                            expiry: card.expiryDate?.value ?? "")
                    default: try batch.skip()
                    }
                }
            }
        } else {
            throw ProfileDataImportError.unsupportedFormat
        }
        return batch
    }
}

package enum ProfileRemovalError: Error { case pending, changed }

extension AvenStore {
    package func importVaultFile(_ file: URL, profile: UUID) async throws -> ProfileImportSummary {
        guard profileVaultAvailable(profile), let name = workspace.profiles.first(where: { $0.id == profile })?.name
        else { throw ProfileVaultError.unavailable }
        let owner = engineOwner
        try owner.profilesImporting.begin(
            profile, in: owner.workspace, privateSession: isPrivate,
            compatibleEngine: engine == nil || engine?.bridgeVersion == AVBridgeVersion)
        defer { owner.profilesImporting.finish(profile) }
        let approved = try await LAContext().evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Import saved logins and payment cards into “" + name + "”")
        guard approved, profileVaultAvailable(profile), !Task.isCancelled else { throw ProfileVaultError.stale }
        let batch = try await Task.detached(priority: .userInitiated) { try VaultTransferFile.read(file) }.value
        let policy = try await fillPolicy(profile)
        guard profileVaultAvailable(profile), !Task.isCancelled else { throw ProfileVaultError.stale }
        let result = try await localProfiles.vault.importTransfer(batch, profile: profile, policy: policy)
        localProfiles.vaultRevision = UUID()
        return result
    }

    public func profileItemRemoved(_ key: String, revision: String, profile: String) {
        guard let id = UUID(uuidString: profile), usesProfileData(id) else { return }
        Task {
            guard usesProfileData(id) else { return }
            do {
                if try await localProfiles.vault.removedByEngine(.chromium, key: key, revision: revision, profile: id) {
                    localProfiles.vaultRevision = UUID()
                }
            } catch { showToast("Couldn’t finish removing a saved item", symbol: "exclamationmark.triangle") }
        }
    }

    package func pendingRemovals(_ profile: UUID) async throws -> [VaultRemoval] {
        guard usesProfileData(profile) else { throw ProfileVaultError.stale }
        let removals = try await localProfiles.vault.removals(profile)
        guard usesProfileData(profile) else { throw ProfileVaultError.stale }
        return removals.filter(\.pending)
    }

    // Both adapters report completed page loads here, even with visit history disabled.
    @discardableResult
    func maintainProfile(_ id: UUID) -> Task<Void, Never>? {
        guard engine != nil, profileVaultAvailable(id), localProfiles.maintenance.begin(id) else { return nil }
        let profiles = localProfiles
        return Task(priority: .utility) { [weak self] in
            defer { profiles.maintenance.finish(id) }
            guard let self, profileVaultAvailable(id) else { return }
            do {
                let snapshot = try await providerSettings(id)
                let changes = profiles.restrictions(id, snapshot: snapshot)
                if !changes.isEmpty { _ = try await providerSettings(id, changes: changes) }
                for removal in try await profiles.vault.removalBatch(id, engine: .chromium) {
                    guard profileVaultAvailable(id), !Task.isCancelled else { return }
                    do { try await retryRemoval(removal) } catch ProfileRemovalError.changed {
                        showToast("A newer copy was kept.", symbol: "exclamationmark.triangle")
                    } catch { continue }
                }
            } catch {
                // A failed read is never evidence of a deletion. Try again on a later visit.
            }
        }
    }

    package func retryRemoval(_ removal: VaultRemoval) async throws {
        let id = removal.profile
        guard removal.pending, removal.link.engine == .chromium, profileVaultAvailable(id),
            let engine, localProfiles.maintenance.claim(removal)
        else { throw ProfileRemovalError.pending }
        defer { localProfiles.maintenance.release(removal) }
        do {
            _ = try await fillPolicy(id)
            guard try await pendingRemovals(id).contains(removal) else { return }
        } catch { throw ProfileRemovalError.pending }
        guard profileVaultAvailable(id), !Task.isCancelled else { throw ProfileVaultError.stale }
        let (removed, conflict): (Bool, Bool) = await withCheckedContinuation { continuation in
            guard
                engine.removeLinkedItem?(
                    removal.link.key, revision: removal.link.revision, profile: id.uuidString,
                    site: removal.site,
                    valid: { [weak self] in
                        MainActor.assumeIsolated { self?.profileVaultAvailable(id) == true }
                    }, reply: { continuation.resume(returning: ($0, $1)) }) != nil
            else { continuation.resume(returning: (false, false)); return }
        }
        guard usesProfileData(id) else { throw ProfileVaultError.stale }
        if !removed && !conflict {
            if try await pendingRemovals(id).contains(removal) { throw ProfileRemovalError.pending }
            return
        }
        do { try await localProfiles.vault.finishRemoval(removal) } catch { throw ProfileRemovalError.pending }
        localProfiles.vaultRevision = UUID()
        if conflict { throw ProfileRemovalError.changed }
    }
}
