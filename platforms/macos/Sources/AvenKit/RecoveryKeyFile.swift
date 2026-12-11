import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

enum RecoveryKeyFile {
    @MainActor
    static func choose(_ bytes: Data, vault: UUID, excluding roots: [URL]) async throws -> Data {
        let panel = NSSavePanel()
        panel.title = "Save Recovery Key"
        panel.message =
            "Keep this key somewhere safe, separate from your browser data. Anyone with it can unlock this private Space."
        panel.prompt = "Save Key"
        panel.nameFieldStringValue = "Aven Recovery Key " + vault.uuidString + ".aven-recovery"
        panel.allowedContentTypes = [UTType(filenameExtension: "aven-recovery") ?? .data]
        panel.canCreateDirectories = true
        let response = await withCheckedContinuation { continuation in
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            } else {
                panel.begin { continuation.resume(returning: $0) }
            }
        }
        guard response == .OK, let url = panel.url else { throw CancellationError() }
        return try writeAndReadBack(bytes, to: url, excluding: roots)
    }

    @MainActor
    static func select() async -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose Recovery Key"
        panel.prompt = "Choose Key"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "aven-recovery") ?? .data]
        let response = await withCheckedContinuation { continuation in
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            } else {
                panel.begin { continuation.resume(returning: $0) }
            }
        }
        return response == .OK ? panel.url : nil
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw SpaceStorageError.unsafePath }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw SpaceStorageError.unsafePath }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_size == 90, let data = try handle.read(upToCount: 91), data.count == 90
        else { throw SpaceStorageError.invalidData }
        return data
    }

    static func writeAndReadBack(_ bytes: Data, to url: URL, excluding roots: [URL]) throws -> Data {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let destination = parent.appendingPathComponent(url.lastPathComponent).standardizedFileURL
        guard bytes.count == 90, destination.isFileURL,
            !roots.contains(where: { root in
                let path = root.resolvingSymlinksInPath().standardizedFileURL.path
                return destination.path == path || destination.path.hasPrefix(path + "/")
            })
        else { throw SpaceStorageError.unsafePath }
        let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw SpaceStorageError.unsafePath }
        defer { close(directory) }
        let descriptor = openat(
            directory, destination.lastPathComponent, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw SpaceStorageError.unsafePath }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        guard fcntl(descriptor, F_FULLFSYNC) == 0, fsync(directory) == 0,
            fsync_volume_np(directory, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0,
            lseek(descriptor, 0, SEEK_SET) == 0
        else { throw SpaceStorageError.unavailable }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_size == bytes.count,
            let saved = try handle.read(upToCount: bytes.count + 1), saved == bytes
        else { throw SpaceStorageError.invalidData }
        return saved
    }
}
