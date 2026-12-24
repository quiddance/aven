import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

// Windows requires SDK-backed profile admission, covered by WindowsEncryptedStorageTests.
#if !os(Windows)
    final class DesktopSpaceProtectionBridgeTests: XCTestCase {
        private func withWorkspace(_ body: (URL, Workspace) throws -> Void) throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("workspace.json")
            var workspace = Workspace()
            workspace.spaces[0].protection = .init(method: .password)
            workspace.version = 2
            let tab = AvenTab(
                url: try XCTUnwrap(URL(string: "https://protected.example.test/owned")), title: "Owned secret")
            workspace.spaces[0].tabs = [tab]
            workspace.spaces[0].selectedTabID = tab.id
            try JSONEncoder().encode(workspace).write(to: url)
            try body(url, workspace)
        }

        func testExplicitOptInLoadsRedactedAndOldClientStillRefusesBytes() throws {
            try withWorkspace { url, original in
                let bytes = try Data(contentsOf: url)
                do {
                    let file = try WorkspaceFile(path: url.path)
                    XCTAssertThrowsError(try file.load()) { XCTAssertEqual($0 as? WorkspaceStatus, .unsupported) }
                }
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                XCTAssertThrowsError(try owner.beginSpaceAuthentication(in: nil, space: original.spaces[0].id))
                XCTAssertThrowsError(try owner.savePrimaryWindowPlacement(.init(x: 1, y: 2, width: 900, height: 700)))
                XCTAssertEqual(owner.rawSnapshot, original)
                XCTAssertEqual(owner.snapshot?.spaces[0].name, original.spaces[0].name)
                XCTAssertTrue(try XCTUnwrap(owner.snapshot).spaces[0].tabs.isEmpty)
                XCTAssertFalse(owner.profileIsAccessible(original.spaces[0].profileID))
                XCTAssertEqual(try Data(contentsOf: url), bytes)
            }
        }

        func testFailedOwnerBindingPreservesUnsanitizedProtectedBytes() throws {
            try withWorkspace { url, original in
                var fixture = original
                fixture.spaces[0].tabs[0].url = try XCTUnwrap(
                    URL(string: "https://owned:secret@protected.example.test/owned"))
                try JSONEncoder().encode(fixture).write(to: url)
                let bytes = try Data(contentsOf: url)
                do {
                    let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                    XCTAssertFalse(owner.protectionReady)
                    XCTAssertThrowsError(try owner.beginSpaceAuthentication(in: nil, space: fixture.spaces[0].id))
                    XCTAssertEqual(try Data(contentsOf: url), bytes)
                }
                XCTAssertEqual(try Data(contentsOf: url), bytes)
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                XCTAssertTrue(owner.protectionReady)
                XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("owned:secret@"))
            }
        }

        func testTupleGrantLockAndStaleCompletion() throws {
            try withWorkspace { url, original in
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                let space = original.spaces[0]
                let request = try owner.beginSpaceAuthentication(in: nil, space: space.id)
                XCTAssertThrowsError(try owner.beginSpaceAuthentication(in: nil, space: space.id))
                try owner.lockProtectedSpace(space.id)
                XCTAssertThrowsError(
                    try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true))
                XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                let next = try owner.beginSpaceAuthentication(in: nil, space: space.id)
                XCTAssertGreaterThan(next.token, request.token)
                try owner.finishSpaceAuthentication(in: nil, token: next.token, authenticated: true)
                XCTAssertTrue(owner.profileIsAccessible(space.profileID))
                XCTAssertEqual(owner.snapshot, original)
                XCTAssertThrowsError(
                    try owner.finishSpaceAuthentication(in: nil, token: next.token, authenticated: true))
                try owner.lockProtectedSpace(nil)
                XCTAssertFalse(owner.profileIsAccessible(space.profileID))
                XCTAssertEqual(owner.rawSnapshot, original)
            }
        }

        func testLockedColumnOmitsBothMoveActionsButNeighborsMayPassIt() throws {
            try withWorkspace { url, original in
                let locked = original.spaces[0]
                let profile = AvenProfile(name: "Regular")
                let first = AvenSpace(name: "First", profileID: profile.id)
                let last = AvenSpace(name: "Last", profileID: profile.id)
                var fixture = original
                fixture.profiles.append(profile)
                fixture.spaces = [first, locked, last]
                try JSONEncoder().encode(fixture).write(to: url)
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()

                final class Capture {
                    var flags: [UInt32] = []
                }
                let captured = Capture()
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                let result = visitDesktopSpacesManager(
                    Unmanaged.passUnretained(owner).toOpaque(), nil, Unmanaged.passUnretained(captured).toOpaque(),
                    { context, _, _, _, _, _, _, flags, _ in
                        Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue().flags.append(flags)
                    }, { _, _, _, _, _, _, _, _, _, _, _, _, _, _ in }, { _, _, _, _, _ in },
                    { _, _, _, _, _, _, _ in }, &revision, &rows)
                XCTAssertEqual(result, WorkspaceStatus.ok.rawValue)
                XCTAssertEqual(captured.flags.map { $0 & (2 | 4 | 16) }, [4, 16, 2])
                _ = try owner.applySpacesManager(
                    in: nil, revision: revision, rows: rows, operation: .moveLeft, space: last.id,
                    row: nil, target: nil, text: "")
                XCTAssertEqual(owner.rawSnapshot?.spaces, [first, last, locked])
                XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, original.selectedSpaceID)
                XCTAssertFalse(owner.spaceIsAccessible(locked.id))
            }
        }

        func testLockedSpaceCannotMoveAndUnlockDoesNotGrantSharingOrProfileReuse() throws {
            try withWorkspace { url, original in
                var fixture = original
                let other = AvenProfile(name: "Regular")
                fixture.profiles.append(other)
                fixture.spaces.append(AvenSpace(name: "Reading", profileID: other.id))
                try JSONEncoder().encode(fixture).write(to: url)
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                let space = fixture.spaces[0]
                let rows = try XCTUnwrap(owner.commandRevisions(in: nil)).rows
                XCTAssertThrowsError(
                    try owner.applySpacesManager(
                        in: nil, revision: owner.revision, rows: rows, operation: .moveRight, space: space.id,
                        row: nil, target: nil, text: "")
                ) { XCTAssertEqual($0 as? WorkspaceStatus, .unsupported) }

                let request = try owner.beginSpaceAuthentication(in: nil, space: space.id)
                try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
                XCTAssertTrue(owner.profileIsAccessible(space.profileID))
                XCTAssertThrowsError(
                    try owner.prepareSpaceChange(
                        in: nil, operation: .createSpace, space: nil, name: "Other", method: nil,
                        target: space.profileID))
                var status: Int32 = -1
                let current = try XCTUnwrap(owner.commandRevisions(in: nil)).rows
                let result = applyDesktopSpacesManager(
                    Unmanaged.passUnretained(owner).toOpaque(), nil, owner.revision, current,
                    23, space.id.uuidString, nil, nil, nil, 0, &status, nil)
                defer { disposeString(result) }
                XCTAssertNil(result)
                XCTAssertEqual(status, WorkspaceStatus.invalid.rawValue)
                XCTAssertEqual(owner.rawSnapshot, fixture)
            }
        }

        func testDirectMutationOfLockedContentFailsWithoutPersisting() throws {
            try withWorkspace { url, original in
                let bytes = try Data(contentsOf: url)
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                XCTAssertThrowsError(try owner.mutate { workspace in workspace.spaces[0].tabs.removeAll() })
                XCTAssertEqual(owner.rawSnapshot, original)
                XCTAssertEqual(try Data(contentsOf: url), bytes)
                try owner.savePrimaryWindowPlacement(.init(x: 0, y: 0, width: 900, height: 700))
                XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs, original.spaces[0].tabs)
                XCTAssertEqual(
                    try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url)).spaces[0].tabs,
                    original.spaces[0].tabs)
            }
        }

        func testUnrelatedMutationPrunesOnlyUnprotectedNavigation() throws {
            try withWorkspace { url, original in
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                let space = original.spaces[0]
                let request = try owner.beginSpaceAuthentication(in: nil, space: space.id)
                try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
                let tab = try XCTUnwrap(space.tabs.first)
                let retained = try XCTUnwrap(
                    TabNavigation(snapshot: [
                        "urls": ["https://protected.example.test/first", tab.url.absoluteString], "selectedIndex": 1,
                    ]))
                try owner.mutate { workspace in workspace.tabNavigation = [tab.id: retained, UUID(): retained] }
                try owner.lockProtectedSpace(nil)
                try owner.mutate { workspace in workspace.sidebarVisible = false }
                XCTAssertEqual(owner.rawSnapshot?.tabNavigation?[tab.id], retained)
                XCTAssertEqual(owner.rawSnapshot?.tabNavigation?.count, 1)
                XCTAssertTrue(try XCTUnwrap(owner.snapshot).tabNavigation?.isEmpty ?? true)
            }
        }

        func testOwnDevicePromptRevokesPriorGrantsButPreservesOnlyItsRequest() throws {
            try withWorkspace { url, original in
                var fixture = original
                let profile = AvenProfile(name: "Second private profile")
                fixture.profiles.append(profile)
                var second = AvenSpace(name: "Second private Space", profileID: profile.id)
                second.protection = .init(method: .deviceOwner)
                fixture.spaces.append(second)
                fixture.selectedSpaceID = second.id
                try JSONEncoder().encode(fixture).write(to: url)
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                let first = try owner.beginSpaceAuthentication(in: nil, space: original.spaces[0].id, purpose: 1)
                try owner.finishSpaceAuthentication(in: nil, token: first.token, authenticated: true)
                let request = try owner.beginSpaceAuthentication(in: nil, space: second.id)
                try owner.lockProtectedSpace(nil, preserving: request.token)
                XCTAssertFalse(owner.profileIsAccessible(original.spaces[0].profileID))
                XCTAssertFalse(owner.profileIsAccessible(profile.id))
                try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
                XCTAssertTrue(owner.profileIsAccessible(profile.id))
                XCTAssertFalse(owner.profileIsAccessible(original.spaces[0].profileID))
                let canceled = try owner.beginSpaceAuthentication(in: nil, space: second.id)
                try owner.lockProtectedSpace(nil)
                XCTAssertThrowsError(
                    try owner.finishSpaceAuthentication(in: nil, token: canceled.token, authenticated: true))
                XCTAssertFalse(owner.profileIsAccessible(profile.id))
            }
        }

        func testUnlockRequiresSameSelectedTargetAndVisitorCannotMutate() throws {
            try withWorkspace { url, original in
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                final class Capture {
                    let owner: DesktopWorkspace
                    var refused = false
                    init(_ owner: DesktopWorkspace) { self.owner = owner }
                }
                let captured = Capture(owner)
                let result = original.spaces[0].id.uuidString.withCString { space in
                    beginDesktopSpaceAuthentication(
                        Unmanaged.passUnretained(owner).toOpaque(), nil, space, 0,
                        Unmanaged.passUnretained(captured).toOpaque()
                    ) { context, _, _, _, _, _ in
                        let state = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                        do { try state.owner.mutate { $0.sidebarVisible = false } } catch { state.refused = true }
                    }
                }
                XCTAssertEqual(result, WorkspaceStatus.ok.rawValue)
                XCTAssertTrue(captured.refused)
                try owner.lockProtectedSpace(nil)
                var other = AvenSpace(name: "Ordinary", profileID: original.profiles[0].id)
                other.profileID = UUID()
                // Use a separate regular profile; protected profile IDs cannot be reused.
                try owner.mutate { workspace in
                    let profile = AvenProfile(name: "Ordinary profile")
                    workspace.profiles.append(profile)
                    other.profileID = profile.id
                    workspace.spaces.append(other)
                }
                let request = try owner.beginSpaceAuthentication(in: nil, space: original.spaces[0].id)
                try owner.mutate { $0.selectedSpaceID = other.id }
                XCTAssertThrowsError(
                    try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true))
                XCTAssertFalse(owner.profileIsAccessible(original.spaces[0].profileID))
                XCTAssertThrowsError(try owner.beginSpaceAuthentication(in: nil, space: original.spaces[0].id))
            }
        }

        func testPrivateWindowNeverUsesReservedProtectedProfile() throws {
            try withWorkspace { url, original in
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                XCTAssertThrowsError(try owner.openPrivateWindow(from: nil))
                let profile = AvenProfile(name: "Regular fallback")
                try owner.mutate { $0.profiles.append(profile) }
                let window = try owner.openPrivateWindow(from: nil)
                XCTAssertEqual(window.parentProfileID, profile.id)
                XCTAssertNotEqual(window.parentProfileID, original.spaces[0].profileID)
                XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, original.selectedSpaceID)
            }
        }
        func testParkedLockedQuickViewDoesNotBlockSplitEligibilityOrLoseLifecycle() throws {
            try withWorkspace { url, original in
                let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
                try owner.enableProtection()
                let source = original.spaces[0]
                let request = try owner.beginSpaceAuthentication(in: nil, space: source.id)
                try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
                let page = UUID()
                let preview = try XCTUnwrap(
                    owner.beginQuickView(
                        source: source.tabs[0].id, page: page,
                        profile: source.profileID, in: nil))
                XCTAssertTrue(owner.hasPresentedQuickView(in: nil))
                XCTAssertThrowsError(
                    try owner.validateSplitCommand(
                        in: nil, space: source.id,
                        selected: source.tabs[0].id, split: nil))
                try owner.lockProtectedSpace(nil)
                XCTAssertFalse(owner.hasPresentedQuickView(in: nil))
                var ordinary = AvenSpace(name: "Ordinary", profileID: UUID())
                let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://ordinary.example.test/")), title: "Ordinary")
                ordinary.tabs = [tab]
                ordinary.selectedTabID = tab.id
                try owner.mutate { workspace in
                    let profile = AvenProfile(name: "Ordinary")
                    ordinary.profileID = profile.id
                    workspace.profiles.append(profile)
                    workspace.spaces.append(ordinary)
                    workspace.selectedSpaceID = ordinary.id
                }
                XCTAssertNoThrow(
                    try owner.validateSplitCommand(in: nil, space: ordinary.id, selected: tab.id, split: nil))
                // A preview belongs to its source tab. The locked child stays parked independently.
                let ordinaryPage = UUID()
                let second = try XCTUnwrap(
                    owner.beginQuickView(source: tab.id, page: ordinaryPage, profile: ordinary.profileID, in: nil))
                XCTAssertTrue(owner.hasPresentedQuickView(in: nil))
                XCTAssertTrue(owner.retainsQuickView(source: source.tabs[0].id, profile: source.profileID, in: nil))
                XCTAssertNotNil(owner.requestQuickViewClose(id: preview, page: page, in: nil))
                XCTAssertTrue(owner.hasPresentedQuickView(in: nil))
                XCTAssertTrue(owner.discardQuickView(id: second, page: ordinaryPage, in: nil))
                XCTAssertFalse(owner.hasPresentedQuickView(in: nil))
            }
        }

    }
#endif
