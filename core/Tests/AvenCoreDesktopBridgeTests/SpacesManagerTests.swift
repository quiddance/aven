import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpacesManagerTests: XCTestCase {
    func testNameValidationUsesCoreUnicodeWhitespaceAndBounds() {
        for value in ["", "\u{a0}\u{2003}\n"] {
            XCTAssertEqual(value.withCString { desktopSpacesManagerNameValid($0, UInt64(value.utf8.count)) }, 0)
        }
        for value in [" Work ", "🌿", "Work\nProject"] {
            XCTAssertEqual(value.withCString { desktopSpacesManagerNameValid($0, UInt64(value.utf8.count)) }, 1)
        }
        let malformed: [CChar] = [-1]
        XCTAssertEqual(malformed.withUnsafeBufferPointer { desktopSpacesManagerNameValid($0.baseAddress, 1) }, 0)
        XCTAssertEqual(
            malformed.withUnsafeBufferPointer { desktopSpacesManagerNameValid($0.baseAddress, UInt64.max) }, 0)
    }

    private func withWorkspace(_ body: (DesktopWorkspace, Workspace) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var inactive = AvenSpace(name: "Inactive", profileID: workspace.profiles[0].id)
        inactive.tabs = [
            AvenTab(url: try XCTUnwrap(URL(string: "https://manager.example.test/inactive")), title: "Inactive tab")
        ]
        inactive.folders = [AvenFolder(name: "Collapsed folder")]
        inactive.folders[0].collapsed = true
        inactive.pinsCollapsed = true
        workspace.spaces.append(inactive)
        try JSONEncoder().encode(workspace).write(to: url)
        try body(DesktopWorkspace(path: url.path, supportsProtection: true), workspace)
    }

    func testTabIconEditsOneBackgroundTabAndRejectsStaleOrInvalidChanges() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let tab = space.tabs[0]
            func save(_ text: String, at revision: UInt64? = nil) throws {
                _ = try owner.applySpacesManager(
                    in: nil, revision: revision ?? owner.revision,
                    rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                    operation: .tabIcon, space: space.id, row: tab.id, target: nil, text: text)
            }

            let initial = owner.revision
            try save("leaf.fill")
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first?.icon, "leaf.fill")
            XCTAssertThrowsError(try save("not.a.preset"))
            try save("👩🏽‍💻")
            var expected = tab
            expected.icon = "👩🏽‍💻"
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first, expected)
            XCTAssertThrowsError(try save("A", at: initial))
            XCTAssertThrowsError(try save("AB"))
            XCTAssertThrowsError(try save(" "))
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first, expected)
            try save("")
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first, tab)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original.selectedSpaceID)
        }
    }

    func testUnloadedEssentialReturnsDirectlyFromAnotherSpace() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            var tile = space.tabs[0]
            let home = try XCTUnwrap(URL(string: "https://home.example.test/saved?test=1#top"))
            tile.pinned = true
            tile.essential = true
            tile.pinnedURL = home
            tile.pinnedTitle = "Original"
            try owner.mutate { workspace in workspace.spaces[1].tabs[0] = tile }
            let before = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertNil(desktopPinnedReturnURL(in: before, spaceID: space.id, tabID: tile.id))

            func reset(_ address: String, to destination: String, in target: UUID) throws {
                try owner.returnUnloadedPin(
                    in: nil, expectedSpace: target, tab: tile.id, expectedURL: address,
                    expectedDestination: destination, profile: space.profileID)
            }
            let away = tile.url.absoluteString
            XCTAssertThrowsError(try reset(away, to: home.absoluteString, in: original.spaces[0].id))
            XCTAssertThrowsError(try reset(home.absoluteString, to: home.absoluteString, in: space.id))
            XCTAssertThrowsError(try reset(away, to: away, in: space.id))
            XCTAssertEqual(owner.rawSnapshot, before)

            try reset(away, to: home.absoluteString, in: space.id)
            let after = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(after.selectedSpaceID, space.id)
            XCTAssertEqual(after.spaces[1].selectedTabID, tile.id)
            tile.url = home
            tile.title = "Original"
            tile.lastVisitedAt = try XCTUnwrap(after.spaces[1].tabs.first?.lastVisitedAt)
            XCTAssertEqual(after.spaces[1].tabs.first, tile)
            XCTAssertThrowsError(try reset(home.absoluteString, to: home.absoluteString, in: space.id))
        }
    }

    func testPinnedAddressEligibility() throws {
        let saved = try XCTUnwrap(URL(string: "https://pin.example.test/"))
        var pin = AvenTab(url: saved)
        XCTAssertEqual(pin.desktopPinnedAddressFlags, 0)
        pin = AvenTab(url: saved, pinned: true)
        XCTAssertEqual(pin.desktopPinnedAddressFlags, 1 << 9)
        pin.essential = true
        pin.url = try XCTUnwrap(URL(string: "https://pin.example.test/next#section"))
        XCTAssertEqual(pin.desktopPinnedAddressFlags, (1 << 9) | (1 << 10))
        pin.pendingWebNavigation = true
        XCTAssertEqual(pin.desktopPinnedAddressFlags, 1 << 9)
        pin.pendingWebNavigation = false
        pin.essential = false
        pin.liveItem = LiveFolderItem(key: "managed", url: saved, title: "Managed")
        XCTAssertEqual(pin.desktopPinnedAddressFlags, 0)
    }

    func testEditAndReplacePinnedAddressPreserveLivePageAndSelection() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let tab = space.tabs[0]
            func apply(_ operation: DesktopSpacesManagerOperation, _ text: String = "") throws {
                _ = try owner.applySpacesManager(
                    in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                    operation: operation, space: space.id, row: tab.id, target: nil, text: text)
            }

            let address = "https://pin.example.test/home?q=1#target"
            XCTAssertThrowsError(try apply(.editPinnedURL, address))
            try apply(.pinTab)
            let pinned = try XCTUnwrap(owner.rawSnapshot?.spaces[1].tabs.first)
            XCTAssertThrowsError(try apply(.editPinnedURL, "not a URL"))
            XCTAssertThrowsError(try apply(.replacePinnedURL))
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first, pinned)
            try apply(.editPinnedURL, "  \(address)  ")
            var expected = pinned
            expected.pinnedURL = URL(string: address)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first, expected)
            try apply(.replacePinnedURL)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first, pinned)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original.selectedSpaceID)
        }
    }

    func testMuteTargetsOneTabAndRejectsStaleMenuWithoutChangingSelection() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let tab = space.tabs[0].id
            let revision = owner.revision
            let rows = try XCTUnwrap(owner.commandRevisions(in: nil)).rows

            func mutedIDs() -> [String] {
                var ids = [String]()
                withUnsafeMutablePointer(to: &ids) { result in
                    owner.visit(
                        { context, kind, id, _, _, _, _, _, flags in
                            guard kind == 3, flags & (1 << 8) != 0, let context else { return }
                            context.assumingMemoryBound(to: [String].self).pointee.append(String(cString: id))
                        }, context: result)
                }
                return ids
            }

            XCTAssertTrue(mutedIDs().isEmpty)
            XCTAssertEqual(
                try owner.applySpacesManager(
                    in: nil, revision: revision, rows: rows, operation: .toggleMute, space: space.id,
                    row: tab, target: nil, text: ""), tab)
            XCTAssertEqual(mutedIDs(), [tab.uuidString])
            XCTAssertThrowsError(
                try owner.applySpacesManager(
                    in: nil, revision: revision, rows: rows, operation: .toggleMute, space: space.id,
                    row: tab, target: nil, text: ""))
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs[0].muted, true)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original.selectedSpaceID)
            _ = try owner.applySpacesManager(
                in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                operation: .toggleMute, space: space.id, row: tab, target: nil, text: "")
            XCTAssertTrue(mutedIDs().isEmpty)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs[0].muted, false)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original.selectedSpaceID)
        }
    }

    func testInactiveFolderEditAndSpaceReorderPreserveOwnerSelections() throws {
        try withWorkspace { owner, original in
            let inactive = original.spaces[1].id
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 1, target: inactive.uuidString)
            let selected = try XCTUnwrap(owner.snapshot).selectedSpaceID
            let revision = owner.revision
            let rows = try XCTUnwrap(owner.commandRevisions(in: nil)).rows
            XCTAssertNotNil(
                try owner.applySpacesManager(
                    in: nil, revision: revision, rows: rows, operation: .createFolder, space: inactive,
                    row: nil, target: nil, text: "New inactive folder"))
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, selected)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, inactive)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].folders.last?.name, "New inactive folder")
            XCTAssertThrowsError(
                try owner.applySpacesManager(
                    in: nil, revision: revision, rows: rows, operation: .moveLeft, space: inactive,
                    row: nil, target: nil, text: ""))
            _ = try owner.applySpacesManager(
                in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                operation: .moveLeft, space: inactive, row: nil, target: nil, text: "")
            XCTAssertEqual(owner.rawSnapshot?.spaces.first?.id, inactive)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, selected)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, inactive)
        }
    }

    func testManagerProjectsInactiveRowsWithoutSelectingOrNewTabRow() throws {
        try withWorkspace { owner, original in
            final class Capture {
                var columns: [String] = []
                var profileTargets: [String] = []
                var rows: [(kind: Int32, space: String, id: String, title: String)] = []
            }
            let captured = Capture()
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let result = visitDesktopSpacesManager(
                Unmanaged.passUnretained(owner).toOpaque(), nil, Unmanaged.passUnretained(captured).toOpaque(),
                { context, space, _, _, _, _, _, _, _ in
                    Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue().columns.append(String(cString: space))
                },
                { context, kind, space, id, _, _, title, _, _, _, _, flags, _, _ in
                    let capture = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                    if flags & (1 << 11) != 0 { capture.profileTargets.append(String(cString: id)) }
                    capture.rows.append(
                        (kind, String(cString: space), String(cString: id), String(cString: title)))
                }, { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &rows)
            XCTAssertEqual(result, WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(captured.columns, original.spaces.map { $0.id.uuidString })
            XCTAssertEqual(captured.profileTargets, [original.spaces[1].tabs[0].id.uuidString])
            XCTAssertTrue(
                captured.rows.contains { $0.space == original.spaces[1].id.uuidString && $0.title == "Inactive tab" })
            XCTAssertTrue(captured.rows.contains { $0.kind == 6 && $0.title == "Collapsed folder" })
            XCTAssertFalse(captured.rows.contains { $0.kind == 9 })
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(revision, 0)
            XCTAssertEqual(rows, 0)
        }
    }

    func testExportSelectsDestinationAndKeepsOtherOwnerSelection() throws {
        try withWorkspace { owner, original in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let source = original.spaces[1].id
            let destination = original.spaces[0].id
            try owner.selectRegularWindow(id: child.id, action: 1, target: source.uuidString)
            _ = try owner.applySpacesManager(
                in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                operation: .exportSpace, space: source, row: nil, target: destination, text: "")
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, destination)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, source)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].folders.last?.name, "Inactive")
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.last?.url, original.spaces[1].tabs[0].url)
        }
    }
    func testInactiveFolderUsesManagerScopeWithoutRelaxingOldReader() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let folder = space.folders[0]
            let visitor: FolderVisitor = { _, _, _, _, _, _, _, _, _, _, _ in }
            XCTAssertThrowsError(
                try owner.visitFolder(
                    in: nil, expectedSpace: space.id,
                    expectedProfile: space.profileID, folder: folder.id, context: nil, visitor: visitor))
            _ = try owner.visitFolder(
                in: nil, expectedSpace: space.id, expectedProfile: space.profileID,
                folder: folder.id, context: nil, visitor: visitor, manager: true)
            XCTAssertEqual(owner.rawSnapshot, original)
        }
    }

    func testInactiveClearReusesSharedMediaPolicyAndOldReaderStaysSelectedOnly() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let tab = space.tabs[0]
            XCTAssertThrowsError(
                try owner.canClearTab(
                    in: nil, expectedSpace: space.id,
                    tab: tab.id, sourceProfile: space.profileID, mediaFlags: 0))
            XCTAssertTrue(
                try owner.canClearTab(
                    in: nil, expectedSpace: space.id,
                    tab: tab.id, sourceProfile: space.profileID, mediaFlags: 0, manager: true))
            for flag: UInt32 in [1, 2, 4] {
                XCTAssertFalse(
                    try owner.canClearTab(
                        in: nil, expectedSpace: space.id,
                        tab: tab.id, sourceProfile: space.profileID, mediaFlags: flag, manager: true))
            }
            XCTAssertEqual(owner.rawSnapshot, original)
        }
    }

    func testWebsiteProfileEligibilityFollowsTheCurrentPage() throws {
        let address = try XCTUnwrap(URL(string: "https://site.example.test/path"))
        var pin = AvenTab(url: address, title: "Site", pinned: true)
        pin.pinnedURL = try XCTUnwrap(URL(string: "https://chromewebstore.google.com/"))
        XCTAssertTrue(pin.canSetDesktopWebsiteProfile)
        for input in ["about:blank", "https://name@site.example.test/", "https://ChromeWebStore.Google.com./"] {
            pin.url = try XCTUnwrap(URL(string: input))
            XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
        }
        pin.url = address
        pin.pendingWebNavigation = true
        XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
        pin.pendingWebNavigation = false
        pin.liveItem = LiveFolderItem(key: "managed", url: address, title: "Managed")
        XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
    }

    func testWebsiteProfileRuleRejectsStaleCommandsAndClearsWithoutChangingTheTab() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let tab = space.tabs[0]
            let initial = owner.revision
            func apply(_ target: UUID?, at revision: UInt64) throws {
                _ = try owner.applySpacesManager(
                    in: nil, revision: revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                    operation: .websiteProfile, space: space.id, row: tab.id, target: target, text: "")
            }
            try apply(space.profileID, at: initial)
            let assigned = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(assigned.websiteProfiles, ["manager.example.test": space.profileID])
            XCTAssertThrowsError(try apply(nil, at: initial))
            XCTAssertThrowsError(try apply(UUID(), at: owner.revision))
            XCTAssertEqual(owner.rawSnapshot, assigned)
            try apply(nil, at: owner.revision)
            XCTAssertNil(owner.rawSnapshot?.websiteProfiles)
            XCTAssertEqual(owner.rawSnapshot?.spaces, assigned.spaces)
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, original.selectedSpaceID)
        }
    }

    func testSameWebsiteProfileAssignmentPinsInactiveBindingWithoutSelecting() throws {
        try withWorkspace { owner, original in
            let source = original.spaces[1]
            let tab = source.tabs[0]
            XCTAssertNil(tab.profileID)
            _ = try owner.applySpacesManager(
                in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                operation: .websiteProfile, space: source.id, row: tab.id, target: source.profileID, text: "")
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs[0].profileID, source.profileID)
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs[0].id, tab.id)
        }
    }

}
