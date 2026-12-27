import AvenCore
import Foundation
#if os(Windows)
    import WinSDK
#elseif os(macOS)
    import Darwin
#elseif os(Linux)
    import Glibc
#endif

// The workspace file lock excludes other processes. Serialize Settings
// workers from different windows without accessing their live sessions.
final class DesktopRestoreQueue {
    enum Status: Int32 {
        case unavailable, idle, scheduled, failed, protected, stale
    }

    private let lock = NSLock()
    private var failed = false
    // All windows share this queue under the workspace file lock. A stale
    // Cancel must never remove a different window's replacement plan.
    private var generation: UInt64 = 1

    private func pending(_ file: URL) -> URL { file.appendingPathExtension("pending-restore") }

    // Recovery must stay inside the workspace folder. A junction, symbolic
    // link, directory in place of a file or inaccessible entry fails closed.
    private func exists(_ path: URL, directory: Bool = false) throws -> Bool {
        #if os(Windows)
            let flags = (Array(path.path.utf16) + [0]).withUnsafeBufferPointer { GetFileAttributesW($0.baseAddress) }
            if flags == INVALID_FILE_ATTRIBUTES {
                guard GetLastError() == DWORD(ERROR_FILE_NOT_FOUND) else { throw WorkspaceStatus.ioError }
                return false
            }
            guard flags & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE) == 0,
                (flags & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0) == directory
            else { throw WorkspaceStatus.invalid }
            return true
        #else
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
                guard attributes[.type] as? FileAttributeType == (directory ? .typeDirectory : .typeRegular) else {
                    throw WorkspaceStatus.invalid
                }
                return true
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return false
            }
        #endif
    }

    // Never recurse into a directory if a file changed after the check.
    private func removeFile(_ file: URL) throws {
        #if os(Windows)
            let removed = (Array(file.path.utf16) + [0]).withUnsafeBufferPointer { DeleteFileW($0.baseAddress) }
            guard removed else { throw WorkspaceStatus.ioError }
        #else
            guard unlink(file.path) == 0 else { throw WorkspaceStatus.ioError }
        #endif
    }

    func perform(
        _ action: Int32, file: URL, current: Workspace, plan: DesktopRestorePlan?, observed: inout UInt64
    ) throws -> Status {
        lock.lock()
        defer { lock.unlock() }
        let target = pending(file)
        let staged = try exists(target)
        switch action {
        case 0:
            observed = generation
            return staged ? (failed ? .failed : .scheduled) : .idle
        case 1:
            guard observed == generation, !staged, let plan, plan.destination == file,
                plan.profiles == Set(current.profiles.map(\.id))
            else { return .stale }
            guard !current.spaces.contains(where: { $0.protection != nil }) else { return .protected }
            let temporary = file.deletingLastPathComponent().appendingPathComponent(
                Foundation.UUID().uuidString + ".tmp")
            try plan.data.write(to: temporary, options: .withoutOverwriting)
            defer { try? removeFile(temporary) }
            try FileManager.default.moveItem(at: temporary, to: target)
            generation += 1
            observed = generation
            failed = false
            return .scheduled
        case 2:
            guard staged, observed == generation else { return .stale }
            try removeFile(target)
            generation += 1
            observed = generation
            failed = false
            return .idle
        default: return .unavailable
        }
    }

    // Only called during cold startup, after the current file has been
    // validated and before constructing any browser session.
    func consume(file: URL, current: Workspace) -> Workspace? {
        lock.lock()
        defer { lock.unlock() }
        let staged = pending(file)
        do {
            guard try exists(staged) else { return nil }
            guard try exists(file), !current.spaces.contains(where: { $0.protection != nil }) else {
                throw WorkspaceStatus.unsupported
            }
            _ = try exists(WorkspaceRestorePolicy.recoveryDirectory(for: file), directory: true)
            let reader = try FileHandle(forReadingFrom: staged)
            let bytes: Data
            do {
                defer { try? reader.close() }
                bytes = try reader.read(upToCount: WorkspaceRestorePolicy.maximumBackupSize + 1) ?? Data()
            }
            let backup = try DesktopRestorePlan.decode(bytes)
            let result = try WorkspaceFileMigration.apply(
                .restore(backup), current: current, file: file, canSave: true,
                publishRestore: { data in
                    guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
                    try data.write(to: staged, options: .atomic)
                    #if os(Windows)
                        let replaced = (Array(staged.path.utf16) + [0]).withUnsafeBufferPointer { source in
                            (Array(file.path.utf16) + [0]).withUnsafeBufferPointer {
                                MoveFileExW(
                                    source.baseAddress, $0.baseAddress,
                                    DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
                            }
                        }
                        guard replaced else { throw WorkspaceStatus.ioError }
                    #else
                        guard rename(staged.path, file.path) == 0 else { throw WorkspaceStatus.ioError }
                    #endif
                })
            failed = false
            return result.workspace
        } catch {
            failed = true
            return nil
        }
    }
}

