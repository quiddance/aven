import AppKit
import AvenBridge
import AvenKit
import Darwin

private struct VaultSmokeFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension EngineSmoke {
    func checkPrivateStorage() async {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-private-storage-interactive") {
                await checkInteractivePrivateStorage()
                return
            }
            let store = shortcutStore
            let secret = "vault-smoke-dummy-password"
            let marker = "aven-private-storage-fixture"
            var fixtureSpaces = [UUID]()
            func require(_ value: Bool, _ message: String) throws {
                if !value { throw VaultSmokeFailure(message) }
            }
            do {
                guard engine.supportsEncryptedProfileStorage == true, let root = engine.profileStorageRoot ?? nil else {
                    throw VaultSmokeFailure("Native encrypted storage capability is unavailable")
                }
                try store.configureStorageRecoveryFixture()
                let id = UUID(), regular = store.space.id
                fixtureSpaces.append(id)
                let created = await store.addPrivateSpace(id: id, name: marker, method: .password, secret: secret)
                try require(
                    created,
                    "Private Space creation failed: \(store.privateSpaces.failure ?? store.error ?? "unknown error")")
                try require(store.space.protection?.storageVersion == 2, "New Private Space did not use custos")
                let profile = store.space.profileID
                let profileDirectory = root.appendingPathComponent("Profile " + profile.uuidString)
                let mountedFilesystem =
                    try FileManager.default.attributesOfItem(atPath: profileDirectory.path)[.systemNumber] as? NSNumber
                let parentFilesystem =
                    try FileManager.default.attributesOfItem(atPath: root.path)[.systemNumber] as? NSNumber
                try require(
                    mountedFilesystem != parentFilesystem, "Private profile is not on a mounted encrypted filesystem")
                store.navigate(fixture.appendingPathComponent("private-write").absoluteString)
                try require(
                    await waitFor({ store.selectedPage?.title == "empty-empty" && store.selectedPage?.loading == false }
                    ), "Private page did not write its fixture data")
                store.navigate(fixture.appendingPathComponent("private-read").absoluteString)
                try require(
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    }), "Private cookies and local storage were not available")
                let oldPage = store.selectedPage
                try await store.downloads.saveScreenshot(
                    Data(marker.utf8), profile: profile, host: "fixture.test",
                    directory: store.workspaceURL.deletingLastPathComponent().appendingPathComponent("Screenshots"))
                let capture = try requireCapture(store, profile: profile)
                let capturedURL = URL(fileURLWithPath: capture.path).resolvingSymlinksInPath()
                let capturedFilesystem =
                    try FileManager.default.attributesOfItem(atPath: capturedURL.path)[.systemNumber] as? NSNumber
                try require(
                    capturedURL.path.hasPrefix(profileDirectory.resolvingSymlinksInPath().path + "/.aven-private/")
                        && capturedFilesystem == mountedFilesystem,
                    "Private capture escaped the encrypted profile: \(capture.path) (expected \(profileDirectory.path))"
                )
                let exported = store.workspaceURL.deletingLastPathComponent().appendingPathComponent("export.json")
                try store.workspace.export(to: exported)
                let export = try String(contentsOf: exported, encoding: .utf8)
                try require(
                    !export.contains(marker) && !export.contains(profile.uuidString) && !export.contains(id.uuidString),
                    "Export included private identity or content")
                store.selectSpace(regular)
                try require(!store.isSpaceLocked(id), "Switching Spaces locked an encrypted profile")
                store.selectSpace(id)
                store.privateSpaces.lock(id)
                try require(store.isSpaceLocked(id), "Manual lock did not revoke access immediately")
                try require(
                    await waitFor(
                        {
                            !store.privateSpaces.sealingSpaces.contains(id)
                                && ((try? FileManager.default.attributesOfItem(atPath: profileDirectory.path)[
                                    .systemNumber] as? NSNumber) ?? nil) == parentFilesystem
                        }, iterations: 450),
                    "Private profile did not finish sealing: \(store.privateSpaces.failure ?? "unknown error")")
                let saved = try String(contentsOf: store.workspaceURL, encoding: .utf8)
                try require(!saved.contains(marker), "Private metadata remained in the ordinary workspace")
                do {
                    try Data(marker.utf8).write(to: profileDirectory.appendingPathComponent("plaintext-denial-fixture"))
                    throw VaultSmokeFailure("Sealed mountpoint accepted plaintext")
                } catch is CocoaError {}
                let denied: AVPage? = await withCheckedContinuation { continuation in
                    engine.createPage(UUID().uuidString, profile: profile.uuidString) { page, _ in
                        continuation.resume(returning: page)
                    }
                }
                try require(denied == nil, "Native page creation bypassed a sealed profile")
                if let oldPage {
                    oldPage.setVisible(true)
                    oldPage.focus()
                    oldPage.reload()
                    oldPage.perform(.developerTools)
                    try require(
                        oldPage.title.isEmpty && !oldPage.loading && oldPage.audioMuted
                            && oldPage.screenshotViewport.isEmpty,
                        "A retained closed page was still active")
                }
                try require(
                    !(await store.unlockSpace(id, secret: "incorrect-dummy-password")),
                    "Incorrect password unlocked storage")
                try await waitForPasswordRetry(store, space: id)
                try require(
                    await store.unlockSpace(id, secret: secret),
                    "Correct password did not remount the profile: \(store.privateSpaces.failure ?? "unknown error")")
                try require(
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    }), "Private website data did not survive locking (\(store.selectedPage?.title ?? "no page"))")
                try require(store.selectedPage !== oldPage, "Unlock reused a page from the sealed profile")
                var timings = [[String: Double]]()
                for _ in 0..<3 {
                    timings.append(try await store.measureStorageLockFixture(id, secret: secret))
                    try require(
                        await waitFor({
                            store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                        }),
                        "Warm unlock lost private website data")
                }
                let sleepTiming = try await store.measureStorageLockFixture(id, secret: secret, sleeping: true)
                try require(
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    }),
                    "Sleep sealing lost private website data")
                try JSONSerialization.data(
                    withJSONObject: ["warm": timings, "synthetic_sleep": sleepTiming], options: .prettyPrinted
                )
                .write(to: resultURL.deletingLastPathComponent().appendingPathComponent("private-storage-timings.json"))
                try require(
                    await waitFor({ store.downloads.media.first(where: { $0.id == capture.id })?.previewURL != nil }),
                    "Private capture was unavailable after remount")
                try require(
                    !(await store.removeSpaceProtection(id, secret: "incorrect-dummy-password")),
                    "An already unlocked profile bypassed fresh removal authentication")
                try require(store.space.protection != nil, "Wrong removal secret changed protection")
                try await waitForPasswordRetry(store, space: id)
                let replacement = "vault-smoke-replacement-password"
                let enrollment = try requireEnrollment(store)
                try require(
                    await store.changeSpaceProtection(
                        id, currentSecret: secret, method: .password,
                        newSecret: replacement),
                    "In-place password change failed: \(store.privateSpaces.failure ?? "unknown")")
                try require(
                    store.space.profileID == profile && store.space.protection?.credentialID == enrollment,
                    "Credential change replaced profile or enrollment")
                try require(
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    }),
                    "Credential change lost website data")
                store.privateSpaces.lock(id)
                try require(
                    await waitFor(
                        {
                            !store.privateSpaces.sealingSpaces.contains(id) && store.isSpaceLocked(id)
                                && ((try? FileManager.default.attributesOfItem(atPath: profileDirectory.path)[
                                    .systemNumber] as? NSNumber) ?? nil) == parentFilesystem
                        },
                        iterations: 450), "Password change did not seal")
                try require(!(await store.unlockSpace(id, secret: secret)), "Old password still unlocks changed vault")
                try await store.checkCopiedVaultRecoveryFixture(id)
                checks += [
                    "private-relocated-backup-recovery", "private-wrong-kit-retry", "private-hardware-rebind-recovery",
                ]
                let key = store.workspaceURL.deletingLastPathComponent()
                    .appendingPathComponent("Recovery-" + enrollment.uuidString + ".aven-recovery")
                try require(
                    await store.recoverSpaceProtection(id, key: key, newSecret: secret),
                    "Recovery-key reset failed: \(store.privateSpaces.failure ?? "unknown")")
                try require(
                    store.space.profileID == profile && store.space.protection?.credentialID == enrollment,
                    "Recovery replaced profile or enrollment")
                try require(
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    }),
                    "Recovery lost website data")
                checks += ["private-in-place-password-change", "private-recovery-key-reset"]
                try require(
                    await store.removeSpaceProtection(id, secret: secret),
                    "Removing encryption failed: \(store.error ?? "unknown error")")
                try require(store.space.protection == nil, "Removal left the Space protected")
                store.navigate(fixture.appendingPathComponent("private-read").absoluteString)
                try require(
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    }), "Removing protection lost website data")
                checks += [
                    "private-profile-encrypted", "private-export-excluded", "private-manual-lock-sealed",
                    "private-password-remount", "private-protection-removal",
                    "private-removal-fresh-auth",
                ]

                finish(error: nil)
            } catch {
                for id in fixtureSpaces where store.workspace.spaces.first(where: { $0.id == id })?.protection != nil {
                    store.selectSpace(id)
                    _ = await store.removeSpaceProtection(id, secret: secret)
                }
                finish(error: error.localizedDescription)
            }
        #else
            finish(error: "The encrypted storage fixture requires a debug build")
        #endif
    }

    #if DEBUG
        private func checkInteractivePrivateStorage() async {
            let store = shortcutStore, id = UUID()
            let password = "interactive-fixture-password"
            do {
                try store.configureStorageRecoveryFixture()
                guard store.privateSpaces.supportsDeviceAuthentication,
                    let root = engine.profileStorageRoot ?? nil,
                    await store.addPrivateSpace(
                        id: id, name: "Private Space hardware check", method: .deviceOwner, secret: "")
                else {
                    throw VaultSmokeFailure("Device enrollment failed: \(store.privateSpaces.failure ?? "unavailable")")
                }
                let profile = store.space.profileID, enrollment = try requireEnrollment(store)
                let directory = root.appendingPathComponent("Profile " + profile.uuidString)
                let parentFS = try FileManager.default.attributesOfItem(atPath: root.path)[.systemNumber] as? NSNumber
                store.navigate(fixture.appendingPathComponent("private-write").absoluteString)
                guard
                    await waitFor({ store.selectedPage?.title == "empty-empty" && store.selectedPage?.loading == false }
                    )
                else {
                    throw VaultSmokeFailure("Device fixture could not write website data")
                }
                guard await store.changeSpaceProtection(id, currentSecret: "", method: .password, newSecret: password),
                    store.space.profileID == profile, store.space.protection?.credentialID == enrollment,
                    await store.changeSpaceProtection(
                        id, currentSecret: password, method: .deviceOwner, newSecret: password)
                else {
                    throw VaultSmokeFailure(
                        "Device/password route replacement failed: \(store.privateSpaces.failure ?? "unknown")")
                }
                guard try await store.privateSpaceAvailability(id).hasPasswordFallback else {
                    throw VaultSmokeFailure("Combined hardware/password route was not retained")
                }
                store.navigate(fixture.appendingPathComponent("private-read").absoluteString)
                guard
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    })
                else {
                    throw VaultSmokeFailure("Credential replacement lost website data")
                }
                let tabs = store.space.tabs.map(\.id)
                let sleep = PrivateStorageSleepObservation()
                let observation = NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
                ) { _ in MainActor.assumeIsolated { sleep.observed = true } }
                defer { NSWorkspace.shared.notificationCenter.removeObserver(observation) }
                FileHandle.standardError.write(Data("AVEN_PRIVATE_SLEEP_READY\n".utf8))
                guard await waitFor({ sleep.observed && store.isSpaceLocked(id) }, iterations: 6000) else {
                    throw VaultSmokeFailure("No manual Mac lock/sleep was observed")
                }
                guard
                    await waitFor(
                        {
                            !store.privateSpaces.sealingSpaces.contains(id)
                                && ((try? FileManager.default.attributesOfItem(atPath: directory.path)[.systemNumber]
                                    as? NSNumber) ?? nil) == parentFS
                        }, iterations: 6000)
                else { throw VaultSmokeFailure("Mac lock/sleep did not seal the profile") }
                FileHandle.standardError.write(Data("AVEN_PRIVATE_SLEEP_SEALED\n".utf8))
                guard await store.unlockSpace(id), store.space.tabs.map(\.id) == tabs,
                    await waitFor({
                        store.selectedPage?.title == "private-private" && store.selectedPage?.loading == false
                    })
                else { throw VaultSmokeFailure("Device unlock did not restore tabs and website data") }
                // Keep the hardware fixture isolated; finish with a normal native seal.
                store.privateSpaces.lock(id)
                guard
                    await waitFor(
                        {
                            !store.privateSpaces.sealingSpaces.contains(id)
                                && ((try? FileManager.default.attributesOfItem(atPath: directory.path)[.systemNumber]
                                    as? NSNumber) ?? nil) == parentFS
                        }, iterations: 450)
                else { throw VaultSmokeFailure("Hardware fixture did not finish sealing") }
                checks += [
                    "private-device-enrollment", "private-device-password-replacement",
                    "private-device-password-fallback",
                    "private-mac-lock-sleep",
                    "private-device-restore-organization",
                ]
                finish(error: nil)
            } catch { finish(error: error.localizedDescription) }
        }
    #endif

    private func waitForPasswordRetry(_ store: AvenStore, space: UUID) async throws {
        let seconds = try await store.privateSpaceAvailability(space).passwordWait
        if seconds > 0 { try await Task.sleep(for: .seconds(Double(seconds))) }
    }

    private func requireEnrollment(_ store: AvenStore) throws -> UUID {
        guard let id = store.space.protection?.credentialID else { throw VaultSmokeFailure("Missing enrollment") }
        return id
    }

    private func requireCapture(_ store: AvenStore, profile: UUID) throws -> DownloadRecord {
        guard let record = store.downloads.media.first(where: { $0.profile == profile }) else {
            throw VaultSmokeFailure("Private capture did not enter its encrypted downloads index")
        }
        return record
    }
}

#if DEBUG
    @MainActor
    private final class PrivateStorageSleepObservation { var observed = false }
#endif
