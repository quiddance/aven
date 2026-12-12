import AvenCore
import Darwin
import Foundation
import os

enum SpaceStorageFiles {
    enum LiveCredentialOperation {
        case read, write(Data), remove
    }
    private static let mounts = OSAllocatedUnfairLock(initialState: [URL: [UUID: SpaceStorageMount]]())

    static func liveCredential(profile: UUID, workspace: URL, connection: UUID, operation: LiveCredentialOperation)
        throws -> Data?
    {
        try mounts.withLock { state in
            guard let mount = state[workspace.standardizedFileURL]?[profile] else {
                throw SpaceStorageError.unavailable
            }
            try validate(mount)
            let root = open(mount.directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard root >= 0 else { throw SpaceStorageError.unsafePath }
            defer { close(root) }
            var info = stat()
            guard fstat(root, &info) == 0, UInt64(bitPattern: Int64(info.st_dev)) == mount.filesystem else {
                throw SpaceStorageError.unsafePath
            }
            // All operations stay anchored to the validated volume, even if its mount path disappears.
            if mkdirat(root, ".aven-private", 0o700) != 0, errno != EEXIST { throw SpaceStorageError.unavailable }
            let directory = openat(root, ".aven-private", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directory >= 0 else { throw SpaceStorageError.unsafePath }
            defer { close(directory) }
            guard fstat(directory, &info) == 0, UInt64(bitPattern: Int64(info.st_dev)) == mount.filesystem else {
                throw SpaceStorageError.unsafePath
            }
            let name = "LiveFolder-" + connection.uuidString + ".json"
            switch operation {
            case .read:
                let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else { throw SpaceStorageError.unavailable }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? handle.close() }
                guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
                    info.st_size <= 32 * 1024
                else { throw SpaceStorageError.unsafePath }
                guard let data = try handle.read(upToCount: 32 * 1024 + 1), data.count <= 32 * 1024 else {
                    throw SpaceStorageError.unavailable
                }
                return data
            case .write(let data):
                guard data.count <= 32 * 1024 else { throw SpaceStorageError.unsafePath }
                let temporary = ".live-folder-" + UUID().uuidString
                let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard fd >= 0 else { throw SpaceStorageError.unavailable }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? handle.close(); unlinkat(directory, temporary, 0) }
                try handle.write(contentsOf: data)
                try handle.synchronize()
                guard renameat(directory, temporary, directory, name) == 0 else { throw SpaceStorageError.unavailable }
                return nil
            case .remove:
                guard unlinkat(directory, name, 0) == 0 || errno == ENOENT else { throw SpaceStorageError.unavailable }
                return nil
            }
        }
    }

    static func register(_ mount: SpaceStorageMount, profile: UUID, workspace: URL) {
        mounts.withLock { $0[workspace.standardizedFileURL, default: [:]][profile] = mount }
    }

    static func unregister(_ profile: UUID, workspace: URL, ticket: UUID) {
        mounts.withLock { state in
            let url = workspace.standardizedFileURL
            if state[url]?[profile]?.ticket == ticket { state[url]?[profile] = nil }
        }
    }

    static func snapshot(_ workspace: Workspace, at url: URL) throws -> Workspace {
        let encrypted = Set(workspace.spaces.filter { $0.protection?.storageVersion != nil }.map(\.id))
        if encrypted.isEmpty { return workspace }
        return try mounts.withLock { state in
            for id in workspace.unsealedSpaces {
                let payload = try ProtectedSpacePayload(workspace: workspace, space: id)
                guard let mount = state[url.standardizedFileURL]?[payload.profile.id] else {
                    throw SpaceStorageError.unavailable
                }
                try validate(mount)
                let folder = mount.directory.appendingPathComponent(".aven-private", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                guard folder.resolvingSymlinksInPath().path == folder.standardizedFileURL.path else {
                    throw SpaceStorageError.unsafePath
                }
                let data = try JSONEncoder().encode(payload)
                guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else {
                    throw WorkspaceMigrationError.oversizedFile
                }
                let file = folder.appendingPathComponent("Space.json")
                guard file.resolvingSymlinksInPath().path == file.standardizedFileURL.path else {
                    throw SpaceStorageError.unsafePath
                }
                if FileManager.default.fileExists(atPath: file.path) {
                    var info = stat()
                    guard lstat(file.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else {
                        throw SpaceStorageError.unsafePath
                    }
                }
                try data.write(to: file, options: .atomic)
            }
            return try workspace.sealingSpaces(encrypted)
        }
    }

    static func payload(_ mount: SpaceStorageMount) throws -> ProtectedSpacePayload {
        try validate(mount)
        let file = mount.directory.appendingPathComponent(".aven-private/Space.json")
        let data = try LocalBrowserImport.read(file, limit: WorkspaceRestorePolicy.maximumBackupSize)
        return try JSONDecoder().decode(ProtectedSpacePayload.self, from: data)
    }

    static func validate(_ mount: SpaceStorageMount) throws {
        var info = stat()
        guard kill(mount.guardian, 0) == 0,
            mount.directory.resolvingSymlinksInPath().path == mount.directory.standardizedFileURL.path,
            lstat(mount.directory.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
            UInt64(bitPattern: Int64(info.st_dev)) == mount.filesystem
        else { throw SpaceStorageError.unsafePath }
    }
}
