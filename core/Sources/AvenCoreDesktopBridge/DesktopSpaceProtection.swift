import AvenCore
import Foundation

struct DesktopSpaceAuthentication {
    enum Purpose: Int32 { case unlock, removeProtection, enrollExisting, enrollNew }
    let token: UInt64
    let window: UUID?
    let identity: ProtectedSpaceIdentity
    let purpose: Purpose
    let transaction: Bool
}

extension DesktopWorkspace {
    func beginSpaceAuthentication(in window: UUID?, space: UUID, purpose: Int32 = 0) throws
        -> DesktopSpaceAuthentication
    {
        guard supportsProtection, protectionReady, !visiting, spaceAuthentication == nil,
            let workspace = rawCommandSnapshot(in: window),
            let current = workspace.spaces.first(where: { $0.id == space }),
            let identity = ProtectedSpaceIdentity(current), nextSpaceProfileToken < UInt64.max,
            let purpose = DesktopSpaceAuthentication.Purpose(rawValue: purpose),
            purpose == .unlock || purpose == .removeProtection,
            purpose != .unlock || workspace.selectedSpaceID == space
        else { throw WorkspaceStatus.invalid }
        #if os(Windows)
            guard let storage = file.encryptedStorage else { throw WorkspaceStatus.unsupported }
            _ = try storage.identityMarker(identity)
        #endif
        nextSpaceProfileToken += 1
        let request = DesktopSpaceAuthentication(
            token: nextSpaceProfileToken, window: window, identity: identity, purpose: purpose, transaction: false)
        spaceAuthentication = request
        #if os(Windows)
            file.encryptedStorage?.removal = nil
        #endif
        return request
    }

    func finishSpaceAuthentication(in window: UUID?, token: UInt64, authenticated: Bool) throws {
        guard supportsProtection, !visiting, let request = spaceAuthentication,
            request.token == token, request.window == window, !request.transaction
        else { throw WorkspaceStatus.invalid }
        spaceAuthentication = nil
        #if os(Windows)
            file.encryptedStorage?.removal = nil
        #endif
        guard authenticated else { return }
        #if os(Windows)
            // Removal proof authorizes only the verified storage transaction.
            if supportsEncryptedStorage, request.purpose != .unlock { throw WorkspaceStatus.invalid }
        #endif
        #if os(Linux) || os(Windows)
            if supportsEncryptedStorage {
                guard file.encryptedStorage?.contains(request.identity.profile) == true,
                    rawSnapshot?.unsealedSpaces.contains(request.identity.space) == true
                else { throw WorkspaceStatus.unsupported }
            }
        #endif
        guard let current = rawCommandSnapshot(in: window),
            request.purpose != .unlock || current.selectedSpaceID == request.identity.space,
            protectedAccess.grant(request.identity, in: current)
        else { throw WorkspaceStatus.invalid }
        protectedAccessChanged()
    }

    func lockProtectedSpace(_ space: UUID?, preserving request: UInt64 = 0) throws {
        guard supportsProtection, !visiting else { throw WorkspaceStatus.unsupported }
        if (space == nil || spaceAuthentication?.identity.space == space),
            request == 0 || spaceAuthentication?.token != request
        {
            spaceAuthentication = nil
            #if os(Windows)
                file.encryptedStorage?.removal = nil
            #endif
        }
        protectedAccess.lock(space)
        defer { protectedAccessChanged() }
        #if os(Linux) || os(Windows)
            if supportsEncryptedStorage, let workspace = rawSnapshot {
                for entry in workspace.spaces where space == nil || space == entry.id {
                    try sealEncryptedSpace(entry.id)
                }
            }
        #endif
    }
}

