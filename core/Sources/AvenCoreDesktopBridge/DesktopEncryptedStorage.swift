import AvenCore
import Foundation

#if os(Windows)
    import WinSDK

    final class DesktopEncryptedStorage {
        private struct Mount {
            let handle: HANDLE
            let volume: String
            let information: BY_HANDLE_FILE_INFORMATION
        }

        private let root: URL
        private var mounts: [Foundation.UUID: Mount] = [:]
        var sdkStorageEnabled = false
        struct WithdrawnPayload {
            let identity: ProtectedSpaceIdentity
            let payload: ProtectedSpacePayload
        }
        private var verifiedPayloads: [Foundation.UUID: ProtectedSpacePayload] = [:]
        private var withdrawnPayloads: [Foundation.UUID: WithdrawnPayload] = [:]
        private var recoveryTargets: [Foundation.UUID: ProtectedSpacePayload] = [:]
        struct Removal {
            let request: DesktopSpaceAuthentication
            let payload: ProtectedSpacePayload
            let sealed: Workspace
            let revision: UInt64
        }
        var removal: Removal?

        init(workspace: URL) {
            root = workspace.deletingLastPathComponent().deletingLastPathComponent()
        }

        deinit {
            for mount in mounts.values { CloseHandle(mount.handle) }
        }

        func accepts(_ workspace: Workspace) -> Bool {
            workspace.spaces.allSatisfy { space in
                guard let protection = space.protection else { return true }
                return protection.storageVersion == 2
            }
        }

        func identityMarker(_ identity: ProtectedSpaceIdentity) throws -> Data {
            guard sdkStorageEnabled, identity.protection.storageVersion == 2
            else { throw WorkspaceStatus.unsupported }
            return Data(
                ("Aven Windows vault 2\n\(identity.space.uuidString)\n\(identity.profile.uuidString)\n"
                    + "\(identity.protection.credentialID.uuidString)\n").utf8)
        }

        func admit(_ supplied: UInt, identity: ProtectedSpaceIdentity) throws {
            let expected = try identityMarker(identity)
            guard mounts[identity.profile] == nil, let source = HANDLE(bitPattern: supplied),
                source != INVALID_HANDLE_VALUE
            else { throw WorkspaceStatus.invalid }
            var duplicate: HANDLE?
            guard
                DuplicateHandle(
                    GetCurrentProcess(), source, GetCurrentProcess(), &duplicate, 0, false,
                    DWORD(DUPLICATE_SAME_ACCESS)), let duplicate
            else { throw WorkspaceStatus.ioError }
            do {
                var information = BY_HANDLE_FILE_INFORMATION()
                guard GetFileInformationByHandle(duplicate, &information),
                    information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0,
                    information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0,
                    Self.privateAccess(duplicate), let volume = Self.virtualRoot(duplicate),
                    Self.sameFile(duplicate, path: profile(identity.profile)),
                    let parent = Self.open(root.path, access: DWORD(FILE_READ_ATTRIBUTES), directory: true)
                else { throw WorkspaceStatus.unsupported }
                defer { CloseHandle(parent) }
                guard let parentVolume = Self.volumeRoot(parent), volume != parentVolume else {
                    throw WorkspaceStatus.unsupported
                }
                let mount = Mount(handle: duplicate, volume: volume, information: information)
                guard try read(mount, name: "Identity", limit: 256) == expected else {
                    throw WorkspaceStatus.invalid
                }
                mounts[identity.profile] = mount
            } catch {
                CloseHandle(duplicate)
                throw error
            }
        }

        func retire(_ profile: Foundation.UUID) {
            recoveryTargets[profile] = nil
            if let mount = mounts.removeValue(forKey: profile) { CloseHandle(mount.handle) }
        }

        func rememberVerifiedPayload(_ payload: ProtectedSpacePayload) {
            verifiedPayloads[payload.profile.id] = payload
        }

        func retainWithdrawnPayload(_ payload: ProtectedSpacePayload, identity: ProtectedSpaceIdentity) throws {
            guard ProtectedSpaceIdentity(payload.space) == identity, payload.profile.id == identity.profile,
                withdrawnPayloads[identity.profile] == nil
            else { throw WorkspaceStatus.invalid }
            withdrawnPayloads[identity.profile] = WithdrawnPayload(identity: identity, payload: payload)
            retire(identity.profile)
        }

        func recoveryPending(_ profile: Foundation.UUID) -> Bool {
            guard let retained = withdrawnPayloads[profile] else { return false }
            guard let verified = verifiedPayloads[profile] else { return true }
            return retained.payload != verified
        }

        func finishRetirement(_ profile: Foundation.UUID) -> Bool {
            retire(profile)
            guard !recoveryPending(profile) else { return false }
            withdrawnPayloads.removeValue(forKey: profile)
            verifiedPayloads.removeValue(forKey: profile)
            return true
        }

        func completeRecovery(_ profile: Foundation.UUID) {
            guard recoveryTargets[profile] != nil, !recoveryPending(profile) else { return }
            recoveryTargets[profile] = nil
            withdrawnPayloads.removeValue(forKey: profile)
        }

        func retainIfWithdrawn(_ workspace: Workspace, space id: Foundation.UUID) throws -> Bool {
            guard let space = workspace.spaces.first(where: { $0.id == id }),
                let identity = ProtectedSpaceIdentity(space), let mount = mounts[identity.profile]
            else { return false }
            // The admitted virtual root itself must have disappeared. Access,
            // sharing, malformed paths and ordinary write errors are not withdrawal.
            let path = Self.wide(mount.volume)
            let probe = path.withUnsafeBufferPointer { name in
                let handle = CreateFileW(
                    name.baseAddress, DWORD(FILE_READ_ATTRIBUTES), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING),
                    DWORD(FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS), nil)
                let error = GetLastError()
                return (handle, error)
            }
            if let reopened = probe.0, reopened != INVALID_HANDLE_VALUE {
                CloseHandle(reopened)
                return false
            }
            let error = probe.1
            guard
                error == DWORD(ERROR_FILE_NOT_FOUND) || error == DWORD(ERROR_PATH_NOT_FOUND)
                    || error == DWORD(ERROR_NO_SUCH_DEVICE) || error == DWORD(ERROR_DEVICE_NOT_CONNECTED)
            else { return false }
            try retainWithdrawnPayload(ProtectedSpacePayload(workspace: workspace, space: id), identity: identity)
            return true
        }

        func contains(_ profile: Foundation.UUID) -> Bool { mounts[profile] != nil }

        func ordinaryPayload(_ supplied: UInt, identity: ProtectedSpaceIdentity) throws -> ProtectedSpacePayload {
            let expected = try identityMarker(identity)
            guard let source = HANDLE(bitPattern: supplied), source != INVALID_HANDLE_VALUE,
                Self.sameFile(source, path: profile(identity.profile)), Self.privateAccess(source),
                let parent = Self.open(root.path, access: DWORD(FILE_READ_ATTRIBUTES), directory: true)
            else { throw WorkspaceStatus.invalid }
            defer { CloseHandle(parent) }
            guard
                let ordinary = Self.open(
                    profile(identity.profile), access: DWORD(FILE_READ_ATTRIBUTES), directory: true)
            else { throw WorkspaceStatus.invalid }
            defer { CloseHandle(ordinary) }
            var information = BY_HANDLE_FILE_INFORMATION()
            var ordinaryInformation = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(source, &information),
                GetFileInformationByHandle(ordinary, &ordinaryInformation),
                Self.sameIdentity(information, ordinaryInformation),
                ordinaryInformation.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0,
                information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0,
                information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0,
                let volume = Self.volumeRoot(source), volume == Self.volumeRoot(parent),
                let nativePath = Self.finalPath(source)
            else { throw WorkspaceStatus.invalid }
            let path = "\\\\?\\GLOBALROOT" + nativePath
            let mount = Mount(handle: source, volume: volume, information: information)
            guard try read(mount, name: "Identity", limit: 256, directory: path) == expected else {
                throw WorkspaceStatus.invalid
            }
            return try JSONDecoder().decode(
                ProtectedSpacePayload.self,
                from: read(mount, name: "Space.json", limit: WorkspaceRestorePolicy.maximumBackupSize, directory: path))
        }

        func payload(_ identity: ProtectedSpaceIdentity) throws -> ProtectedSpacePayload {
            guard let mount = mounts[identity.profile] else { throw WorkspaceStatus.unsupported }
            try validate(mount, profile: identity.profile)
            let payload = try JSONDecoder().decode(
                ProtectedSpacePayload.self,
                from: read(mount, name: "Space.json", limit: WorkspaceRestorePolicy.maximumBackupSize))
            if let retained = withdrawnPayloads[identity.profile] {
                guard retained.identity == identity,
                    payload == verifiedPayloads[identity.profile] || payload == retained.payload
                else { throw WorkspaceStatus.invalid }
                // Only this newly admitted, identity-bound mount may receive RAM
                // retained after withdrawal. Unexpected disk changes are refused.
                rememberVerifiedPayload(payload)
                return retained.payload
            }
            rememberVerifiedPayload(payload)
            return payload
        }

        func restore(_ identity: ProtectedSpaceIdentity, in workspace: Workspace) throws -> Workspace {
            let saved = try payload(identity)
            let restored = try saved.restoring(in: workspace)
            if withdrawnPayloads[identity.profile] != nil {
                recoveryTargets[identity.profile] = try saved.rebasedForRecovery(in: restored)
            }
            return restored
        }

        func snapshot(_ workspace: Workspace) throws -> Workspace {
            guard accepts(workspace) else { throw WorkspaceStatus.unsupported }
            for space in workspace.unsealedSpaces {
                let payload = try ProtectedSpacePayload(workspace: workspace, space: space)
                if let retained = withdrawnPayloads[payload.profile.id] {
                    let target = recoveryTargets[payload.profile.id]
                    guard payload == (target ?? retained.payload) else { throw WorkspaceStatus.invalid }
                    if target == nil { continue }
                }
                guard let mount = mounts[payload.profile.id] else { throw WorkspaceStatus.unsupported }
                try validate(mount, profile: payload.profile.id)
                let data = try JSONEncoder().encode(payload)
                guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
                try write(data, mount: mount)
                if let retained = withdrawnPayloads[payload.profile.id] {
                    withdrawnPayloads[payload.profile.id] = WithdrawnPayload(
                        identity: retained.identity, payload: payload)
                }
                rememberVerifiedPayload(payload)
            }
            return try workspace.sealingSpaces(
                Set(workspace.spaces.filter { $0.protection?.storageVersion != nil }.map(\.id)))
        }

        private func profile(_ id: Foundation.UUID) -> String {
            root.appendingPathComponent("Profile " + id.uuidString).path
        }

        private func validate(_ mount: Mount, profile: Foundation.UUID) throws {
            var information = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(mount.handle, &information),
                Self.sameIdentity(information, mount.information),
                Self.sameFile(mount.handle, path: self.profile(profile)),
                Self.volumeRoot(mount.handle) == mount.volume, Self.privateAccess(mount.handle)
            else { throw WorkspaceStatus.unsupported }
        }

        private static func wide(_ path: String) -> [WCHAR] { Array(path.utf16) + [0] }

        private static func open(
            _ path: String, access: DWORD, directory: Bool = false,
            creation: DWORD = DWORD(OPEN_EXISTING)
        ) -> HANDLE? {
            let name = wide(path)
            let flags =
                DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
                | (directory ? DWORD(FILE_FLAG_BACKUP_SEMANTICS) : DWORD(FILE_FLAG_SEQUENTIAL_SCAN))
            let handle = name.withUnsafeBufferPointer {
                CreateFileW($0.baseAddress, access, DWORD(FILE_SHARE_READ), nil, creation, flags, nil)
            }
            return handle == INVALID_HANDLE_VALUE ? nil : handle
        }

        private static func sameIdentity(
            _ left: BY_HANDLE_FILE_INFORMATION,
            _ right: BY_HANDLE_FILE_INFORMATION
        ) -> Bool {
            left.dwVolumeSerialNumber == right.dwVolumeSerialNumber
                && left.nFileIndexHigh == right.nFileIndexHigh && left.nFileIndexLow == right.nFileIndexLow
        }

        private static func sameFile(_ expected: HANDLE, path: String) -> Bool {
            let name = wide(path)
            let opened = name.withUnsafeBufferPointer {
                CreateFileW(
                    $0.baseAddress, DWORD(FILE_READ_ATTRIBUTES),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                    DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
            }
            guard let opened, opened != INVALID_HANDLE_VALUE else { return false }
            defer { CloseHandle(opened) }
            var left = BY_HANDLE_FILE_INFORMATION(), right = BY_HANDLE_FILE_INFORMATION()
            return GetFileInformationByHandle(expected, &left) && GetFileInformationByHandle(opened, &right)
                && sameIdentity(left, right)
        }

        private static func finalPath(_ handle: HANDLE) -> String? {
            var buffer = [WCHAR](repeating: 0, count: 32768)
            let count = buffer.withUnsafeMutableBufferPointer {
                GetFinalPathNameByHandleW(handle, $0.baseAddress, DWORD($0.count), DWORD(VOLUME_NAME_NT))
            }
            guard count > 0, Int(count) < buffer.count else { return nil }
            return String(decoding: buffer.prefix(Int(count)), as: UTF16.self)
        }

        private static func virtualRoot(_ handle: HANDLE) -> String? {
            guard let path = finalPath(handle) else { return nil }
            let prefix = "\\Device\\Volume{"
            guard path.hasPrefix(prefix), let end = path.firstIndex(of: "}"),
                Foundation.UUID(uuidString: String(path[path.index(path.startIndex, offsetBy: prefix.count)..<end]))
                    != nil,
                path.index(after: end) < path.endIndex, path[path.index(after: end)] == "\\",
                path.index(end, offsetBy: 2) == path.endIndex
            else { return nil }
            return "\\\\?\\GLOBALROOT" + path.uppercased()
        }

        private static func volumeRoot(_ handle: HANDLE) -> String? {
            guard let path = finalPath(handle), path.hasPrefix("\\Device\\"),
                let end = path.dropFirst("\\Device\\".count).firstIndex(of: "\\")
            else { return nil }
            return "\\\\?\\GLOBALROOT" + String(path[...end]).uppercased()
        }

        private func directory(_ mount: Mount, root: String? = nil) throws -> (HANDLE, String) {
            let path = (root.map { $0.hasSuffix("\\") ? $0 : $0 + "\\" } ?? mount.volume) + ".aven-private"
            guard let handle = Self.open(path, access: DWORD(FILE_READ_ATTRIBUTES | READ_CONTROL), directory: true)
            else { throw WorkspaceStatus.ioError }
            var information = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(handle, &information),
                information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0,
                information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0,
                information.dwVolumeSerialNumber == mount.information.dwVolumeSerialNumber,
                Self.volumeRoot(handle) == mount.volume, Self.privateAccess(handle)
            else { CloseHandle(handle); throw WorkspaceStatus.invalid }
            return (handle, path)
        }

        private func read(_ mount: Mount, name: String, limit: Int, directory root: String? = nil) throws -> Data {
            let (directory, path) = try directory(mount, root: root)
            defer { CloseHandle(directory) }
            guard
                let handle = Self.open(
                    path + "\\" + name,
                    access: DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(READ_CONTROL))
            else {
                throw WorkspaceStatus.ioError
            }
            defer { CloseHandle(handle) }
            var information = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(handle, &information),
                information.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) == 0,
                information.nNumberOfLinks == 1, information.nFileSizeHigh == 0,
                UInt64(information.nFileSizeLow) <= UInt64(limit),
                information.dwVolumeSerialNumber == mount.information.dwVolumeSerialNumber,
                Self.volumeRoot(handle) == mount.volume, Self.privateAccess(handle)
            else { throw WorkspaceStatus.invalid }
            var data = Data(count: Int(information.nFileSizeLow))
            let complete = data.withUnsafeMutableBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    var received: DWORD = 0
                    let count = DWORD(min(buffer.count - offset, 1024 * 1024))
                    guard ReadFile(handle, buffer.baseAddress?.advanced(by: offset), count, &received, nil),
                        received > 0, received <= count
                    else { return false }
                    offset += Int(received)
                }
                return true
            }
            guard complete else { throw WorkspaceStatus.ioError }
            return data
        }

        private func write(_ data: Data, mount: Mount) throws {
            let (directory, path) = try directory(mount)
            defer { CloseHandle(directory) }
            let temporary = Self.wide(path + "\\.Space-" + Foundation.UUID().uuidString)
            let destination = Self.wide(path + "\\Space.json")
            guard
                let handle = Self.open(
                    String(decoding: temporary.dropLast(), as: UTF16.self),
                    access: DWORD(truncatingIfNeeded: GENERIC_WRITE) | DWORD(READ_CONTROL), creation: DWORD(CREATE_NEW))
            else { throw WorkspaceStatus.ioError }
            var closed = false
            defer {
                if !closed { CloseHandle(handle) }
                temporary.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            }
            guard Self.privateAccess(handle) else { throw WorkspaceStatus.invalid }
            let complete = data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    var written: DWORD = 0
                    let count = DWORD(min(buffer.count - offset, 1024 * 1024))
                    guard WriteFile(handle, buffer.baseAddress?.advanced(by: offset), count, &written, nil),
                        written > 0, written <= count
                    else { return false }
                    offset += Int(written)
                }
                return true
            }
            guard complete, FlushFileBuffers(handle) else { throw WorkspaceStatus.ioError }
            CloseHandle(handle)
            closed = true
            let replaced = temporary.withUnsafeBufferPointer { source in
                destination.withUnsafeBufferPointer {
                    MoveFileExW(
                        source.baseAddress, $0.baseAddress, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
                }
            }
            guard replaced else { throw WorkspaceStatus.ioError }
        }

        private static func privateAccess(_ handle: HANDLE) -> Bool {
            var owner: PSID?, dacl: PACL?, descriptor: PSECURITY_DESCRIPTOR?
            guard
                GetSecurityInfo(
                    handle, SE_FILE_OBJECT, DWORD(OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION),
                    &owner, nil, &dacl, nil, &descriptor) == DWORD(ERROR_SUCCESS), let descriptor, let owner, let dacl
            else { return false }
            defer { LocalFree(descriptor) }
            guard IsValidSecurityDescriptor(descriptor), IsValidAcl(dacl) else { return false }
            var token: HANDLE?
            guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return false }
            defer { CloseHandle(token) }
            var needed: DWORD = 0
            _ = GetTokenInformation(token, TokenUser, nil, 0, &needed)
            guard needed > 0, needed <= 65536 else { return false }
            let bytes = UnsafeMutableRawPointer.allocate(
                byteCount: Int(needed), alignment: MemoryLayout<TOKEN_USER>.alignment)
            defer { bytes.deallocate() }
            guard GetTokenInformation(token, TokenUser, bytes, needed, &needed) else { return false }
            let user = bytes.assumingMemoryBound(to: TOKEN_USER.self).pointee.User.Sid
            guard EqualSid(owner, user) else { return false }
            var system: PSID?, administrators: PSID?
            guard wide("S-1-5-18").withUnsafeBufferPointer({ ConvertStringSidToSidW($0.baseAddress, &system) }),
                wide("S-1-5-32-544").withUnsafeBufferPointer({ ConvertStringSidToSidW($0.baseAddress, &administrators) }
                ),
                let system, let administrators
            else { if let system { LocalFree(system) }; return false }
            defer { LocalFree(system); LocalFree(administrators) }
            for index in 0..<DWORD(dacl.pointee.AceCount) {
                var raw: UnsafeMutableRawPointer?
                guard GetAce(dacl, index, &raw), let raw else { return false }
                let header = raw.assumingMemoryBound(to: ACE_HEADER.self).pointee
                if header.AceType == BYTE(ACCESS_DENIED_ACE_TYPE) { continue }
                guard header.AceType == BYTE(ACCESS_ALLOWED_ACE_TYPE),
                    let offset = MemoryLayout<ACCESS_ALLOWED_ACE>.offset(of: \.SidStart)
                else { return false }
                guard Int(header.AceSize) >= offset + 8 else { return false }
                let sid = raw.advanced(by: offset)
                let count = Int(sid.advanced(by: 1).load(as: UInt8.self))
                guard count <= 15, 8 + count * 4 <= Int(header.AceSize) - offset, IsValidSid(sid),
                    EqualSid(sid, user) || EqualSid(sid, system) || EqualSid(sid, administrators)
                else {
                    return false
                }
            }
            return true
        }
    }
