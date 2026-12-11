import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

#if os(Windows)
    import WinSDK

    final class WindowsEncryptedStorageTests: XCTestCase {
        func testWorkspacePublicationFlushRequiresItsExistingRegularFile() throws {
            try withWorkspace { owner, _, url in
                let before = try Data(contentsOf: url)
                try owner.file.synchronizeWindowsPublication()
                XCTAssertEqual(try Data(contentsOf: url), before)
                try FileManager.default.removeItem(at: url)
                XCTAssertThrowsError(try owner.file.synchronizeWindowsPublication())
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                XCTAssertThrowsError(try owner.file.synchronizeWindowsPublication())
            }
        }

        func testSdkEnrollmentRequiresBundledCapabilityAndVerifiedProfileAdmission() throws {
            for operation in [DesktopSpaceChangeOperation.createPrivateSpace, .protectSpace] {
                for method in [SpaceProtection.password, .deviceOwner] {
                    try withWorkspace(enableSDK: false) { owner, _, url in
                        let before = try Data(contentsOf: url)
                        let storage = try XCTUnwrap(owner.file.encryptedStorage)
                        XCTAssertFalse(storage.sdkStorageEnabled)
                        XCTAssertTrue(owner.profileIsAccessible(try XCTUnwrap(owner.rawSnapshot?.spaces[0].profileID)))
                        XCTAssertThrowsError(
                            try owner.prepareSpaceChange(
                                in: nil, operation: operation,
                                space: operation == .protectSpace ? owner.rawSnapshot?.spaces[0].id : nil,
                                name: "Synthetic SDK enrollment", method: method))
                        XCTAssertNil(owner.spaceAuthentication)
                        XCTAssertEqual(try Data(contentsOf: url), before)
                        let handle = Unmanaged.passUnretained(owner).toOpaque()
                        XCTAssertEqual(enableDesktopWindowsCustosStorageV2(handle), WorkspaceStatus.ok.rawValue)
                        XCTAssertEqual(enableDesktopWindowsCustosStorageV2(handle), WorkspaceStatus.ok.rawValue)
                        let plan = try owner.prepareSpaceChange(
                            in: nil, operation: operation,
                            space: operation == .protectSpace ? owner.rawSnapshot?.spaces[0].id : nil,
                            name: "Synthetic SDK enrollment", method: method)
                        XCTAssertEqual(plan.protection?.method, method)
                        XCTAssertEqual(plan.protection?.storageVersion, 2)
                        XCTAssertEqual(try owner.encryptedStorageState(token: plan.token), 2)
                        XCTAssertThrowsError(try owner.admitEncryptedWindowsMount(token: plan.token, handle: 0))
                        XCTAssertThrowsError(
                            try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true))
                        XCTAssertFalse(owner.profileIsAccessible(plan.profile))
                        XCTAssertEqual(try Data(contentsOf: url), before)
                    }
                }
            }
        }

        func testSdkMetadataStaysLockedUntilCapabilityAndUsesExactV2Identity() throws {
            for method in [SpaceProtection.password, .deviceOwner] {
                var workspace = Workspace()
                let space = workspace.spaces[0]
                XCTAssertTrue(
                    workspace.setSpaceProtection(
                        method, space: space.id, profile: space.profileID, storageVersion: 2))
                workspace.unsealedSpaces.insert(space.id)
                try withWorkspace(try workspace.sealingSpaces([space.id]), enableSDK: false) { owner, _, url in
                    let before = try Data(contentsOf: url)
                    XCTAssertThrowsError(try owner.beginSpaceAuthentication(in: nil, space: space.id))
                    XCTAssertNil(owner.spaceAuthentication)
                    XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                    let storage = try XCTUnwrap(owner.file.encryptedStorage)
                    let identity = try XCTUnwrap(ProtectedSpaceIdentity(try XCTUnwrap(owner.rawSnapshot?.spaces[0])))
                    XCTAssertThrowsError(try storage.identityMarker(identity))
                    try owner.enableWindowsCustosStorageV2()
                    let request = try owner.beginSpaceAuthentication(in: nil, space: space.id)
                    XCTAssertEqual(try owner.encryptedStorageState(token: request.token), 2)
                    let binding =
                        "\(space.id.uuidString)\n\(space.profileID.uuidString)\n"
                        + "\(identity.protection.credentialID.uuidString)\n"
                    XCTAssertEqual(
                        try storage.identityMarker(identity), Data(("Aven Windows vault 2\n" + binding).utf8))
                    XCTAssertNotEqual(
                        try storage.identityMarker(identity), Data(("Aven Windows vault 1\n" + binding).utf8))
                    XCTAssertThrowsError(try storage.admit(0, identity: identity))
                    XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                    XCTAssertEqual(try Data(contentsOf: url), before)
                    var flags: UInt32 = 0
                    var revision: UInt64 = 0
                    var rows: UInt64 = 0
                    let status = withUnsafeMutablePointer(to: &flags) { output in
                        visitDesktopSpacesManager(
                            Unmanaged.passUnretained(owner).toOpaque(), nil, output,
                            { context, _, _, _, _, _, _, flags, _ in
                                context?.assumingMemoryBound(to: UInt32.self).pointee = flags
                            }, { _, _, _, _, _, _, _, _, _, _, _, _, _, _ in },
                            { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &rows)
                    }
                    XCTAssertEqual(status, WorkspaceStatus.ok.rawValue)
                    XCTAssertEqual(flags & (128 | 256 | 512), 128)
                    try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: false)
                }
            }
        }

        func testProtectionInspectionHasNoProofGrantOrMutationAndRejectsInvalidOwner() throws {
            for method in [SpaceProtection.password, .deviceOwner] {
                var workspace = Workspace()
                let space = workspace.spaces[0]
                XCTAssertTrue(
                    workspace.setSpaceProtection(
                        method, space: space.id, profile: space.profileID,
                        storageVersion: 2))
                try withWorkspace(try workspace.sealingSpaces([space.id])) { owner, _, url in
                    final class Capture {
                        var calls = 0
                        var token = UInt64.max
                        var method: Int32 = 0
                        var space = "", profile = "", credential = ""
                    }
                    let captured = Capture()
                    let context = Unmanaged.passUnretained(captured).toOpaque()
                    let visitor: SpaceAuthenticationVisitor = { context, token, space, profile, credential, method in
                        let result = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                        result.calls += 1; result.token = token; result.method = method
                        result.space = String(cString: space); result.profile = String(cString: profile)
                        result.credential = String(cString: credential)
                    }
                    let handle = Unmanaged.passUnretained(owner).toOpaque()
                    let before = try Data(contentsOf: url)
                    let revision = owner.revision
                    space.id.uuidString.withCString { id in
                        XCTAssertEqual(
                            inspectDesktopSpaceProtection(handle, nil, id, context, visitor),
                            WorkspaceStatus.ok.rawValue)
                        XCTAssertEqual(
                            inspectDesktopSpaceProtection(
                                handle, OpaquePointer(bitPattern: 1), id,
                                context, visitor),
                            WorkspaceStatus.invalid.rawValue)
                    }
                    XCTAssertEqual(captured.calls, 1)
                    XCTAssertEqual(captured.token, 0)
                    XCTAssertEqual(captured.method, method == .deviceOwner ? 1 : 2)
                    XCTAssertEqual(captured.space, space.id.uuidString)
                    XCTAssertEqual(captured.profile, space.profileID.uuidString)
                    XCTAssertEqual(captured.credential, workspace.spaces[0].protection?.credentialID.uuidString)
                    XCTAssertNil(owner.spaceAuthentication)
                    XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                    XCTAssertEqual(owner.revision, revision)
                    XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, workspace.selectedSpaceID)
                    XCTAssertEqual(try Data(contentsOf: url), before)
                }
            }
        }

        func testUnsupportedPrivateFormatsRefuseEveryWindowsOpenWithoutRewriting() throws {
            let versions: [Int?] = [nil, 0, 1, 3, 9]
            for method in [SpaceProtection.password, .deviceOwner] {
                for version in versions {
                    var workspace = Workspace()
                    workspace.spaces[0].protection = SpaceProtectionSettings(method: method, storageVersion: version)
                    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                        Foundation.UUID().uuidString)
                    let url = root.appendingPathComponent("Default/Workspace.json")
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: root) }
                    // Deliberately unsupported input must reach the reader, not the validated writer.
                    let before = try JSONEncoder().encode(workspace)
                    try before.write(to: url)
                    for encrypted in [false, true] {
                        XCTAssertThrowsError(
                            try DesktopWorkspace(path: url.path, supportsProtection: true, encrypted: encrypted))
                        XCTAssertEqual(try Data(contentsOf: url), before)
                    }
                    let storage = DesktopEncryptedStorage(workspace: url)
                    storage.sdkStorageEnabled = true
                    let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[0]))
                    XCTAssertFalse(storage.accepts(workspace))
                    XCTAssertThrowsError(try storage.identityMarker(identity))
                    XCTAssertThrowsError(try storage.admit(0, identity: identity))
                    XCTAssertThrowsError(try storage.ordinaryPayload(0, identity: identity))
                    XCTAssertThrowsError(try storage.snapshot(workspace))
                }
            }
            try withWorkspace { owner, _, url in
                let before = try Data(contentsOf: url)
                var unsupported = try XCTUnwrap(owner.rawSnapshot)
                unsupported.spaces[0].protection = SpaceProtectionSettings(method: .password, storageVersion: 1)
                let file = try WorkspaceFile(path: url.appendingPathExtension("plain").path, supportsProtection: true)
                try file.enableProtectionPersistence()
                XCTAssertThrowsError(try file.save(unsupported))
                XCTAssertEqual(try Data(contentsOf: url), before)
            }
        }

        func testWithdrawnPayloadKeepsOrdinarySavingIndependentAndRetainsDivergentRAM() throws {
            for divergent in [false, true] {
                var live = Workspace()
                let ordinary = live.spaces[0].id
                let profile = try XCTUnwrap(live.addProfile(name: "Private fixture", icon: nil, isPrivate: false))
                let space = try XCTUnwrap(
                    live.addSpace(name: "Retained private fixture", profileID: profile.id, isPrivate: false))
                let index = try XCTUnwrap(live.spaceIndex(space))
                live.spaces[index].tabs = [
                    AvenTab(
                        url: try XCTUnwrap(URL(string: "https://private.example.test/retained")),
                        title: "Verified private marker")
                ]
                XCTAssertTrue(live.setSpaceProtection(.password, space: space, profile: profile.id, storageVersion: 2))
                live.unsealedSpaces.insert(space)
                let persisted = try JSONDecoder().decode(
                    ProtectedSpacePayload.self,
                    from: JSONEncoder().encode(ProtectedSpacePayload(workspace: live, space: space)))
                if divergent { live.spaces[index].tabs[0].title = "Newer private RAM marker" }
                let retained = try ProtectedSpacePayload(workspace: live, space: space)
                let identity = try XCTUnwrap(ProtectedSpaceIdentity(live.spaces[index]))
                live.selectedSpaceID = ordinary
                let retainedWorkspace = live
                try withWorkspace(try live.sealingSpaces([space])) { owner, _, url in
                    let storage = try XCTUnwrap(owner.file.encryptedStorage)
                    // This is the post-proof model boundary. The disposable
                    // provider-kill browser fixture exercises real NT withdrawal.
                    storage.rememberVerifiedPayload(persisted)
                    try storage.retainWithdrawnPayload(retained, identity: identity)
                    XCTAssertThrowsError(try storage.retainWithdrawnPayload(persisted, identity: identity))
                    try owner.mutate(in: owner.primaryWindowID, changingProtection: space) { $0 = retainedWorkspace }
                    XCTAssertTrue(owner.protectedAccess.grant(identity, in: try XCTUnwrap(owner.rawSnapshot)))
                    try owner.lockProtectedSpace(space)
                    XCTAssertFalse(owner.spaceIsAccessible(space))
                    XCTAssertFalse(owner.profileIsAccessible(profile.id))
                    XCTAssertFalse(try XCTUnwrap(owner.rawSnapshot).unsealedSpaces.contains(space))
                    XCTAssertEqual(storage.recoveryPending(profile.id), divergent)
                    let ordinaryURL = try XCTUnwrap(URL(string: "https://ordinary.example.test/after-provider-exit"))
                    try owner.mutate { workspace in
                        workspace.selectedSpaceID = ordinary
                        _ = workspace.appendNavigationTab(
                            ordinaryURL, profileID: nil, inSpace: try XCTUnwrap(workspace.spaceIndex(ordinary)))
                    }
                    let saved = try String(contentsOf: url, encoding: .utf8)
                    let publicWorkspace = try WorkspaceSnapshot.decode(Data(contentsOf: url)).workspace
                    XCTAssertTrue(publicWorkspace.spaces.flatMap(\.tabs).contains { $0.url == ordinaryURL })
                    XCTAssertFalse(saved.contains("Verified private marker"))
                    XCTAssertFalse(saved.contains("Newer private RAM marker"))
                    let retirement = profile.id.uuidString.withCString {
                        retireDesktopEncryptedMount(Unmanaged.passUnretained(owner).toOpaque(), $0)
                    }
                    XCTAssertEqual(retirement, (divergent ? WorkspaceStatus.busy : .ok).rawValue)
                    if divergent {
                        try owner.mutate { $0.selectedSpaceID = space }
                        let request = try owner.beginSpaceAuthentication(in: nil, space: space)
                        try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: false)
                        XCTAssertTrue(storage.recoveryPending(profile.id))
                        XCTAssertFalse(owner.spaceIsAccessible(space))
                        XCTAssertThrowsError(try storage.payload(identity))
                        XCTAssertTrue(storage.recoveryPending(profile.id))
                        XCTAssertFalse(storage.finishRetirement(profile.id))
                        // Only an actual verified encrypted write/read can make
                        // the retained payload safe to retire; cancellation cannot.
                        storage.rememberVerifiedPayload(retained)
                        XCTAssertTrue(storage.finishRetirement(profile.id))
                    }
                    XCTAssertFalse(storage.recoveryPending(profile.id))
                }
            }
        }

        private func withWorkspace(
            _ fixture: Workspace = Workspace(), enableSDK: Bool = true,
            _ body: (DesktopWorkspace, URL, URL) throws -> Void
        ) throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(Foundation.UUID().uuidString)
            let url = root.appendingPathComponent("Default/Workspace.json")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try WorkspaceSnapshot.encode(fixture, includeSessionHistory: true).write(to: url)
            let owner = try DesktopWorkspace(path: url.path, supportsProtection: true, encrypted: true)
            try owner.enableProtection()
            if enableSDK { try owner.enableWindowsCustosStorageV2() }
            try body(owner, root, url)
        }

        func testOrdinaryDirectoryCannotAdmitCommitOrExposeEncryptedEnrollment() throws {
            try withWorkspace { owner, root, url in
                let before = try Data(contentsOf: url)
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .createPrivateSpace,
                    space: nil, name: "Synthetic encrypted Space", method: .password)
                XCTAssertEqual(try owner.encryptedStorageState(token: plan.token), 2)
                XCTAssertThrowsError(try owner.encryptedStorageState(token: plan.token + 1))
                let profile = root.appendingPathComponent("Profile " + plan.profile.uuidString)
                try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false)
                let path = Array(profile.path.utf16) + [WCHAR(0)]
                let handle = path.withUnsafeBufferPointer {
                    CreateFileW(
                        $0.baseAddress, DWORD(FILE_READ_ATTRIBUTES | READ_CONTROL),
                        DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                        DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
                }
                let opened = try XCTUnwrap(handle)
                XCTAssertNotEqual(opened, INVALID_HANDLE_VALUE)
                defer { CloseHandle(opened) }
                XCTAssertThrowsError(
                    try owner.admitEncryptedWindowsMount(token: plan.token, handle: UInt(bitPattern: opened)))
                XCTAssertThrowsError(try owner.admitEncryptedWindowsMount(token: plan.token, handle: 0))
                XCTAssertThrowsError(
                    try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true))
                XCTAssertFalse(owner.profileIsAccessible(plan.profile))
                XCTAssertEqual(try Data(contentsOf: url), before)
                XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("Synthetic encrypted Space"))
            }
        }

        func testSealedStartupCannotGrantOrRemoveWithoutAdmittedStorage() throws {
            var workspace = Workspace()
            let space = workspace.spaces[0]
            workspace.spaces[0].tabs = [
                AvenTab(
                    url: try XCTUnwrap(URL(string: "https://sealed.example.test/private")), title: "Synthetic secret")
            ]
            XCTAssertTrue(
                workspace.setSpaceProtection(.password, space: space.id, profile: space.profileID, storageVersion: 2))
            workspace.unsealedSpaces.insert(space.id)
            let sealed = try workspace.sealingSpaces([space.id])
            try withWorkspace(sealed) { owner, _, url in
                let before = try Data(contentsOf: url)
                let request = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                XCTAssertEqual(try owner.encryptedStorageState(token: request.token), 2)
                XCTAssertThrowsError(try owner.prepareWindowsStorageRemoval(token: request.token))
                XCTAssertThrowsError(try owner.finishWindowsStorageRemoval(token: request.token, handle: 0))
                try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: false)
                XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                XCTAssertTrue(try XCTUnwrap(owner.rawSnapshot).unsealedSpaces.isEmpty)
                XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("Synthetic secret"))
                XCTAssertEqual(try Data(contentsOf: url), before)
                XCTAssertThrowsError(
                    try owner.prepareSpaceChange(
                        in: nil, operation: .removeProtection,
                        space: space.id, name: "", method: nil))
            }
        }

        func testRemovalProofCannotGrantBrowsingThroughGenericAuthentication() throws {
            var workspace = Workspace()
            let space = workspace.spaces[0]
            XCTAssertTrue(
                workspace.setSpaceProtection(.password, space: space.id, profile: space.profileID, storageVersion: 2))
            workspace.unsealedSpaces.insert(space.id)
            try withWorkspace(try workspace.sealingSpaces([space.id])) { owner, _, url in
                let before = try Data(contentsOf: url)
                let request = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                XCTAssertThrowsError(
                    try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
                ) { error in
                    XCTAssertEqual(error as? WorkspaceStatus, .invalid)
                }
                XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                XCTAssertFalse(owner.spaceIsAccessible(space.id))
                XCTAssertNil(owner.spaceAuthentication)
                XCTAssertEqual(try Data(contentsOf: url), before)
                let canceled = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                try owner.finishSpaceAuthentication(in: nil, token: canceled.token, authenticated: false)
                XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                XCTAssertEqual(try Data(contentsOf: url), before)
            }
        }

        func testCanceledRemovalDropsRetainedPayloadAndAllowsFreshRequest() throws {
            var workspace = Workspace()
            let space = workspace.spaces[0]
            XCTAssertTrue(
                workspace.setSpaceProtection(.password, space: space.id, profile: space.profileID, storageVersion: 2))
            workspace.unsealedSpaces.insert(space.id)
            let payload = try ProtectedSpacePayload(workspace: workspace, space: space.id)
            let sealed = try workspace.sealingSpaces([space.id])
            try withWorkspace(sealed) { owner, _, url in
                let before = try Data(contentsOf: url)
                let storage = try XCTUnwrap(owner.file.encryptedStorage)
                let canceled = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                storage.removal = .init(request: canceled, payload: payload, sealed: sealed, revision: owner.revision)
                try owner.finishSpaceAuthentication(in: nil, token: canceled.token, authenticated: false)
                XCTAssertNil(storage.removal)
                let next = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                XCTAssertGreaterThan(next.token, canceled.token)
                storage.removal = .init(request: next, payload: payload, sealed: sealed, revision: owner.revision)
                try owner.lockProtectedSpace(space.id)
                XCTAssertNil(storage.removal)
                XCTAssertNil(owner.spaceAuthentication)
                XCTAssertThrowsError(try owner.finishWindowsStorageRemoval(token: next.token, handle: 0))
                let fresh = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                XCTAssertGreaterThan(fresh.token, next.token)
                XCTAssertNil(storage.removal)
                try owner.finishSpaceAuthentication(in: nil, token: fresh.token, authenticated: false)
                let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
                let retiring = try owner.beginSpaceAuthentication(in: child.id, space: space.id, purpose: 1)
                storage.removal = .init(request: retiring, payload: payload, sealed: sealed, revision: owner.revision)
                owner.closeRegularWindow(child.id)
                XCTAssertNil(owner.spaceAuthentication)
                XCTAssertNil(storage.removal)
                let changed = try owner.beginSpaceAuthentication(in: nil, space: space.id, purpose: 1)
                storage.removal = .init(request: changed, payload: payload, sealed: sealed, revision: owner.revision)
                try owner.mutate { $0.sidebarVisible = false }
                XCTAssertNil(storage.removal)
                XCTAssertThrowsError(try owner.finishWindowsStorageRemoval(token: changed.token, handle: 0))
                XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("Synthetic secret"))
                XCTAssertNotEqual(try Data(contentsOf: url), before)
            }
        }

    }
#endif