// Old open remains a non-capable client and refuses protected Workspace bytes.
@c(aven_core_workspace_open_with_protection)
public func openWorkspaceWithProtection(
    _ path: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutableRawPointer? {
    openDesktopWorkspace(path, supportsProtection: true, status: status, error: error)
}

@c(aven_core_workspace_profile_accessible)
public func desktopWorkspaceProfileAccessible(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let profile = argumentText(profile).flatMap(UUID.init(uuidString:)) else { return 0 }
    return Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().profileIsAccessible(profile) ? 1 : 0
}

@c(aven_core_workspace_protection_ready)
public func desktopWorkspaceProtectionReady(_ handle: UnsafeMutableRawPointer?) -> Int32 {
    guard let handle else { return WorkspaceStatus.invalid.rawValue }
    do {
        try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().enableProtection()
        return WorkspaceStatus.ok.rawValue
    } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
}

@c(aven_core_workspace_space_accessible)
public func desktopWorkspaceSpaceAccessible(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let space = argumentText(space).flatMap(UUID.init(uuidString:)) else { return 0 }
    return Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().spaceIsAccessible(space) ? 1 : 0
}

public typealias SpaceAuthenticationVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void

@c(aven_core_workspace_inspect_space_protection)
public func inspectDesktopSpaceProtection(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: SpaceAuthenticationVisitor?
) -> Int32 {
    guard let handle, let visitor, let space = argumentText(space).flatMap(UUID.init(uuidString:)) else {
        return WorkspaceStatus.invalid.rawValue
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let child = source.flatMap { owner.regularWindow(for: $0) }
    guard source == nil || child != nil, owner.supportsProtection, owner.protectionReady, !owner.visiting,
        let current = owner.rawCommandSnapshot(in: child?.id)?.spaces.first(where: { $0.id == space }),
        let identity = ProtectedSpaceIdentity(current)
    else { return WorkspaceStatus.invalid.rawValue }
    owner.visiting = true
    defer { owner.visiting = false }
    identity.space.uuidString.withCString { space in
        identity.profile.uuidString.withCString { profile in
            identity.protection.credentialID.uuidString.withCString { credential in
                visitor(context, 0, space, profile, credential, identity.protection.method == .deviceOwner ? 1 : 2)
            }
        }
    }
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_workspace_begin_space_authentication)
public func beginDesktopSpaceAuthentication(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ purpose: Int32,
    _ context: UnsafeMutableRawPointer?, _ visitor: SpaceAuthenticationVisitor?
) -> Int32 {
    guard let handle, let visitor, let space = argumentText(space).flatMap(UUID.init(uuidString:)) else {
        return WorkspaceStatus.invalid.rawValue
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let child = source.flatMap { owner.regularWindow(for: $0) }
    guard source == nil || child != nil else { return WorkspaceStatus.invalid.rawValue }
    do {
        let request = try owner.beginSpaceAuthentication(in: child?.id, space: space, purpose: purpose)
        owner.visiting = true
        defer { owner.visiting = false }
        request.identity.space.uuidString.withCString { space in
            request.identity.profile.uuidString.withCString { profile in
                request.identity.protection.credentialID.uuidString.withCString { credential in
                    visitor(
                        context, request.token, space, profile, credential,
                        request.identity.protection.method == .deviceOwner ? 1 : 2)
                }
            }
        }
        return WorkspaceStatus.ok.rawValue
    } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
}

@c(aven_core_workspace_finish_space_authentication)
public func finishDesktopSpaceAuthentication(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ token: UInt64, _ authenticated: Int32
) -> Int32 {
    guard let handle, authenticated == 0 || authenticated == 1 else { return WorkspaceStatus.invalid.rawValue }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let child = source.flatMap { owner.regularWindow(for: $0) }
    guard source == nil || child != nil else { return WorkspaceStatus.invalid.rawValue }
    do {
        try owner.finishSpaceAuthentication(in: child?.id, token: token, authenticated: authenticated == 1)
        return WorkspaceStatus.ok.rawValue
    } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
}

@c(aven_core_workspace_lock_spaces)
public func lockDesktopProtectedSpaces(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ preservingRequest: UInt64
) -> Int32 {
    guard let handle else { return WorkspaceStatus.invalid.rawValue }
    let raw = argumentText(space)
    let id = raw.flatMap(UUID.init(uuidString:))
    guard raw != nil, raw?.isEmpty == true || id != nil else { return WorkspaceStatus.invalid.rawValue }
    do {
        try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().lockProtectedSpace(
            id, preserving: preservingRequest)
        return WorkspaceStatus.ok.rawValue
    } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
}