#endif

extension DesktopWorkspace {
    func encryptedStorageState(token: UInt64) throws -> Int32 {
        guard !visiting, supportsEncryptedStorage, let request = spaceAuthentication, request.token == token else {
            throw WorkspaceStatus.invalid
        }
        #if os(Windows)
            guard let storage = file.encryptedStorage else { throw WorkspaceStatus.unsupported }
            _ = try storage.identityMarker(request.identity)
            return 2
        #else
            switch request.identity.protection.storageVersion {
            case nil: return 0
            case 1: return 1
            default: throw WorkspaceStatus.unsupported
            }
        #endif
    }
}

#if os(Windows)
    extension DesktopWorkspace {
        func enableWindowsCustosStorageV2() throws {
            guard !visiting else { throw WorkspaceStatus.invalid }
            guard supportsEncryptedStorage, let storage = file.encryptedStorage else {
                throw WorkspaceStatus.unsupported
            }
            if storage.sdkStorageEnabled { return }
            guard spaceAuthentication == nil, spaceProfilePlans.isEmpty, storage.removal == nil
            else { throw WorkspaceStatus.busy }
            storage.sdkStorageEnabled = true
        }

        func admitEncryptedWindowsMount(token: UInt64, handle: UInt) throws {
            guard !visiting, supportsEncryptedStorage, let request = spaceAuthentication,
                request.token == token,
                let storage = file.encryptedStorage, let original = rawSnapshot
            else { throw WorkspaceStatus.invalid }
            try storage.admit(handle, identity: request.identity)
            do {
                if request.transaction {
                    guard let plan = spaceProfilePlans[request.window ?? primaryWindowID], plan.token == token,
                        [.createPrivateSpace, .protectSpace].contains(plan.operation),
                        plan.protection == request.identity.protection
                    else { throw WorkspaceStatus.invalid }
                    _ = try storage.snapshot(plan.updated)
                } else {
                    guard request.purpose == .unlock || request.purpose == .removeProtection else {
                        throw WorkspaceStatus.invalid
                    }
                    let restored = try storage.restore(request.identity, in: original)
                    try mutate(in: primaryWindowID, changingProtection: request.identity.space) { $0 = restored }
                }
                storage.completeRecovery(request.identity.profile)
            } catch {
                storage.retire(request.identity.profile)
                throw error
            }
        }

        func prepareWindowsStorageRemoval(token: UInt64) throws {
            guard !visiting, supportsEncryptedStorage, let request = spaceAuthentication,
                request.token == token, !request.transaction, request.purpose == .removeProtection,
                let storage = file.encryptedStorage,
                storage.removal == nil, storage.contains(request.identity.profile), let original = rawSnapshot,
                let current = original.spaces.first(where: { $0.id == request.identity.space }),
                ProtectedSpaceIdentity(current) == request.identity
            else { throw WorkspaceStatus.invalid }
            _ = try storage.identityMarker(request.identity)
            let payload: ProtectedSpacePayload
            if original.unsealedSpaces.contains(request.identity.space) {
                try file.save(original)
                payload = try ProtectedSpacePayload(workspace: original, space: request.identity.space)
            } else {
                payload = try storage.payload(request.identity)
            }
            let sealed = try original.sealingSpaces([request.identity.space])
            protectedAccess.lock(request.identity.space)
            protectedAccessChanged()
            try mutate(in: primaryWindowID, changingProtection: request.identity.space) { $0 = sealed }
            guard let saved = rawSnapshot else { throw WorkspaceStatus.invalid }
            storage.removal = DesktopEncryptedStorage.Removal(
                request: request, payload: payload,
                sealed: saved, revision: revision)
            storage.retire(request.identity.profile)
        }

        func finishWindowsStorageRemoval(token: UInt64, handle: UInt) throws {
            guard !visiting, supportsEncryptedStorage, let request = spaceAuthentication, request.token == token,
                let storage = file.encryptedStorage, let removal = storage.removal,
                removal.request.token == token, removal.request.window == request.window,
                removal.request.identity == request.identity, removal.request.purpose == .removeProtection,
                revision == removal.revision, rawSnapshot == removal.sealed
            else { throw WorkspaceStatus.invalid }
            let copied = try storage.ordinaryPayload(handle, identity: request.identity)
            let restored = try copied.restoring(in: removal.sealed)
            guard try removal.payload.restoring(in: removal.sealed) == restored else { throw WorkspaceStatus.invalid }
            var updated = restored
            guard updated.setSpaceProtection(nil, space: request.identity.space, profile: request.identity.profile)
            else {
                throw WorkspaceStatus.invalid
            }
            try mutate(in: primaryWindowID, changingProtection: request.identity.space) { $0 = updated }
            // The native adapter may retire ciphertext only after this publication is durable.
            try file.synchronizeWindowsPublication()
            storage.removal = nil
            spaceAuthentication = nil
            protectedAccess.lock(request.identity.space)
            protectedAccessChanged()
        }

        func sealEncryptedSpace(_ id: Foundation.UUID) throws {
            guard let original = rawSnapshot, original.unsealedSpaces.contains(id) else { return }
            do {
                try file.save(original)
            } catch {
                guard try file.encryptedStorage?.retainIfWithdrawn(original, space: id) == true else { throw error }
            }
            let sealed = try original.sealingSpaces([id])
            try mutate(in: primaryWindowID, changingProtection: id) { $0 = sealed }
        }
    }

    @c(aven_core_workspace_enable_windows_crypto_storage_v2)
    public func enableDesktopWindowsCustosStorageV2(_ handle: UnsafeMutableRawPointer?) -> Int32 {
        guard let handle else { return WorkspaceStatus.invalid.rawValue }
        do {
            try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
                .enableWindowsCustosStorageV2()
            return WorkspaceStatus.ok.rawValue
        } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
    }

    @c(aven_core_workspace_open_with_encrypted_storage)
    public func openDesktopEncryptedWorkspace(
        _ path: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
        _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> UnsafeMutableRawPointer? {
        guard let path, let value = String(validatingCString: path), !value.isEmpty else {
            outcome(.invalid, status: status, error: error)
            return nil
        }
        do {
            let workspace = try DesktopWorkspace(path: value, supportsProtection: true, encrypted: true)
            outcome(.ok, status: status, error: error)
            return Unmanaged.passRetained(workspace).toOpaque()
        } catch let failure {
            outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
            return nil
        }
    }

    @c(aven_core_workspace_encrypted_storage_state)
    public func desktopEncryptedStorageState(_ handle: UnsafeMutableRawPointer?, _ token: UInt64) -> Int32 {
        guard let handle else { return -1 }
        return
            (try? Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            .encryptedStorageState(token: token)) ?? -1
    }

    @c(aven_core_workspace_admit_encrypted_windows_mount)
    public func admitDesktopEncryptedWindowsMount(
        _ handle: UnsafeMutableRawPointer?, _ token: UInt64,
        _ directory: UInt
    ) -> Int32 {
        guard let handle else { return WorkspaceStatus.invalid.rawValue }
        do {
            try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
                .admitEncryptedWindowsMount(token: token, handle: directory)
            return WorkspaceStatus.ok.rawValue
        } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
    }

    @c(aven_core_workspace_prepare_windows_storage_removal)
    public func prepareDesktopWindowsStorageRemoval(_ handle: UnsafeMutableRawPointer?, _ token: UInt64) -> Int32 {
        guard let handle else { return WorkspaceStatus.invalid.rawValue }
        do {
            try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
                .prepareWindowsStorageRemoval(token: token)
            return WorkspaceStatus.ok.rawValue
        } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
    }

    @c(aven_core_workspace_finish_windows_storage_removal)
    public func finishDesktopWindowsStorageRemoval(
        _ handle: UnsafeMutableRawPointer?, _ token: UInt64,
        _ directory: UInt
    ) -> Int32 {
        guard let handle else { return WorkspaceStatus.invalid.rawValue }
        do {
            try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
                .finishWindowsStorageRemoval(token: token, handle: directory)
            return WorkspaceStatus.ok.rawValue
        } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
    }

    @c(aven_core_workspace_retire_encrypted_mount)
    public func retireDesktopEncryptedMount(_ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?)
        -> Int32
    {
        guard let handle, let profile = argumentText(profile).flatMap(Foundation.UUID.init(uuidString:)) else {
            return WorkspaceStatus.invalid.rawValue
        }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        guard !owner.visiting, let workspace = owner.rawSnapshot,
            !workspace.spaces.contains(where: { $0.profileID == profile && workspace.unsealedSpaces.contains($0.id) })
        else { return WorkspaceStatus.invalid.rawValue }
        guard owner.file.encryptedStorage?.finishRetirement(profile) != false else {
            // BUSY means only a divergent retained RAM payload, never generic IO.
            return WorkspaceStatus.busy.rawValue
        }
        return WorkspaceStatus.ok.rawValue
    }
#endif

#if os(Linux)
    import Glibc

    /// Payload IO is anchored to an admitted mounted directory, never a plaintext path fallback.
    final class DesktopEncryptedStorage {
        private let root: URL
        private var mounts: [UUID: Int32] = [:]

        init(workspace: URL) {
            root = workspace.deletingLastPathComponent().deletingLastPathComponent()
        }

        deinit {
            for fd in mounts.values { close(fd) }
        }

        func accepts(_ workspace: Workspace) -> Bool {
            workspace.spaces.allSatisfy { space in
                guard let protection = space.protection else { return true }
                guard protection.storageVersion == 2, protection.method == .password else { return false }
                let folder = root.appendingPathComponent("Aven Vaults/" + protection.credentialID.uuidString)
                var info = stat()
                return folder.resolvingSymlinksInPath() == folder
                    && lstat(folder.appendingPathComponent("journal.sqlite").path, &info) == 0
                    && info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_uid == getuid()
            }
        }

        func admit(_ descriptor: Int32, identity: ProtectedSpaceIdentity) throws {
            guard identity.protection.storageVersion == 2, identity.protection.method == .password,
                mounts[identity.profile] == nil
            else { throw WorkspaceStatus.invalid }
            var mounted = stat(), parent = stat()
            guard fstat(descriptor, &mounted) == 0, stat(root.path, &parent) == 0,
                mounted.st_mode & S_IFMT == S_IFDIR, mounted.st_dev != parent.st_dev,
                mounted.st_uid == getuid(), mounted.st_mode & 0o077 == 0
            else { throw WorkspaceStatus.unsupported }
            let fd = fcntl(descriptor, F_DUPFD_CLOEXEC, 0)
            guard fd >= 0 else { throw WorkspaceStatus.ioError }
            do {
                let expected =
                    "Aven Linux vault 2\n\(identity.space.uuidString)\n\(identity.profile.uuidString)\n"
                    + "\(identity.protection.credentialID.uuidString)\n"
                let actual = try read(fd, name: "Identity", limit: 256)
                guard actual == Data(expected.utf8) else { throw WorkspaceStatus.invalid }
                mounts[identity.profile] = fd
            } catch {
                close(fd)
                throw error
            }
        }

        func retire(_ profile: UUID) {
            if let fd = mounts.removeValue(forKey: profile) { close(fd) }
        }

        func contains(_ profile: UUID) -> Bool { mounts[profile] != nil }

        func payload(_ identity: ProtectedSpaceIdentity) throws -> ProtectedSpacePayload {
            guard let fd = mounts[identity.profile] else { throw WorkspaceStatus.unsupported }
            return try JSONDecoder().decode(
                ProtectedSpacePayload.self,
                from: read(fd, name: "Space.json", limit: WorkspaceRestorePolicy.maximumBackupSize))
        }

        func snapshot(_ workspace: Workspace) throws -> Workspace {
            for space in workspace.unsealedSpaces {
                let payload = try ProtectedSpacePayload(workspace: workspace, space: space)
                guard let fd = mounts[payload.profile.id] else { throw WorkspaceStatus.unsupported }
                let data = try JSONEncoder().encode(payload)
                guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else { throw WorkspaceStatus.invalid }
                try write(data, descriptor: fd)
            }
            return try workspace.sealingSpaces(
                Set(
                    workspace.spaces.filter {
                        $0.protection?.storageVersion != nil
                    }.map(\.id)))
        }

        private func directory(_ root: Int32) throws -> Int32 {
            let fd = openat(root, ".aven-private", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw WorkspaceStatus.ioError }
            var parent = stat(), info = stat()
            guard fstat(root, &parent) == 0, fstat(fd, &info) == 0,
                info.st_dev == parent.st_dev, info.st_uid == getuid(), info.st_mode & 0o077 == 0
            else {
                close(fd)
                throw WorkspaceStatus.invalid
            }
            return fd
        }

        private func read(_ root: Int32, name: String, limit: Int) throws -> Data {
            let directory = try directory(root)
            defer { close(directory) }
            let fd = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw WorkspaceStatus.ioError }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                info.st_uid == getuid(), info.st_size >= 0, info.st_size <= limit,
                let data = try handle.read(upToCount: limit + 1), data.count == info.st_size
            else { throw WorkspaceStatus.invalid }
            return data
        }

        private func write(_ data: Data, descriptor: Int32) throws {
            let directory = try directory(descriptor)
            defer { close(directory) }
            let temporary = ".Space-" + UUID().uuidString
            let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw WorkspaceStatus.ioError }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close(); unlinkat(directory, temporary, 0) }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            guard renameat(directory, temporary, directory, "Space.json") == 0, fsync(directory) == 0 else {
                throw WorkspaceStatus.ioError
            }
        }
    }

    extension DesktopWorkspace {
        func admitEncryptedMount(token: UInt64, descriptor: Int32) throws {
            guard !visiting, supportsEncryptedStorage, let request = spaceAuthentication,
                request.token == token, let storage = file.encryptedStorage,
                let original = rawSnapshot
            else { throw WorkspaceStatus.invalid }
            try storage.admit(descriptor, identity: request.identity)
            do {
                if request.transaction {
                    guard let plan = spaceProfilePlans[request.window ?? primaryWindowID],
                        plan.token == token, [.createPrivateSpace, .protectSpace].contains(plan.operation)
                    else { throw WorkspaceStatus.invalid }
                    _ = try storage.snapshot(plan.updated)
                } else {
                    guard request.purpose == .unlock else { throw WorkspaceStatus.invalid }
                    let restored = try storage.payload(request.identity).restoring(in: original)
                    try mutate(in: primaryWindowID, changingProtection: request.identity.space) { $0 = restored }
                }
            } catch {
                storage.retire(request.identity.profile)
                throw error
            }
        }

        func sealEncryptedSpace(_ id: UUID) throws {
            guard let original = rawSnapshot, original.unsealedSpaces.contains(id) else { return }
            try file.save(original)
            let sealed = try original.sealingSpaces([id])
            try mutate(in: primaryWindowID, changingProtection: id) { $0 = sealed }
        }
    }

    @c(aven_core_workspace_open_with_encrypted_storage)
    public func openDesktopEncryptedWorkspace(
        _ path: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
        _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> UnsafeMutableRawPointer? {
        guard let path, let value = String(validatingCString: path), !value.isEmpty else {
            outcome(.invalid, status: status, error: error)
            return nil
        }
        do {
            let workspace = try DesktopWorkspace(path: value, supportsProtection: true, encrypted: true)
            outcome(.ok, status: status, error: error)
            return Unmanaged.passRetained(workspace).toOpaque()
        } catch let failure {
            outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
            return nil
        }
    }

    @c(aven_core_workspace_admit_encrypted_mount)
    public func admitDesktopEncryptedMount(
        _ handle: UnsafeMutableRawPointer?, _ token: UInt64, _ descriptor: Int32
    ) -> Int32 {
        guard let handle else { return WorkspaceStatus.invalid.rawValue }
        do {
            try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
                .admitEncryptedMount(token: token, descriptor: descriptor)
            return WorkspaceStatus.ok.rawValue
        } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
    }

    @c(aven_core_workspace_retire_encrypted_mount)
    public func retireDesktopEncryptedMount(
        _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?
    ) -> Int32 {
        guard let handle, let profile = argumentText(profile).flatMap(UUID.init(uuidString:)) else {
            return WorkspaceStatus.invalid.rawValue
        }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        guard !owner.visiting, let workspace = owner.rawSnapshot,
            !workspace.spaces.contains(where: { $0.profileID == profile && workspace.unsealedSpaces.contains($0.id) })
        else { return WorkspaceStatus.invalid.rawValue }
        owner.file.encryptedStorage?.retire(profile)
        return WorkspaceStatus.ok.rawValue
    }
#endif
