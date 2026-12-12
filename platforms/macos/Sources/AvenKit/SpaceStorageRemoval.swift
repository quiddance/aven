import AvenCore
import CustosMac
import Darwin
import Foundation

struct SpaceStorageRemoval: Codable, Sendable {
    let identity: SpaceStorageIdentity
    let copyDevice: UInt64
    let copyInode: UInt64
    let retirement: VaultRetirement?

    static func make(_ identity: SpaceStorageIdentity, copy: URL, retirement: VaultRetirement? = nil) throws -> Self {
        let value = try attributes(copy)
        return Self(identity: identity, copyDevice: value.0, copyInode: value.1, retirement: retirement)
    }
    func owns(_ url: URL) throws -> Bool {
        let value = try Self.attributes(url)
        return value.0 == copyDevice && value.1 == copyInode
    }
    private static func attributes(_ url: URL) throws -> (UInt64, UInt64) {
        var info = stat()
        guard url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
            lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid()
        else { throw SpaceStorageError.unsafePath }
        return (UInt64(bitPattern: Int64(info.st_dev)), info.st_ino)
    }
}

extension SpaceStorage {
    func removalJournal(_ identity: SpaceStorageIdentity) -> URL {
        directory.appendingPathComponent(identity.enrollment.uuidString + ".crypto-removal.json")
    }
    func removalCopy(_ identity: SpaceStorageIdentity) -> URL {
        profileDirectory(identity.profile).deletingLastPathComponent()
            .appendingPathComponent(".aven-crypto-export/" + identity.enrollment.uuidString + "/Profile")
    }
    func prepareRemoval(_ profile: UUID) async throws -> SpaceStorageRemoval {
        guard let session = sessions[profile] else { throw SpaceStorageError.unavailable }
        let identity = session.identity, copy = removalCopy(session.identity)
        guard !FileManager.default.fileExists(atPath: copy.path),
            !FileManager.default.fileExists(atPath: removalJournal(identity).path)
        else { throw SpaceStorageError.busy }
        try FileManager.default.createDirectory(
            at: copy, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let pending = try SpaceStorageRemoval.make(identity, copy: copy)
        try saveRemoval(pending)
        try await session.vault.copyContents(to: copy)
        try syncRemovalParents(
            copy.deletingLastPathComponent(), through: profileDirectory(profile).deletingLastPathComponent())
        try await session.vault.beginLock()
        try await session.vault.finishLock()
        let proof = try await session.vault.prepareRetirement()
        let complete = SpaceStorageRemoval(
            identity: identity, copyDevice: pending.copyDevice,
            copyInode: pending.copyInode, retirement: proof)
        try saveRemoval(complete)
        try await close(profile)
        try removeEmptyMountpoint(profile)
        try FileManager.default.moveItem(at: copy, to: profileDirectory(profile))
        try Self.syncDirectory(copy.deletingLastPathComponent())
        try Self.syncDirectory(profileDirectory(profile).deletingLastPathComponent())
        return complete
    }
    func rollbackRemoval(_ record: SpaceStorageRemoval) throws {
        let copy = removalCopy(record.identity), profile = profileDirectory(record.identity.profile)
        if FileManager.default.fileExists(atPath: copy.path) {
            guard try record.owns(copy) else { throw SpaceStorageError.unsafePath }
            try FileManager.default.removeItem(at: copy)
        } else if FileManager.default.fileExists(atPath: profile.path), try record.owns(profile) {
            try FileManager.default.removeItem(at: profile)
            try FileManager.default.createDirectory(
                at: profile, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o000])
        }
        try FileManager.default.removeItem(at: removalJournal(record.identity))
        // A fresh authenticated SDK open cancels the uncommitted retirement intent.
    }
    func removeEmptyMountpoint(_ profile: UUID) throws {
        let url = profileDirectory(profile)
        var info = stat(), parent = stat()
        guard lstat(url.path, &info) == 0, stat(url.deletingLastPathComponent().path, &parent) == 0,
            info.st_dev == parent.st_dev, info.st_mode & S_IFMT == S_IFDIR, chmod(url.path, 0o700) == 0
        else { throw SpaceStorageError.unsafePath }
        do {
            guard try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty else {
                throw SpaceStorageError.unsafePath
            }
            try FileManager.default.removeItem(at: url)
        } catch {
            guard chmod(url.path, 0o000) == 0 else { throw SpaceStorageError.unsafePath }
            throw error
        }
    }
    func finishRemoval(_ record: SpaceStorageRemoval) async throws {
        guard try record.owns(profileDirectory(record.identity.profile)), engineForget(record.identity.profile),
            let proof = record.retirement, proof.vault == record.identity.enrollment,
            proof.storage == vaultDirectory(record.identity)
        else { throw SpaceStorageError.unsafePath }
        let saved = try Workspace.load(from: workspace)
        guard let ordinary = saved.spaces.first(where: { $0.id == record.identity.space }),
            ordinary.profileID == record.identity.profile, ordinary.protection == nil
        else { throw SpaceStorageError.unsafePath }
        try Self.syncFile(workspace)
        try Self.syncDirectory(workspace.deletingLastPathComponent())
        try await MacVault.retire(proof)
        try FileManager.default.removeItem(at: removalJournal(record.identity))
        try Self.syncDirectory(directory)
    }
    func pendingRemovals() throws -> [SpaceStorageRemoval] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".crypto-removal.json") }
            .map { url in
                let record = try JSONDecoder().decode(
                    SpaceStorageRemoval.self, from: LocalBrowserImport.read(url, limit: 8192))
                guard url.lastPathComponent == removalJournal(record.identity).lastPathComponent,
                    record.retirement.map({
                        $0.vault == record.identity.enrollment && $0.storage == vaultDirectory(record.identity)
                    }) ?? true
                else { throw SpaceStorageError.unsafePath }
                return record
            }
    }
    private func saveRemoval(_ record: SpaceStorageRemoval) throws {
        let url = removalJournal(record.identity)
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.synchronize()
        guard fcntl(handle.fileDescriptor, F_FULLFSYNC) == 0 else { throw SpaceStorageError.unavailable }
        let parent = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw SpaceStorageError.unsafePath }
        defer { Darwin.close(parent) }
        guard fsync(parent) == 0, fsync_volume_np(parent, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0 else {
            throw SpaceStorageError.unavailable
        }
    }
    private func syncRemovalParents(_ start: URL, through end: URL) throws {
        var current = start
        while true {
            guard current.path == end.path || current.path.hasPrefix(end.path + "/") else {
                throw SpaceStorageError.unsafePath
            }
            try Self.syncDirectory(current)
            if current == end { return }
            current.deleteLastPathComponent()
        }
    }
    static func syncFile(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw SpaceStorageError.unsafePath }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
            fsync(fd) == 0, fcntl(fd, F_FULLFSYNC) == 0
        else { throw SpaceStorageError.unavailable }
    }
    static func syncDirectory(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SpaceStorageError.unsafePath }
        defer { Darwin.close(fd) }
        guard fsync(fd) == 0, fsync_volume_np(fd, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0 else {
            throw SpaceStorageError.unavailable
        }
    }
}