final class DesktopRestorePlan {
    let destination: URL
    let profiles: Set<Foundation.UUID>
    let data: Data
    let preview: RestorePreview

    static func decode(_ bytes: Data) throws -> Workspace {
        let backup = try WorkspaceRestorePolicy.decodeBackup(bytes)
        guard backup.spaces.allSatisfy({ $0.protection == nil }) else { throw WorkspaceStatus.unsupported }
        return backup
    }

    init(bytes: Data, current: Workspace, file: URL) throws {
        let backup = try Self.decode(bytes)
        destination = file
        profiles = Set(current.profiles.map(\.id))
        preview = RestorePreview(backup: backup, existing: current)
        data = try WorkspaceSnapshot.encode(WorkspaceRestorePolicy.prepare(backup), includeSessionHistory: false)
        guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
    }
}

public typealias DesktopRestoreVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, Int32, Int32, Int32, Int32, UnsafePointer<CChar>
    ) -> Void

@c(aven_core_workspace_restore_preview)
public func desktopRestorePreview(
    _ snapshot: UnsafeMutableRawPointer?, _ bytes: UnsafePointer<UInt8>?, _ count: Int32,
    _ context: UnsafeMutableRawPointer?, _ visit: DesktopRestoreVisitor?
) -> UnsafeMutableRawPointer? {
    guard let snapshot, let bytes, count > 0, count <= WorkspaceRestorePolicy.maximumBackupSize, let visit else {
        return nil
    }
    let capture = Unmanaged<DesktopWorkspaceExport>.fromOpaque(snapshot).takeUnretainedValue()
    guard let file = capture.file,
        let plan = try? DesktopRestorePlan(
            bytes: Data(bytes: bytes, count: Int(count)), current: capture.snapshot, file: file.url)
    else { return nil }
    let preview = plan.preview
    let names = preview.sampleSpaces.map {
        String($0.prefix(80)).components(separatedBy: .controlCharacters).joined(separator: " ")
    }
    names.joined(separator: ", ").withCString {
        visit(
            context, Int32(preview.spaces), Int32(preview.profiles), Int32(preview.tabs), Int32(preview.archived),
            Int32(preview.matching), $0)
    }
    return Unmanaged.passRetained(plan).toOpaque()
}

@c(aven_core_workspace_restore)
public func desktopRestore(
    _ snapshot: UnsafeMutableRawPointer?, _ action: Int32, _ handle: UnsafeMutableRawPointer?,
    _ observed: UnsafeMutablePointer<UInt64>?
) -> Int32 {
    guard let snapshot, let observed else { return 0 }
    let capture = Unmanaged<DesktopWorkspaceExport>.fromOpaque(snapshot).takeUnretainedValue()
    guard let file = capture.file else { return 0 }
    let plan = handle.map { Unmanaged<DesktopRestorePlan>.fromOpaque($0).takeUnretainedValue() }
    return
        (try? file.restore.perform(
            action, file: file.url, current: capture.snapshot, plan: plan, observed: &observed.pointee
        ).rawValue) ?? 0
}

@c(aven_core_workspace_restore_close)
public func desktopRestoreClose(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopRestorePlan>.fromOpaque(handle).release() }
}
