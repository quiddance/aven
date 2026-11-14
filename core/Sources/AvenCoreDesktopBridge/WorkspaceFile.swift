import AvenCore
import Foundation

#if os(Windows)
    import WinSDK
#elseif os(Linux)
    import Glibc
#elseif os(macOS)
    import Darwin
#endif

enum WorkspaceStatus: Int32, Error {
    case ok, invalid, unsupported, ioError, busy

    var message: String {
        switch self {
        case .ok: ""
        case .invalid: "Invalid workspace data or action."
        case .unsupported: "This workspace action is not available for the current browser session."
        case .ioError: "Could not read or save the workspace."
        case .busy: "The workspace is open in another Aven instance."
        }
    }
}

final class WorkspaceFile {
    private let url: URL
    #if os(Windows)
        private let lock: HANDLE
    #else
        private let lock: Int32
    #endif

    init(path: String) throws {
        #if os(Windows)
            let prefix = Array(path.utf16.prefix(3))
            guard prefix.count == 3, prefix[1] == 58, prefix[2] == 47 || prefix[2] == 92 else {
                throw WorkspaceStatus.invalid
            }
        #else
            guard path.hasPrefix("/") else { throw WorkspaceStatus.invalid }
        #endif
        let supplied = URL(fileURLWithPath: path).standardizedFileURL
        let folder = supplied.deletingLastPathComponent()
        guard !supplied.lastPathComponent.isEmpty, supplied != folder else { throw WorkspaceStatus.invalid }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.resolvingSymlinksInPath().appendingPathComponent(supplied.lastPathComponent)
        let lockURL = url.appendingPathExtension("lock")
        #if os(Windows)
            let filesystemPath = lockURL.withUnsafeFileSystemRepresentation { bytes in
                bytes.flatMap { String(validatingCString: $0) }
            }
            guard let filesystemPath else { throw WorkspaceStatus.ioError }
            let name = Array(filesystemPath.utf16) + [0]
            let opened = name.withUnsafeBufferPointer {
                CreateFileW(
                    $0.baseAddress, DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE),
                    0, nil, DWORD(OPEN_ALWAYS),
                    DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT), nil)
            }
            guard let opened, opened != INVALID_HANDLE_VALUE else {
                if GetLastError() == DWORD(ERROR_SHARING_VIOLATION) { throw WorkspaceStatus.busy }
                throw WorkspaceStatus.ioError
            }
            var attributes = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(opened, &attributes),
                attributes.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY) == 0
            else {
                CloseHandle(opened)
                throw WorkspaceStatus.ioError
            }
            lock = opened
        #else
            let opened = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
            guard opened >= 0 else { throw WorkspaceStatus.ioError }
            var attributes = stat()
            guard fstat(opened, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else {
                close(opened)
                throw WorkspaceStatus.ioError
            }
            guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
                let status: WorkspaceStatus = errno == EWOULDBLOCK ? .busy : .ioError
                close(opened)
                throw status
            }
            lock = opened
        #endif
    }

    deinit {
        #if os(Windows)
            CloseHandle(lock)
        #else
            close(lock)
        #endif
    }

    func load() throws -> Workspace {
        guard try regularFileExists() else {
            let workspace = Workspace()
            try save(workspace)
            return workspace
        }
        let data = try Data(contentsOf: url)
        guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
        let snapshot: (workspace: Workspace, removedCredentials: Bool)
        do { snapshot = try WorkspaceSnapshot.decode(data) } catch { throw WorkspaceStatus.invalid }
        if snapshot.removedCredentials { try save(snapshot.workspace) }
        return snapshot.workspace
    }

    func save(_ workspace: Workspace) throws {
        _ = try regularFileExists()
        let data: Data
        do { data = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: true) } catch {
            throw WorkspaceStatus.invalid
        }
        guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
        try data.write(to: url, options: .atomic)
    }

    private func regularFileExists() throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw WorkspaceStatus.invalid }
            if let size = attributes[.size] as? UInt64, size > WorkspaceRestorePolicy.maximumBackupSize {
                throw WorkspaceStatus.invalid
            }
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }
}
