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
    let url: URL
    #if AVEN_DESKTOP_FOLIO
        @MainActor private(set) lazy var folios = DesktopFolios(workspace: url)
    #endif
    var siteScripts: SiteScripts?
    var diagnostics: DesktopDiagnostics?
    var diagnosticsDirectory: URL { url.deletingLastPathComponent().appendingPathComponent("Aven Local Diagnostics") }
    var vpnURL: URL { url.deletingLastPathComponent().appendingPathComponent("space-vpn.json") }
    var recoveryDirectory: URL { WorkspaceRestorePolicy.recoveryDirectory(for: url) }
    let restore = DesktopRestoreQueue()
    private let supportsProtection: Bool
    #if os(Linux) || os(Windows)
        let encryptedStorage: DesktopEncryptedStorage?
    #endif
    private var protectionReady = false
    private var pendingProtectedMigration: Workspace?
    #if os(Windows)
        private let lock: HANDLE
    #else
        private let lock: Int32
    #endif

    init(path: String, supportsProtection: Bool = false, encrypted: Bool = false) throws {
        #if os(Linux) || os(Windows)
            encryptedStorage = encrypted ? DesktopEncryptedStorage(workspace: URL(fileURLWithPath: path)) : nil
        #else
            guard !encrypted else { throw WorkspaceStatus.unsupported }
        #endif
        self.supportsProtection = supportsProtection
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

    private(set) var created = false

    #if os(Windows)
        private static let windowsStartup = true
    #else
        private static let windowsStartup = false
    #endif

    func load(
        onboarding: Bool = WorkspaceFile.windowsStartup, applyPendingRestore: Bool = WorkspaceFile.windowsStartup
    ) throws -> Workspace {
        guard try regularFileExists() else {
            var workspace = Workspace()
            if onboarding { workspace.onboardingPending = true }
            try save(workspace)
            created = true
            return workspace
        }
        let data = try Data(contentsOf: url)
        guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
        let snapshot: (workspace: Workspace, removedCredentials: Bool)
        do { snapshot = try WorkspaceSnapshot.decode(data) } catch { throw WorkspaceStatus.invalid }
        #if os(Linux) || os(Windows)
            if let encryptedStorage {
                guard encryptedStorage.accepts(snapshot.workspace) else { throw WorkspaceStatus.unsupported }
            } else {
                guard
                    snapshot.workspace.spaces.allSatisfy({ space in
                        #if os(Windows)
                            space.protection == nil
                        #else
                            space.protection?.storageVersion == nil
                        #endif
                    })
                else {
                    throw WorkspaceStatus.unsupported
                }
            }
        #else
            guard snapshot.workspace.spaces.allSatisfy({ $0.protection?.storageVersion == nil }) else {
                throw WorkspaceStatus.unsupported
            }
        #endif
        // Clients without a protection flow must not open or rewrite protected data.
        guard supportsProtection || snapshot.workspace.spaces.allSatisfy({ $0.protection == nil }) else {
            throw WorkspaceStatus.unsupported
        }
        if applyPendingRestore, let restored = restore.consume(file: url, current: snapshot.workspace) {
            return restored
        }
        if snapshot.removedCredentials {
            if supportsProtection && snapshot.workspace.spaces.contains(where: { $0.protection != nil }) {
                pendingProtectedMigration = snapshot.workspace
            } else {
                try save(snapshot.workspace)
            }
        }
        return snapshot.workspace
    }

    func enableProtectionPersistence() throws {
        guard supportsProtection else { throw WorkspaceStatus.unsupported }
        protectionReady = true
        do {
            if let pendingProtectedMigration { try save(pendingProtectedMigration) }
            pendingProtectedMigration = nil
        } catch {
            protectionReady = false
            throw error
        }
    }

    enum ProfileRemovalError: Error { case workspaceRollbackFailed }

    // Called inside the session's persistence callback, after validation and before
    // publishing any in-memory changes. The original workspace may be encrypted.
    func save(_ workspace: Workspace, removingProfile profile: Foundation.UUID?) throws {
        guard let profile else { return try save(workspace) }
        let scripts = siteScripts ?? SiteScripts(workspace: url)
        guard let remove = try scripts.prepareProfileRemoval(profile) else { return try save(workspace) }
        guard try regularFileExists() else { throw WorkspaceStatus.invalid }
        let original = try Data(contentsOf: url)
        try save(workspace)
        do {
            try remove()
        } catch {
            do {
                try original.write(to: url, options: .atomic)
            } catch {
                throw ProfileRemovalError.workspaceRollbackFailed
            }
            throw error
        }
    }

    func save(_ workspace: Workspace) throws {
        guard (supportsProtection && protectionReady) || workspace.spaces.allSatisfy({ $0.protection == nil }) else {
            throw WorkspaceStatus.unsupported
        }
        let snapshot: Workspace
        #if os(Linux) || os(Windows)
            if let encryptedStorage {
                snapshot = try encryptedStorage.snapshot(workspace)
            } else {
                guard
                    workspace.spaces.allSatisfy({ space in
                        #if os(Windows)
                            space.protection == nil
                        #else
                            space.protection?.storageVersion == nil
                        #endif
                    })
                else {
                    throw WorkspaceStatus.unsupported
                }
                snapshot = workspace
            }
        #else
            guard workspace.spaces.allSatisfy({ $0.protection?.storageVersion == nil }) else {
                throw WorkspaceStatus.unsupported
            }
            snapshot = workspace
        #endif
        do {
            _ = try regularFileExists()
        } catch {
            diagnostics?.reporter.record(.workspaceSaveInvalid)
            throw error
        }
        let data: Data
        do { data = try WorkspaceSnapshot.encode(snapshot, includeSessionHistory: true) } catch {
            diagnostics?.reporter.record(.saveFailure(error))
            throw WorkspaceStatus.invalid
        }
        guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            diagnostics?.reporter.record(.saveFailure(error))
            throw error
        }
    }

    #if os(Windows)
        func synchronizeWindowsPublication() throws {
            let path = Array(url.path.utf16) + [WCHAR(0)]
            let opened = path.withUnsafeBufferPointer {
                CreateFileW(
                    $0.baseAddress, DWORD(truncatingIfNeeded: GENERIC_WRITE), DWORD(FILE_SHARE_READ), nil,
                    DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT), nil)
            }
            guard let opened, opened != INVALID_HANDLE_VALUE else { throw WorkspaceStatus.ioError }
            defer { CloseHandle(opened) }
            var information = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(opened, &information),
                information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) == 0,
                FlushFileBuffers(opened)
            else { throw WorkspaceStatus.ioError }
        }
    #endif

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
