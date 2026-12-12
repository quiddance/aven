#if DEBUG
    import AvenCore
    import CustosMac
    import Darwin
    import Foundation

    extension AvenStore {
        package func measureStorageLockFixture(_ id: UUID, secret: String, sleeping: Bool = false) async throws
            -> [String: Double]
        {
            try configureStorageRecoveryFixture()
            guard let space = workspace.spaces.first(where: { $0.id == id }),
                let storage = privateStorage, let before = storage.sessions[space.profileID]
            else { throw SpaceStorageError.unavailable }
            let clock = ContinuousClock()
            let started = clock.now
            if sleeping {
                guard protectedSleep != nil else { throw SpaceStorageError.unavailable }
                privateSpaces.systemWillSleep()
            } else {
                privateSpaces.lock(id)
            }
            defer { if sleeping, privateSpaces.authenticationSuspended { privateSpaces.systemDidWake() } }
            var request: SleepAcknowledgement?
            if sleeping {
                let completed = await withCheckedContinuation { continuation in
                    request = SleepAcknowledgement(wait: { await self.waitForProtectedStorage() }) { expired in
                        continuation.resume(returning: !expired)
                    }
                }
                guard completed else { throw SpaceStorageError.busy }
            } else {
                let deadline = clock.now.advanced(by: .seconds(60))
                while storageSealingTasks[id] != nil || storage.sessions[space.profileID] != nil {
                    guard clock.now < deadline else { throw SpaceStorageError.busy }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            _ = request
            guard storage.sessions[space.profileID] == nil,
                !workspace.unsealedSpaces.contains(id), isSpaceLocked(id),
                try storage.vault(space) === before.vault,
                try await before.vault.storageIsSealed()
            else { throw SpaceStorageError.invalidData }
            do {
                _ = try SpaceStorageFiles.payload(before.mount)
                throw SpaceStorageError.invalidData
            } catch SpaceStorageError.unsafePath {}
            let locked = clock.now
            if sleeping { privateSpaces.systemDidWake() }
            guard await unlockSpace(id, secret: secret), let after = storage.sessions[space.profileID],
                after.vault === before.vault, after.mount.ticket != before.mount.ticket
            else { throw SpaceStorageError.invalidData }
            let finished = clock.now
            func milliseconds(_ duration: Duration) -> Double {
                Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
            }
            return [
                "lock_ms": milliseconds(started.duration(to: locked)),
                "unlock_ms": milliseconds(locked.duration(to: finished)),
            ]
        }

        package func configureStorageRecoveryFixture() throws {
            var rootInfo = stat(), stateInfo = stat()
            guard ProcessInfo.processInfo.arguments.contains("--aven-smoke-private-storage-only"),
                workspaceURL.deletingLastPathComponent().lastPathComponent.hasPrefix("aven-smoke-"),
                let root = engine?.profileStorageRoot ?? nil, root.lastPathComponent == "profiles",
                stat(root.deletingLastPathComponent().path, &rootInfo) == 0,
                stat(workspaceURL.deletingLastPathComponent().path, &stateInfo) == 0,
                rootInfo.st_dev == stateInfo.st_dev, rootInfo.st_ino == stateInfo.st_ino,
                let storage = privateStorage
            else { throw SpaceStorageError.unsafePath }
            let directory = workspaceURL.deletingLastPathComponent()
            storage.recoveryKeySaver = { bytes, id in
                try RecoveryKeyFile.writeAndReadBack(
                    bytes,
                    to: directory.appendingPathComponent("Recovery-" + id.uuidString + ".aven-recovery"), excluding: [])
            }
        }

        package func checkCopiedVaultRecoveryFixture(_ id: UUID) async throws {
            try configureStorageRecoveryFixture()
            guard let space = workspace.spaces.first(where: { $0.id == id }),
                privateSpaces.isUnlocked(space) == false, let storage = privateStorage,
                storage.sessions[space.profileID] == nil, let protection = space.protection
            else { throw SpaceStorageError.busy }
            let base = workspaceURL.deletingLastPathComponent()
            let identity = SpaceStorageIdentity(space, protection: protection)
            let keyURL = base.appendingPathComponent(
                "Recovery-" + protection.credentialID.uuidString + ".aven-recovery")
            var kit = try RecoveryKeyFile.read(keyURL)
            defer { kit.resetBytes(in: 0..<kit.count) }
            let password = "copied-vault-fixture-password"
            let source = try storage.vault(space)
            try await source.recover(kit: kit, replacement: password)
            let mounted = try await source.unlock(secret: password, authentication: nil)
            let marker = Data("copied-private-vault-fixture".utf8)
            try marker.write(to: mounted.directory.appendingPathComponent(".qualification-marker"))
            try await source.beginLock(); try await source.finishLock(); try await source.closeSealed()
            let original = storage.vaultDirectory(identity)
            let receipt = original.appendingPathComponent("resource.json")
            let originalReceipt = try Data(contentsOf: receipt)
            let copied = base.appendingPathComponent("copied-vault")
            try FileManager.default.createDirectory(
                at: copied, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            try VaultFileTransfer.copy(from: original, to: copied)
            guard let executable = Bundle.main.executableURL else { throw SpaceStorageError.unavailable }
            let helper = executable.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Helpers/CustosGuardian").resolvingSymlinksInPath()
            let wrong = MacVault(
                id: UUID(), storage: base.appendingPathComponent("wrong-kit-fixture"),
                mount: base.appendingPathComponent("unused-mount"), guardian: helper)
            var wrongKit = try await wrong.prepare(secret: "fixture-only-password", authentication: nil)
            defer { wrongKit.resetBytes(in: 0..<wrongKit.count) }
            let recovery = MacVault(
                id: protection.credentialID, storage: copied,
                mount: base.appendingPathComponent("copied-mount"), guardian: helper)
            do {
                try await recovery.recover(kit: wrongKit, replacement: password)
                throw SpaceStorageError.invalidData
            } catch let error as CustosError where error.code == 18 {}
            do {
                _ = try await recovery.unlock(secret: password, authentication: nil)
                throw SpaceStorageError.invalidData
            } catch let error as CustosError where error.code == 1 {}
            guard try Data(contentsOf: copied.appendingPathComponent("resource.json")) == originalReceipt else {
                throw SpaceStorageError.invalidData
            }
            try await recovery.recover(kit: kit, replacement: password)
            let restored = try await recovery.unlock(secret: password, authentication: nil)
            guard try Data(contentsOf: restored.directory.appendingPathComponent(".qualification-marker")) == marker,
                try Data(contentsOf: receipt) == originalReceipt
            else { throw SpaceStorageError.invalidData }
            try await recovery.beginLock(); try await recovery.finishLock(); try await recovery.closeSealed()
        }
    }
#endif
