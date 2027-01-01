import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

/// One locked profile in a temporary workspace. Keep ownership with the test
/// so it can verify the presentation expires when the workspace goes away.
func settingsProfileFixture(_ workspace: Workspace, locked: AvenProfile, file: URL) throws -> DesktopWorkspace {
    var seed = workspace
    seed.version = 2
    seed.profiles.append(locked)
    var space = AvenSpace(name: "Private", profileID: locked.id)
    space.protection = .init(method: .password)
    seed.spaces.append(space)
    // Validate the Windows sealed v2 fixture on every test host. No unlock or mount.
    var protected = seed
    XCTAssertTrue(protected.setSpaceProtection(.password, space: space.id, profile: locked.id, storageVersion: 2))
    protected.unsealedSpaces.insert(space.id)
    let sealed = try protected.sealingSpaces([space.id])
    let data = try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true)
    let snapshot = try WorkspaceSnapshot.decode(data).workspace
    XCTAssertEqual(snapshot.spaces.first { $0.id == space.id }?.protection?.storageVersion, 2)
    #if os(Windows)
        try data.write(to: file)
        let owner = try DesktopWorkspace(
            path: file.path, supportsProtection: true, encrypted: true)
    #else
        try JSONEncoder().encode(seed).write(to: file)
        let owner = try DesktopWorkspace(path: file.path, supportsProtection: true)
    #endif
    XCTAssertTrue(owner.rawSnapshot?.spaces.contains { $0.id == space.id && $0.protection != nil } == true)
    return owner
}
