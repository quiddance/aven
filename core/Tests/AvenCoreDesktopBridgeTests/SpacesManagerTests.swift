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

    func testRowLinkRequiresACommittedWebPageWithoutCredentials() throws {
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/path?q=1#part")))
        XCTAssertEqual(tab.desktopRowActionFlags, 1 << 15)
        tab.pendingWebNavigation = true
        XCTAssertEqual(tab.desktopRowActionFlags, 0)
        tab.pendingWebNavigation = false
        for text in ["https://name@example.test/", "file:///C:/file.txt", "chrome://settings/", "about:blank"] {
            tab.url = try XCTUnwrap(URL(string: text))
            XCTAssertEqual(tab.desktopRowActionFlags, 0)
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
            XCTAssertThrowsError(try apply(.editPinnedURL, "chrome://settings/"))
            XCTAssertThrowsError(try apply(.editPinnedURL, "https://name@example.test/"))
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
                var shareable: [String] = []
                var profileTargets: [String] = []
                var rows: [(kind: Int32, space: String, id: String, title: String)] = []
            }
            let captured = Capture()
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let result = visitDesktopSpacesManager(
                Unmanaged.passUnretained(owner).toOpaque(), nil, Unmanaged.passUnretained(captured).toOpaque(),
                { context, space, _, _, _, _, _, flags, _ in
                    let capture = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                    capture.columns.append(String(cString: space))
                    if flags & (1 << 8) != 0 { capture.shareable.append(String(cString: space)) }
                },
                { context, kind, space, id, _, _, title, _, _, _, _, flags, _, _ in
                    let capture = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                    if flags & (1 << 11) != 0 { capture.profileTargets.append(String(cString: id)) }
                    capture.rows.append(
                        (kind, String(cString: space), String(cString: id), String(cString: title)))
                }, { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &rows)
            XCTAssertEqual(result, WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(captured.columns, original.spaces.map { $0.id.uuidString })
            XCTAssertEqual(captured.shareable, [original.spaces[1].id.uuidString])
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

    func testWebLinksReadOnlyTheRequestedSpaceAtThePresentedRevisions() throws {
        try withWorkspace { owner, original in
            let active = original.spaces[0]
            let source = original.spaces[1]
            let revision = owner.revision
            let rows = try XCTUnwrap(owner.commandRevisions(in: nil)).rows
            func read(
                _ space: UUID, version: UInt64, rows: UInt64, row: String = "", target: String = "",
                text: String = "", expected: WorkspaceStatus = .invalid
            ) -> String? {
                var status: Int32 = -1
                let result = applyDesktopSpacesManager(
                    Unmanaged.passUnretained(owner).toOpaque(), nil, version, rows, 23, space.uuidString,
                    row, target, text, UInt64(text.utf8.count), &status, nil)
                defer { disposeString(result) }
                XCTAssertEqual(status, expected.rawValue)
                return result.map { String(cString: $0) }
            }
            XCTAssertEqual(
                read(source.id, version: revision, rows: rows, expected: .ok),
                "Inactive\n\nInactive tab\nhttps://manager.example.test/inactive")
            XCTAssertNil(read(active.id, version: revision, rows: rows))
            XCTAssertNil(read(source.id, version: revision + 1, rows: rows))
            XCTAssertNil(read(source.id, version: revision, rows: rows + 1))
            XCTAssertNil(read(source.id, version: revision, rows: rows, row: source.tabs[0].id.uuidString))
            XCTAssertNil(read(source.id, version: revision, rows: rows, target: active.id.uuidString))
            XCTAssertNil(read(source.id, version: revision, rows: rows, text: "Other"))
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(owner.revision, revision)
            XCTAssertEqual(owner.commandRevisions(in: nil)?.rows, rows)
        }
    }

    func testPinResetWireIntentUsesTheWholeSpaceEvenWithHiddenPins() throws {
        try withWorkspace { owner, original in
            final class Capture {
                var eligible: [String] = []
                var retiring: [String] = []
            }
            let space = original.spaces[1]
            var pin = AvenTab(url: space.tabs[0].url, pinned: true)
            pin.folderID = space.folders[0].id
            pin.pinnedURL = try XCTUnwrap(URL(string: "https://saved.example.test/"))
            try owner.mutate { $0.spaces[1].tabs.append(pin) }
            let capture = Capture()
            let context = Unmanaged.passUnretained(capture).toOpaque()
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let result = visitDesktopSpacesManager(
                handle, nil, context,
                { context, space, _, _, _, _, _, flags, _ in
                    guard flags & (1 << 9) != 0 else { return }
                    let capture = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                    capture.eligible.append(String(cString: space))
                }, { _, _, _, _, _, _, _, _, _, _, _, _, _, _ in },
                { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &rows)
            XCTAssertEqual(result, WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(capture.eligible, [space.id.uuidString])

            var ticket: UInt64 = 0
            func reset(_ phase: Int32, row: String = "", name: String = "") -> Int32 {
                changeDesktopSpace(
                    handle, nil, phase, 14, space.id.uuidString, name, UInt64(name.utf8.count), 0,
                    row, "", "", "", 0, &ticket, 0, context,
                    { context, _, _, _, _, _, previous, _, _, _ in
                        guard previous.pointee != 0 else { return }
                        let capture = Unmanaged<Capture>.fromOpaque(context!).takeUnretainedValue()
                        capture.retiring.append(String(cString: previous))
                    }, nil)
            }
            XCTAssertEqual(reset(0, row: pin.id.uuidString), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(reset(0, name: "-" + pin.id.uuidString), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(reset(0), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(capture.retiring, [pin.id.uuidString])
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.last, pin)
            XCTAssertEqual(reset(1), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.last?.url, pin.pinnedURL)
        }
    }

    private final class Creation {
        var ticket: UInt64 = 0
        var space = ""
        var profile = ""

        func send(
            _ owner: DesktopWorkspace, phase: Int32, json: String = "", target: String = "", row: String = ""
        ) -> Int32 {
            changeDesktopSpace(
                Unmanaged.passUnretained(owner).toOpaque(), nil, phase, 12, space, json, UInt64(json.utf8.count),
                0, row, target, nil, nil, 0, &ticket, 0, Unmanaged.passUnretained(self).toOpaque(),
                { context, _, space, profile, _, _, _, _, _, _ in
                    let result = Unmanaged<Creation>.fromOpaque(context!).takeUnretainedValue()
                    result.space = String(cString: space)
                    result.profile = String(cString: profile)
                }, nil)
        }
    }

    func testCreateDraftReservesThenCommitsTheNamedProfileAndSpaceTogether() throws {
        try withWorkspace { owner, original in
            let json = #"{"name":"  Café  ","symbol":"💻","profileName":"  Studio ","profileIcon":"hammer.fill"}"#
            let cancelled = Creation()
            XCTAssertEqual(cancelled.send(owner, phase: 0, json: json), WorkspaceStatus.ok.rawValue)
            XCTAssertNotEqual(cancelled.ticket, 0)
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(cancelled.send(owner, phase: 2), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(cancelled.ticket, 0)
            XCTAssertEqual(cancelled.send(owner, phase: 1), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(owner.rawSnapshot, original)

            let draft = Creation()
            XCTAssertEqual(draft.send(owner, phase: 0, json: json), WorkspaceStatus.ok.rawValue)
            let space = try XCTUnwrap(UUID(uuidString: draft.space))
            let profile = try XCTUnwrap(UUID(uuidString: draft.profile))
            XCTAssertNotEqual(draft.space, cancelled.space)
            XCTAssertEqual(draft.send(owner, phase: 1), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(draft.ticket, 0)
            XCTAssertEqual(draft.send(owner, phase: 1), WorkspaceStatus.invalid.rawValue)
            let saved = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(
                saved.profiles, original.profiles + [AvenProfile(id: profile, name: "Studio", icon: "hammer.fill")])
            XCTAssertEqual(saved.spaces.count, original.spaces.count + 1)
            XCTAssertEqual(saved.spaces.last?.id, space)
            XCTAssertEqual(saved.spaces.last?.profileID, profile)
            XCTAssertEqual(saved.spaces.last?.name, "Café")
            XCTAssertEqual(saved.spaces.last?.symbol, "💻")
            XCTAssertEqual(saved.selectedSpaceID, space)
        }
    }

    func testCreateDraftWithExistingProfileMovesTabOnlyOnCurrentCommit() throws {
        try withWorkspace { owner, original in
            let json = #"{"name":"Reading","symbol":"bookmark.fill"}"#
            let target = original.profiles[0].id.uuidString
            let tab = original.spaces[1].tabs[0]
            let stale = Creation()
            XCTAssertEqual(stale.send(owner, phase: 0, json: json, target: target), WorkspaceStatus.ok.rawValue)
            try owner.mutate { $0.spaces[1].name = "Updated" }
            let before = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(stale.send(owner, phase: 1), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(owner.rawSnapshot, before)

            let draft = Creation()
            XCTAssertEqual(
                draft.send(owner, phase: 0, json: json, target: target, row: tab.id.uuidString),
                WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(draft.profile, target)
            XCTAssertEqual(owner.rawSnapshot, before)
            XCTAssertEqual(draft.send(owner, phase: 1), WorkspaceStatus.ok.rawValue)
            let saved = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(saved.profiles, original.profiles)
            XCTAssertTrue(saved.spaces[1].tabs.isEmpty)
            XCTAssertEqual(saved.spaces.last?.tabs.map(\.id), [tab.id])
            XCTAssertEqual(saved.spaces.last?.selectedTabID, tab.id)
            XCTAssertEqual(saved.spaces.last?.symbol, "bookmark.fill")
        }
    }

    func testRepeatedDropPreviewsPreserveThePendingSpaceDraft() throws {
        try withWorkspace { owner, original in
            let source = original.spaces[1]
            let moving = source.tabs[0]
            let destination = original.spaces[0]
            let pin = AvenTab(url: try XCTUnwrap(URL(string: "https://manager.example.test/pin")), pinned: true)
            try owner.mutate { workspace in
                workspace.spaces[0].tabs = [pin]
                workspace.spaces[0].selectedTabID = pin.id
            }
            let before = try XCTUnwrap(owner.rawSnapshot)
            let revision = owner.revision
            // Exercise the wire values alongside Creation's operation 12.
            let checkTransfer: Int32 = 9
            let checkGroupTabs: Int32 = 13
            func preview(_ operation: Int32, anchor: UUID, expected: WorkspaceStatus) {
                let name = operation == checkGroupTabs ? "New Folder" : ""
                var ticket: UInt64 = 0
                let status = changeDesktopSpace(
                    Unmanaged.passUnretained(owner).toOpaque(), nil, 0, operation, source.id.uuidString,
                    name, UInt64(name.utf8.count), 0, moving.id.uuidString, destination.id.uuidString,
                    nil, anchor.uuidString, 2, &ticket, 0, nil,
                    { _, _, _, _, _, _, _, _, _, _ in XCTFail("A drop preview emitted a transaction") }, nil)
                XCTAssertEqual(status, expected.rawValue)
                XCTAssertEqual(ticket, 0)
            }

            let json = #"{"name":"Reading","symbol":"bookmark.fill"}"#
            for phase: Int32 in [2, 1] {
                let draft = Creation()
                XCTAssertEqual(
                    draft.send(
                        owner, phase: 0, json: json, target: source.profileID.uuidString, row: moving.id.uuidString),
                    WorkspaceStatus.ok.rawValue)
                let token = draft.ticket
                XCTAssertNotEqual(token, 0)
                for _ in 0..<2 {
                    for operation in [checkGroupTabs, checkTransfer] {
                        preview(operation, anchor: pin.id, expected: .ok)
                        preview(operation, anchor: moving.id, expected: .invalid)
                        XCTAssertEqual(owner.nextSpaceProfileToken, token)
                        XCTAssertEqual(owner.spaceProfilePlans[owner.primaryWindowID]?.token, token)
                        XCTAssertEqual(owner.revision, revision)
                        XCTAssertEqual(owner.rawSnapshot, before)
                    }
                }
                XCTAssertEqual(draft.send(owner, phase: phase), WorkspaceStatus.ok.rawValue)
                XCTAssertEqual(draft.ticket, 0)
                XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
                if phase == 2 {
                    XCTAssertEqual(owner.rawSnapshot, before)
                } else {
                    let saved = try XCTUnwrap(owner.rawSnapshot)
                    XCTAssertEqual(saved.spaces.last?.id.uuidString, draft.space)
                    XCTAssertEqual(saved.spaces.last?.tabs.map(\.id), [moving.id])
                    XCTAssertEqual(saved.spaces[0].pinnedItems, [.tab(pin.id)])
                }
            }
        }
    }

    func testCreateDraftRejectsAmbiguousOrMalformedInputsBeforeReserving() throws {
        try withWorkspace { owner, original in
            let target = original.profiles[0].id.uuidString
            for (json, profile) in [
                ("{", target),
                (#"{"name":"New","symbol":"circle.fill"}"#, ""),
                (#"{"name":"New","symbol":"circle.fill","profileName":"Other"}"#, target),
                (#"{"name":"New","symbol":"circle.fill","profileIcon":"💻"}"#, target),
                (#"{"name":"New","symbol":"circle.fill","profileName":"\u2003"}"#, ""),
                (#"{"name":"Error\u0000Tail","symbol":"circle.fill"}"#, target),
                (#"{"name":"New","symbol":"unknown-symbol","profileName":"Other"}"#, ""),
            ] {
                let draft = Creation()
                XCTAssertEqual(
                    draft.send(owner, phase: 0, json: json, target: profile), WorkspaceStatus.invalid.rawValue)
                XCTAssertEqual(draft.ticket, 0)
                XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
                XCTAssertEqual(owner.rawSnapshot, original)
            }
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
            let folders = try XCTUnwrap(owner.rawSnapshot?.spaces[0].folders)
            let root = try XCTUnwrap(folders.first { $0.name == "Inactive" })
            XCTAssertEqual(folders.last?.parentID, root.id)
            XCTAssertEqual(folders.last?.name, "Collapsed folder")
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
        for input in [
            "about:blank", "file:///tmp/example.html", "https://name@site.example.test/",
            "https://ChromeWebStore.Google.com./",
        ] {
            pin.url = try XCTUnwrap(URL(string: input))
            XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
        }
        pin.url = address
        pin.pendingWebNavigation = true
        XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
        pin.pendingWebNavigation = false
        pin.folioID = UUID()
        XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
        pin.folioID = nil
        pin.keepsSourceProfile = true
        XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
        pin.keepsSourceProfile = nil
        pin.liveItem = LiveFolderItem(key: "managed", url: address, title: "Managed")
        XCTAssertFalse(pin.canSetDesktopWebsiteProfile)
    }

    func testWebsiteProfileReplacementPreservesPinnedSplitAndSelection() throws {
        for active in [true, false] {
            try withWorkspace { owner, original in
                let other = AvenProfile(name: "Other")
                var pin = AvenTab(
                    url: try XCTUnwrap(URL(string: "https://away.example.test/path")), title: "Away", pinned: true)
                pin.pinnedURL = try XCTUnwrap(URL(string: "https://home.example.test/"))
                let sibling = AvenTab(url: try XCTUnwrap(URL(string: "https://other.example.test/")), title: "Other")
                let split = AvenSplit(
                    tabIDs: [pin.id, sibling.id], layout: .sideBySide, anchor: pin.id, sizing: SplitSizing(primary: 0.6)
                )
                let space = original.spaces[0]
                try owner.mutate { workspace in
                    workspace.profiles.append(other)
                    workspace.spaces[0].tabs = [pin, sibling]
                    workspace.spaces[0].pinnedOrder = [.tab(pin.id)]
                    workspace.spaces[0].splits = [split]
                    workspace.spaces[0].selectedTabID = active ? pin.id : sibling.id
                }
                let before = try XCTUnwrap(owner.rawSnapshot)
                _ = try owner.applySpacesManager(
                    in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                    operation: .websiteProfile, space: space.id, row: pin.id, target: other.id, text: "")
                // Beforeunload can still refuse the replacement without losing the new rule.
                XCTAssertEqual(owner.rawSnapshot?.websiteProfiles, ["away.example.test": other.id])
                XCTAssertEqual(owner.rawSnapshot?.spaces, before.spaces)
                let replacement = try XCTUnwrap(
                    owner.applySpacesManager(
                        in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                        operation: .replaceWebsiteProfile, space: space.id, row: pin.id, target: other.id, text: ""))
                let result = try XCTUnwrap(owner.rawSnapshot?.spaces[0])
                var expected = split
                expected.tabIDs[0] = replacement
                expected.anchor = replacement
                XCTAssertEqual(result.splits, [expected])
                XCTAssertEqual(result.selectedTabID, active ? replacement : sibling.id)
                XCTAssertEqual(result.pinnedOrder, [.tab(replacement)])
                XCTAssertEqual(result.tabs[1], sibling)
                XCTAssertEqual(result.tabs[0].pinnedURL, pin.pinnedURL)
                XCTAssertEqual(result.tabs[0].profileID, other.id)
                XCTAssertFalse(result.tabs[0].canSetDesktopWebsiteProfile)
                XCTAssertThrowsError(
                    try owner.applySpacesManager(
                        in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                        operation: .websiteProfile, space: space.id, row: replacement, target: nil, text: ""))
                XCTAssertEqual(owner.rawSnapshot?.websiteProfiles, ["away.example.test": other.id])
            }
        }
    }

    func testWebsiteProfileConsentCannotFollowAChangeFromAnotherWindow() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[1]
            let tab = space.tabs[0]
            let chosen = AvenProfile(name: "Chosen")
            let later = AvenProfile(name: "Later")
            try owner.mutate { $0.profiles += [chosen, later] }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            func apply(_ operation: DesktopSpacesManagerOperation, _ profile: UUID, in window: UUID?) throws -> UUID? {
                try owner.applySpacesManager(
                    in: window, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: window)).rows,
                    operation: operation, space: space.id, row: tab.id, target: profile, text: "")
            }
            XCTAssertEqual(try apply(.websiteProfile, chosen.id, in: nil), tab.id)
            XCTAssertEqual(try apply(.websiteProfile, later.id, in: child.id), tab.id)
            let edited = owner.rawSnapshot
            // Even a fresh revision cannot authorize a different profile after consent.
            XCTAssertThrowsError(try apply(.replaceWebsiteProfile, chosen.id, in: nil))
            XCTAssertEqual(owner.rawSnapshot, edited)
            XCTAssertEqual(edited?.spaces[1].tabs, [tab])
            XCTAssertEqual(edited?.websiteProfiles, ["manager.example.test": later.id])
            XCTAssertNotNil(try apply(.replaceWebsiteProfile, later.id, in: nil))
        }
    }

    func testBackgroundSplitReplacementFollowsForegroundOwnerDuringProfileLoad() throws {
        try withWorkspace { owner, original in
            let space = original.spaces[0].id
            let page = AvenTab(url: try XCTUnwrap(URL(string: "https://away.example.test/")), title: "Page")
            let sibling = AvenTab(url: try XCTUnwrap(URL(string: "https://other.example.test/")), title: "Sibling")
            let other = AvenProfile(name: "Other")
            try owner.mutate { workspace in
                workspace.profiles.append(other)
                workspace.spaces[0].tabs = [page, sibling]
                workspace.spaces[0].splits = [
                    AvenSplit(tabIDs: [page.id, sibling.id], layout: .sideBySide, anchor: page.id)
                ]
                workspace.spaces[0].selectedTabID = sibling.id
            }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 3, target: sibling.id.uuidString)
            func apply(_ operation: DesktopSpacesManagerOperation) throws -> UUID {
                try XCTUnwrap(
                    owner.applySpacesManager(
                        in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                        operation: operation, space: space, row: page.id, target: other.id, text: ""))
            }
            XCTAssertEqual(try apply(.websiteProfile), page.id)
            let replacement = try apply(.replaceWebsiteProfile)
            for focused in [0, 1, 0] {
                XCTAssertEqual(
                    try owner.regularWindowPageHost(
                        tab: replacement, windows: [child], visible: [true, true], focused: focused),
                    focused)
                let current = try XCTUnwrap(owner.commandSnapshot(in: focused == 0 ? nil : child.id)?.spaces.first)
                XCTAssertEqual(current.selectedTabID, sibling.id)
                XCTAssertEqual(current.splits.first?.tabIDs, [replacement, sibling.id])
                XCTAssertEqual(current.tabs.first?.profileID, other.id)
                XCTAssertEqual(current.tabs.first?.pendingWebNavigation, true)
            }
        }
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
