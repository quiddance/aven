import AvenCore
import Foundation
import XCTest

final class BrowserSessionTests: XCTestCase {
    func testWindowSelectionSurvivesSharedWorkspaceEditsAndDropsRemovedTabs() {
        var workspace = Workspace()
        let first = AvenTab(url: URL(string: "https://example.test/first")!)
        let second = AvenTab(url: URL(string: "https://example.test/second")!)
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = second.id
        let mirror = RegularWindowSelection(workspace: workspace)
        workspace.spaces[0].selectedTabID = first.id
        workspace.spaces[0].tabs[1].title = "Shared edit"
        XCTAssertEqual(mirror.applying(to: workspace).spaces[0].selectedTabID, second.id)
        XCTAssertEqual(mirror.applying(to: workspace).spaces[0].tabs[1].title, "Shared edit")
        workspace.spaces[0].tabs.removeLast()
        XCTAssertNil(mirror.applying(to: workspace).spaces[0].selectedTabID)
        XCTAssertEqual(workspace.spaces[0].selectedTabID, first.id)
    }

    private func encryptedSelectionFixture() throws -> (Workspace, Data, UUID, UUID, UUID) {
        var workspace = Workspace()
        let profile = AvenProfile(name: "Encrypted selection fixture")
        var space = AvenSpace(name: "Private selection fixture", profileID: profile.id)
        let first = AvenTab(url: try XCTUnwrap(URL(string: "https://selection.example.test/first")))
        let second = AvenTab(url: try XCTUnwrap(URL(string: "https://selection.example.test/second")))
        space.tabs = [first, second]
        space.selectedTabID = first.id
        workspace.profiles.append(profile)
        workspace.spaces.append(space)
        workspace.selectedSpaceID = space.id
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id, storageVersion: 1))
        workspace.unsealedSpaces.insert(space.id)
        let payload = try JSONEncoder().encode(ProtectedSpacePayload(workspace: workspace, space: space.id))
        return (workspace, payload, space.id, first.id, second.id)
    }

    func testSealingAndRestoringFromAnotherWindowPreservesDistinctPrivateSelections() throws {
        let (workspace, bytes, space, first, second) = try encryptedSelectionFixture()
        let session = BrowserSession<UUID>(workspace: workspace)
        var childWorkspace = workspace
        childWorkspace.spaces[1].selectedTabID = second
        let child = session.openWindow(selection: childWorkspace)
        let sealed = try workspace.sealingSpaces([space])
        session.updateWorkspace(sealed, in: session.primaryWindowID)
        for window in [session.primaryWindowID, child] {
            let hidden = try XCTUnwrap(session.snapshot(in: window))
            XCTAssertTrue(hidden.spaces[1].tabs.isEmpty)
            XCTAssertNil(hidden.spaces[1].selectedTabID)
        }
        let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
        let restored = try payload.restoring(in: XCTUnwrap(session.snapshot(in: child)))
        session.updateWorkspace(restored, in: child)
        XCTAssertEqual(session.snapshot(in: session.primaryWindowID)?.spaces[1].selectedTabID, first)
        XCTAssertEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, second)
        var selected = try XCTUnwrap(session.snapshot(in: child))
        selected.spaces[1].selectedTabID = second
        session.updateWorkspace(selected, in: child)
        var removed = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        removed.spaces[1].tabs.removeAll { $0.id == second }
        session.updateWorkspace(removed, in: session.primaryWindowID)
        XCTAssertNil(session.snapshot(in: child)?.spaces[1].selectedTabID)
    }

    func testSealedWorkspaceRestartPreservesSavedChildPrivateSelectionUntilPayloadReturns() throws {
        var (workspace, bytes, space, first, second) = try encryptedSelectionFixture()
        var childWorkspace = workspace
        childWorkspace.spaces[1].selectedTabID = second
        let saved = RegularWindowState(id: UUID(), placement: nil, workspace: childWorkspace)
        workspace.regularWindowStates = [saved]
        let sealed = try workspace.sealingSpaces([space])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true).write(to: file, options: .atomic)
        let loaded = try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace
        XCTAssertEqual(loaded.regularWindowStates, [saved])
        let session = BrowserSession<UUID>(workspace: loaded)
        let child = session.openWindow(restoring: try XCTUnwrap(loaded.regularWindowStates?.first))
        XCTAssertNil(session.snapshot(in: child)?.spaces[1].selectedTabID)
        let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
        session.updateWorkspace(try payload.restoring(in: loaded), in: session.primaryWindowID)
        XCTAssertEqual(session.snapshot(in: session.primaryWindowID)?.spaces[1].selectedTabID, first)
        XCTAssertEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, second)
        XCTAssertEqual(session.snapshot(in: child)?.spaces[0], workspace.spaces[0])
    }

    func testPersistedRefreshWhileSealedKeepsSavedPrivateSelectionAcrossRestart() throws {
        var (workspace, bytes, space, first, second) = try encryptedSelectionFixture()
        var childWorkspace = workspace
        childWorkspace.spaces[1].selectedTabID = second
        let saved = RegularWindowState(id: UUID(), placement: nil, workspace: childWorkspace)
        workspace.regularWindowStates = [saved]
        let session = BrowserSession<UUID>(workspace: workspace)
        let child = session.openWindow(restoring: saved)
        var savedBytes: Data?
        XCTAssertTrue(
            try session.updateWorkspace(workspace.sealingSpaces([space]), in: session.primaryWindowID) {
                savedBytes = try WorkspaceSnapshot.encode($0, includeSessionHistory: true)
            })
        var edited = try XCTUnwrap(session.snapshot(in: child))
        edited.spaces[0].name = "Ordinary edit while sealed"
        XCTAssertTrue(
            try session.updateWorkspace(
                edited, in: child, refreshingSavedWindows: [saved.id: child],
                persist: { savedBytes = try WorkspaceSnapshot.encode($0, includeSessionHistory: true) }))
        XCTAssertNil(session.snapshot(in: child)?.spaces[1].selectedTabID)
        let loaded = try WorkspaceSnapshot.decode(XCTUnwrap(savedBytes)).workspace
        let record = try XCTUnwrap(loaded.regularWindowStates?.first)
        XCTAssertEqual(record.selections[space], second)
        let restarted = BrowserSession<UUID>(workspace: loaded)
        let restoredChild = restarted.openWindow(restoring: record)
        let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
        restarted.updateWorkspace(try payload.restoring(in: loaded), in: restarted.primaryWindowID)
        XCTAssertEqual(restarted.snapshot(in: restarted.primaryWindowID)?.spaces[1].selectedTabID, first)
        XCTAssertEqual(restarted.snapshot(in: restoredChild)?.spaces[1].selectedTabID, second)
        XCTAssertEqual(restarted.snapshot(in: restoredChild)?.spaces[0].name, "Ordinary edit while sealed")
    }

    func testMaskedLayoutReconstructionUsesLiveSelectionWhenSavingSealedWindow() throws {
        var (workspace, bytes, space, _, second) = try encryptedSelectionFixture()
        var childWorkspace = workspace
        childWorkspace.spaces[1].selectedTabID = second
        let saved = RegularWindowState(id: UUID(), placement: nil, workspace: childWorkspace)
        workspace.regularWindowStates = [saved]
        let session = BrowserSession<UUID>(workspace: workspace)
        let child = session.openWindow(restoring: saved)
        session.updateWorkspace(try workspace.sealingSpaces([space]), in: session.primaryWindowID)
        let placement = WindowPlacement(x: 20, y: 30, width: 940, height: 720)
        var layout = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        let masked = try XCTUnwrap(session.snapshot(in: child))
        layout.regularWindowStates = [RegularWindowState(id: saved.id, placement: placement, workspace: masked)]
        XCTAssertNil(layout.regularWindowStates?.first?.selections[space])
        var persisted: Data?
        XCTAssertTrue(
            try session.updateWorkspace(
                layout, in: session.primaryWindowID, refreshingSavedWindows: [saved.id: child],
                persist: { persisted = try WorkspaceSnapshot.encode($0, includeSessionHistory: true) }))
        let loaded = try WorkspaceSnapshot.decode(XCTUnwrap(persisted)).workspace
        let record = try XCTUnwrap(loaded.regularWindowStates?.first)
        XCTAssertEqual(record.id, saved.id)
        XCTAssertEqual(record.placement, placement)
        XCTAssertEqual(record.selections[space], second)
        let restarted = BrowserSession<UUID>(workspace: loaded)
        let restoredChild = restarted.openWindow(restoring: record)
        let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
        restarted.updateWorkspace(try payload.restoring(in: loaded), in: restarted.primaryWindowID)
        XCTAssertEqual(restarted.snapshot(in: restoredChild)?.spaces[1].selectedTabID, second)
    }

    func testColdSealedPrimaryKeepsPayloadSelectionWhenAnotherWindowPersistsFirstUnlock() throws {
        for blankRestorer in [false, true] {
            var (workspace, bytes, space, first, second) = try encryptedSelectionFixture()
            var childWorkspace = workspace
            childWorkspace.spaces[1].selectedTabID = second
            let saved = RegularWindowState(id: UUID(), placement: nil, workspace: childWorkspace)
            let blank = RegularWindowState(id: UUID(), placement: nil, workspace: workspace, keepSelection: false)
            workspace.regularWindowStates = [saved, blank]
            let sealedBytes = try WorkspaceSnapshot.encode(
                workspace.sealingSpaces([space]), includeSessionHistory: true)
            let sealed = try WorkspaceSnapshot.decode(sealedBytes).workspace
            let session = BrowserSession<UUID>(workspace: sealed)
            let child = session.openWindow(restoring: try XCTUnwrap(sealed.regularWindowStates?.first))
            let blankChild = session.openWindow(restoring: try XCTUnwrap(sealed.regularWindowStates?.last))
            let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
            var committed: Workspace?
            XCTAssertTrue(
                try session.updateWorkspace(
                    payload.restoring(in: sealed), in: blankRestorer ? blankChild : child,
                    refreshingSavedWindows: [saved.id: child, blank.id: blankChild],
                    persist: { committed = $0 }))
            XCTAssertEqual(session.snapshot(in: session.primaryWindowID)?.spaces[1].selectedTabID, first)
            XCTAssertEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, second)
            XCTAssertNil(session.snapshot(in: blankChild)?.spaces[1].selectedTabID)
            XCTAssertEqual(committed?.spaces[1].selectedTabID, first)
            XCTAssertEqual(committed?.regularWindowStates?.first?.selections[space], second)
            XCTAssertNil(committed?.regularWindowStates?.last?.selections[space])
        }
    }

    func testSealedSelectionIsNotCarriedIntoAnotherEnrollmentOrProfile() throws {
        for replaceProfile in [false, true] {
            let (workspace, _, space, first, second) = try encryptedSelectionFixture()
            let session = BrowserSession<UUID>(workspace: workspace)
            var childWorkspace = workspace
            childWorkspace.spaces[1].selectedTabID = second
            let child = session.openWindow(selection: childWorkspace)
            session.updateWorkspace(try workspace.sealingSpaces([space]), in: session.primaryWindowID)
            var replacement = workspace
            if replaceProfile {
                let profile = AvenProfile(name: "Replacement encrypted profile")
                replacement.profiles.append(profile)
                replacement.spaces[1].profileID = profile.id
            } else {
                replacement.spaces[1].protection = SpaceProtectionSettings(method: .password, storageVersion: 1)
            }
            let bytes = try JSONEncoder().encode(ProtectedSpacePayload(workspace: replacement, space: space))
            session.updateWorkspace(try replacement.sealingSpaces([space]), in: session.primaryWindowID)
            let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
            session.updateWorkspace(
                try payload.restoring(in: XCTUnwrap(session.snapshot(in: session.primaryWindowID))),
                in: session.primaryWindowID)
            XCTAssertEqual(session.snapshot(in: session.primaryWindowID)?.spaces[1].selectedTabID, first)
            XCTAssertNil(session.snapshot(in: child)?.spaces[1].selectedTabID)
            XCTAssertNotEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, second)
        }
    }

    func testClosedSavedSelectionCannotSurviveASealedIdentityChangeAndRestart() throws {
        for persistTransition in [false, true] {
            for replaceProfile in [false, true] {
                var (workspace, _, space, first, second) = try encryptedSelectionFixture()
                let ordinary = AvenTab(url: try XCTUnwrap(URL(string: "https://ordinary.example.test/selected")))
                workspace.spaces[0].tabs = [ordinary]
                workspace.spaces[0].selectedTabID = ordinary.id
                var childWorkspace = workspace
                childWorkspace.spaces[1].selectedTabID = second
                let closed = RegularWindowState(id: UUID(), placement: nil, workspace: childWorkspace)
                workspace.regularWindowStates = [closed]
                let session = BrowserSession<UUID>(workspace: workspace)
                session.updateWorkspace(try workspace.sealingSpaces([space]), in: session.primaryWindowID)
                var replacement = workspace
                if replaceProfile {
                    let profile = AvenProfile(name: "Replacement encrypted profile")
                    replacement.profiles.append(profile)
                    replacement.spaces[1].profileID = profile.id
                } else {
                    replacement.spaces[1].protection = SpaceProtectionSettings(method: .password, storageVersion: 1)
                }
                let bytes = try JSONEncoder().encode(ProtectedSpacePayload(workspace: replacement, space: space))
                let sealed = try replacement.sealingSpaces([space])
                var persisted: Data?
                if persistTransition {
                    XCTAssertTrue(
                        try session.updateWorkspace(sealed, in: session.primaryWindowID) {
                            persisted = try WorkspaceSnapshot.encode($0, includeSessionHistory: true)
                        })
                } else {
                    session.updateWorkspace(sealed, in: session.primaryWindowID)
                    var edited = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
                    edited.spaces[0].name = "Ordinary edit after identity change"
                    XCTAssertTrue(
                        try session.updateWorkspace(edited, in: session.primaryWindowID) {
                            persisted = try WorkspaceSnapshot.encode($0, includeSessionHistory: true)
                        })
                }
                let loaded = try WorkspaceSnapshot.decode(XCTUnwrap(persisted)).workspace
                let record = try XCTUnwrap(loaded.regularWindowStates?.first)
                XCTAssertNil(record.selections[space])
                XCTAssertEqual(record.selections[workspace.spaces[0].id], ordinary.id)
                let restarted = BrowserSession<UUID>(workspace: loaded)
                let child = restarted.openWindow(restoring: record)
                let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: bytes)
                restarted.updateWorkspace(try payload.restoring(in: loaded), in: restarted.primaryWindowID)
                XCTAssertEqual(restarted.snapshot(in: restarted.primaryWindowID)?.spaces[1].selectedTabID, first)
                XCTAssertNil(restarted.snapshot(in: child)?.spaces[1].selectedTabID)
                XCTAssertEqual(restarted.snapshot(in: child)?.spaces[0].selectedTabID, ordinary.id)
            }
        }
    }

    func testWindowHostPrefersFocusedEligibleWindowAndFallsBackToVisibleOwner() {
        let tab = UUID()
        let browsing = WindowPageVisibility(tabs: [tab], preview: nil, reader: nil, browsing: true)
        let reading = WindowPageVisibility(tabs: [tab], preview: nil, reader: tab, browsing: true)
        XCTAssertTrue(browsing.displays(tab))
        XCTAssertFalse(reading.displays(tab))
        XCTAssertEqual(
            WindowPageRouting.displayHost(
                focused: 2, focusedDisplaysPage: browsing.displays(tab), visibleHosts: [1, 2]),
            2)
        XCTAssertEqual(
            WindowPageRouting.displayHost(focused: 2, focusedDisplaysPage: reading.displays(tab), visibleHosts: [1]),
            1)
        XCTAssertEqual(WindowPageRouting.eventHost(display: nil, focused: 2, primary: 1), 2)
    }

    func testLateCreationCannotConsumeAReplacementRequest() throws {
        var workspace = Workspace()
        var requests = PageCreationRequests()
        let profile = workspace.profiles[0].id
        let original = URL(string: "https://example.test/original")!
        let replacement = URL(string: "https://example.test/replacement")!
        let tab = workspace.appendNavigationTab(original, profileID: nil, inSpace: 0)
        let first = try XCTUnwrap(requests.begin(tab: tab, profile: profile))
        let newTab = try XCTUnwrap(
            workspace.replaceNavigationTab(tab, url: replacement, profile: profile, webLink: true, visitedAt: Date()))
        let second = try XCTUnwrap(requests.begin(tab: newTab.id, profile: profile))
        XCTAssertEqual(requests.finish(first, visible: false), .install)
        XCTAssertNil(workspace.createdPage(for: first.tab, isPrivate: false))
        XCTAssertEqual(requests.finish(first, visible: true), .obsolete)
        XCTAssertTrue(requests.contains(second.tab))
        XCTAssertEqual(requests.finish(second, visible: true), .install)
        XCTAssertEqual(workspace.createdPage(for: second.tab, isPrivate: false)?.tab.url, replacement)
    }

    func testBatchUnloadVetoLeavesSharedAndMirroredSelectionsIntact() {
        var workspace = Workspace()
        let source = URL(string: "https://example.test")!
        let first = workspace.appendNavigationTab(source, profileID: nil, inSpace: 0)
        let second = workspace.appendNavigationTab(source, profileID: nil, inSpace: 0)
        _ = workspace.selectTab(second, visitedAt: Date())
        let mirror = RegularWindowSelection(workspace: workspace)
        _ = workspace.selectTab(first, visitedAt: Date())
        let original = workspace
        var preflight = ClosePreflight(pageCount: 2)
        XCTAssertEqual(preflight.next, .confirm(0))
        XCTAssertTrue(preflight.receive(true, at: 0))
        XCTAssertFalse(preflight.receive(true, at: 0))
        XCTAssertTrue(preflight.receive(false, at: 1))
        if preflight.next == .finished(true) {
            for tab in workspace.spaces[0].tabs { _ = workspace.finishClosing(tab, selectNext: true) }
        }
        XCTAssertEqual(preflight.next, .finished(false))
        XCTAssertEqual(workspace, original)
        XCTAssertEqual(mirror.applying(to: workspace).spaces[0].selectedTabID, second)
    }

    func testGlanceDestinationKeepsTheCallersSiteEligibilityAndProtectedProfile() {
        let own = UUID(), site = UUID()
        var space = AvenSpace(name: "Work", profileID: own)
        let unbound = AuxiliaryBrowsing.destination(in: space, websiteProfile: nil)
        XCTAssertEqual(unbound.profile, own)
        XCTAssertNil(unbound.binding)
        let bound = AuxiliaryBrowsing.destination(in: space, websiteProfile: site)
        XCTAssertEqual(bound.profile, site)
        XCTAssertEqual(bound.binding, site)
        space.protection = .init(method: .password)
        let protected = AuxiliaryBrowsing.destination(in: space, websiteProfile: site)
        XCTAssertEqual(protected.profile, own)
        XCTAssertNil(protected.binding)
    }

    func testAuxiliaryAdoptionPreservesIdentityAndRejectsAnObsoleteProfile() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let address = URL(string: "https://example.test/preview")!
        let record = GlanceRecord(url: address, title: "Preview", profileID: profile)
        XCTAssertTrue(workspace.saveGlance(record))
        let previous = workspace
        XCTAssertFalse(
            workspace.adoptAuxiliaryTab(
                record.id, url: address, title: record.title, profile: UUID(), inSpace: workspace.selectedSpaceID,
                isPrivate: false, visitedAt: Date()))
        XCTAssertEqual(workspace, previous)
        XCTAssertTrue(
            workspace.adoptAuxiliaryTab(
                record.id, url: address, title: record.title, profile: profile, inSpace: workspace.selectedSpaceID,
                isPrivate: false, visitedAt: Date()))
        XCTAssertEqual(workspace.spaces[0].tabs.first?.id, record.id)
        XCTAssertEqual(workspace.glances, [])
        XCTAssertFalse(
            HoverPreviewTarget.canFollowRedirect(
                assignedProfile: UUID(), requestedProfile: profile, canReopen: true))
        try workspace.validate()
    }

    func testReaderResultsRequireTheOriginalRequestPageAndURL() throws {
        let first = URL(string: "https://example.test/first")!
        let second = URL(string: "https://example.test/second")!
        let source = try XCTUnwrap(ReaderSource(page: 1, url: first, loading: false, browsing: true))
        let request = ReaderRequest(source: source)
        XCTAssertTrue(request.matches(request, source: source))
        XCTAssertFalse(request.matches(ReaderRequest(source: source), source: source))
        XCTAssertFalse(
            request.matches(request, source: ReaderSource(page: 2, url: first, loading: false, browsing: true)))
        XCTAssertFalse(
            request.matches(request, source: ReaderSource(page: 1, url: second, loading: false, browsing: true)))
        XCTAssertNil(ReaderSource(page: 1, url: first, loading: true, browsing: true))
    }

    private func profileChangeFixture() throws -> (Workspace, UUID, UUID, UUID, UUID) {
        var workspace = Workspace()
        let first = workspace.appendNavigationTab(URL(string: "https://example.test/one")!, profileID: nil, inSpace: 0)
        let second = workspace.appendNavigationTab(URL(string: "https://example.test/two")!, profileID: nil, inSpace: 0)
        let explicit = workspace.appendNavigationTab(
            URL(string: "https://example.test/explicit")!, profileID: workspace.profiles[0].id, inSpace: 0)
        let profile = try XCTUnwrap(workspace.addProfile(name: "Work", icon: nil, isPrivate: false))
        workspace.spaces[0].selectedTabID = first
        return (workspace, first, second, explicit, profile.id)
    }

    func testSpaceProfileBatchReplacesAllLiveAndSavedSelectionsInOneSave() throws {
        var (workspace, first, second, explicit, profile) = try profileChangeFixture()
        var childSelection = workspace
        childSelection.spaces[0].selectedTabID = second
        let liveSaved = UUID(), closedSaved = UUID()
        workspace.regularWindowStates = [
            RegularWindowState(id: liveSaved, placement: nil, workspace: childSelection),
            RegularWindowState(id: closedSaved, placement: nil, workspace: workspace),
        ]
        let session = BrowserSession<UUID>(workspace: workspace)
        let child = session.openWindow(selection: childSelection)
        var changed = workspace
        let replacements = changed.changeSpaceProfile(at: 0, to: profile)
        let mapping = Dictionary(uniqueKeysWithValues: replacements)
        var saves: [Workspace] = []
        XCTAssertTrue(
            try session.updateWorkspace(
                changed, in: session.primaryWindowID, replacingOutsideTabs: replacements,
                refreshingSavedWindows: [liveSaved: child], persist: { saves.append($0) }))
        XCTAssertEqual(saves.count, 1)
        let primary = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        let sibling = try XCTUnwrap(session.snapshot(in: child))
        XCTAssertEqual(primary.spaces[0].selectedTabID, mapping[first])
        XCTAssertEqual(sibling.spaces[0].selectedTabID, mapping[second])
        XCTAssertEqual(primary.spaces[0].tabs.first(where: { $0.id == explicit })?.profileID, workspace.profiles[0].id)
        XCTAssertNil(mapping[explicit])
        XCTAssertEqual(
            saves[0].regularWindowStates?.first(where: { $0.id == liveSaved })?.selections[workspace.selectedSpaceID],
            mapping[second])
        XCTAssertEqual(
            saves[0].regularWindowStates?.first(where: { $0.id == closedSaved })?.selections[workspace.selectedSpaceID],
            mapping[first])
    }

    func testSpaceProfileBatchRejectsStaleDuplicateIncompleteAndChangedTabMappingsBeforeSave() throws {
        let (workspace, first, _, _, profile) = try profileChangeFixture()
        let session = BrowserSession<UUID>(workspace: workspace)
        var changed = workspace
        let replacements = changed.changeSpaceProfile(at: 0, to: profile)
        var saves = 0
        let invalid = [
            replacements + [replacements[0]],
            [replacements[0], (replacements[1].0, replacements[0].1)],
            [(UUID(), replacements[0].1), replacements[1]],
            Array(replacements.prefix(1)),
            [(first, first), replacements[1]],
        ]
        for mapping in invalid {
            XCTAssertFalse(
                try session.updateWorkspace(
                    changed, in: session.primaryWindowID, replacingOutsideTabs: mapping, persist: { _ in saves += 1 }))
            XCTAssertEqual(session.snapshot(in: session.primaryWindowID), workspace)
        }
        changed.spaces[0].tabs[0].title = "Unrelated replacement"
        XCTAssertFalse(
            try session.updateWorkspace(
                changed, in: session.primaryWindowID, replacingOutsideTabs: replacements, persist: { _ in saves += 1 }))
        XCTAssertEqual(saves, 0)
    }

    func testSpaceProfileBatchRequiresExactDetachmentsAndPrunesSavedWindows() throws {
        for mixed in [false, true] {
            var (model, first, _, explicit, target) = try profileChangeFixture()
            if !mixed { model.spaces[0].tabs = [] }
            let space = model.selectedSpaceID
            let source = LiveFolderSource(service: .github)
            let folder = try XCTUnwrap(model.configureLiveFolder(source, inSpace: space))
            let url = try XCTUnwrap(URL(string: "https://github.com/example/project/pull/1"))
            XCTAssertTrue(
                model.refreshLiveFolder(
                    folder, inSpace: space, revision: source.revision,
                    items: [LiveFolderItem(key: "1", url: url, title: "Private")], openTabs: []))
            let managed = try XCTUnwrap(model.spaces[0].tabs.last?.id)
            model.spaces[0].selectedTabID = managed
            var record = RegularWindowState(id: UUID(), placement: nil, workspace: model)
            record.tabIDs = mixed ? [first, explicit, managed] : [managed]
            model.regularWindowStates = [record]
            let session = BrowserSession<UUID>(workspace: model)
            let child = session.openWindow(selection: model)
            var changed = model
            let replacements = changed.changeSpaceProfile(at: 0, to: target)
            for invalid: Set<UUID> in [[], [first], [managed, explicit]] {
                XCTAssertFalse(
                    try session.updateWorkspace(
                        changed, in: session.primaryWindowID, replacingOutsideTabs: replacements,
                        detachingLiveFolderTabs: invalid, persist: { _ in XCTFail("Invalid retirement") }))
            }
            XCTAssertEqual(session.snapshot(in: child), model)
            var saved: Workspace?
            XCTAssertTrue(
                try session.updateWorkspace(
                    changed, in: session.primaryWindowID, replacingOutsideTabs: replacements,
                    detachingLiveFolderTabs: [managed], persist: { saved = $0 }))
            let restored = try XCTUnwrap(saved?.regularWindowStates?.first)
            XCTAssertNil(restored.selections[space])
            let mapping = Dictionary(uniqueKeysWithValues: replacements)
            XCTAssertEqual(restored.tabIDs, mixed ? [try XCTUnwrap(mapping[first]), explicit] : [])
            XCTAssertNil(session.snapshot(in: child)?.spaces[0].selectedTabID)
        }
    }

    func testSpaceProfileBatchSaveRefusalOrUnloadVetoKeepsAllWindowsAndSavedState() throws {
        let (workspace, _, second, _, profile) = try profileChangeFixture()
        let session = BrowserSession<UUID>(workspace: workspace)
        var childSelection = workspace
        childSelection.spaces[0].selectedTabID = second
        let child = session.openWindow(selection: childSelection)
        var changed = workspace
        let replacements = changed.changeSpaceProfile(at: 0, to: profile)
        enum Refused: Error { case save }
        var publications = 0
        session.observeWorkspace(in: child) { _ in publications += 1 }
        XCTAssertThrowsError(
            try session.updateWorkspace(
                changed, in: session.primaryWindowID, replacingOutsideTabs: replacements,
                persist: { _ in throw Refused.save }))
        XCTAssertEqual(session.snapshot(in: session.primaryWindowID), workspace)
        XCTAssertEqual(session.snapshot(in: child), childSelection)
        XCTAssertEqual(publications, 0)
        var preflight = ClosePreflight(pageCount: replacements.count)
        XCTAssertTrue(preflight.receive(false, at: 0))
        var saves = 0
        if preflight.next == .finished(true) {
            _ = try session.updateWorkspace(
                changed, in: session.primaryWindowID, replacingOutsideTabs: replacements, persist: { _ in saves += 1 })
        }
        XCTAssertEqual(preflight.next, .finished(false))
        XCTAssertEqual(saves, 0)
        XCTAssertEqual(session.snapshot(in: session.primaryWindowID), workspace)
        XCTAssertEqual(session.snapshot(in: child), childSelection)
    }

    func testRecentTabsKeepsSnapshotAndRejectsDisappearedOrUnlistedChoices() {
        var workspace = Workspace()
        let url = URL(string: "https://example.test")!
        let first = AvenTab(url: url)
        var second = AvenTab(url: url)
        let third = AvenTab(url: url)
        let fourth = AvenTab(url: url)
        second.lastVisitedAt = Date()
        workspace.spaces[0].tabs = [first, second, third]
        var another = AvenSpace(name: "Another", profileID: workspace.profiles[0].id)
        another.tabs = [fourth]
        workspace.spaces.append(another)

        var snapshot = RecentTabs()
        snapshot.advance(in: workspace, selected: first.id, backward: false)
        XCTAssertEqual(snapshot.ids, [first.id, second.id, third.id, fourth.id])
        XCTAssertEqual(snapshot.choice(nil, in: workspace), second.id)
        let newlyOpened = AvenTab(url: url)
        workspace.spaces[0].tabs.append(newlyOpened)
        workspace.spaces[0].tabs.removeFirst()
        snapshot.discardMissing(in: workspace)
        XCTAssertEqual(snapshot.choice(nil, in: workspace), second.id)
        XCTAssertNil(snapshot.choice(first.id, in: workspace))
        XCTAssertNil(snapshot.choice(newlyOpened.id, in: workspace))
        snapshot.advance(in: workspace, selected: second.id, backward: true)
        XCTAssertEqual(snapshot.choice(nil, in: workspace), fourth.id)
        workspace.spaces.removeLast()
        XCTAssertNil(snapshot.choice(fourth.id, in: workspace))
        snapshot.discardMissing(in: workspace)
        XCTAssertEqual(snapshot.choice(nil, in: workspace), third.id)
    }

    func testRegularWindowSelectionsShareRecencyAndKeepThePersistedPrimary() throws {
        var workspace = Workspace()
        let firstURL = try XCTUnwrap(URL(string: "https://example.test/first"))
        let secondURL = try XCTUnwrap(URL(string: "https://example.test/second"))
        let splitURL = try XCTUnwrap(URL(string: "https://example.test/split"))
        let first = workspace.appendNavigationTab(firstURL, profileID: nil, inSpace: 0)
        let second = workspace.appendNavigationTab(secondURL, profileID: nil, inSpace: 0)
        let companion = workspace.appendNavigationTab(splitURL, profileID: nil, inSpace: 0)
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [first, companion], layout: .sideBySide, anchor: first)
        ]
        let other = AvenSpace(name: "Studio", profileID: workspace.profiles[0].id)
        workspace.spaces.append(other)

        var primary = RegularWindowSelection(workspace: workspace)
        var secondary = RegularWindowSelection(workspace: workspace, keepSelection: false)
        let primaryVisit = Date(timeIntervalSince1970: 100)
        let secondaryVisit = Date(timeIntervalSince1970: 200)
        XCTAssertTrue(primary.selectTab(first, in: &workspace, visitedAt: primaryVisit))
        workspace = primary.applying(to: workspace)
        XCTAssertTrue(secondary.selectTab(second, in: &workspace, visitedAt: secondaryVisit))
        XCTAssertTrue(secondary.selectSpace(other.id, in: workspace))
        XCTAssertEqual(secondary.applying(to: workspace).selectedSpaceID, other.id)
        XCTAssertEqual(workspace.selectedSpaceID, primary.spaceID)
        XCTAssertTrue(secondary.selectSpace(workspace.spaces[0].id, in: workspace))
        XCTAssertFalse(secondary.selectSpace(UUID(), in: workspace))
        XCTAssertFalse(secondary.selectTab(UUID(), in: &workspace, visitedAt: secondaryVisit))

        XCTAssertEqual(primary.selectedTab(in: workspace.spaces[0]), first)
        XCTAssertEqual(secondary.selectedTab(in: workspace.spaces[0]), second)
        XCTAssertEqual(primary.applying(to: workspace).spaces[0].visibleTabIDs, [first, companion])
        XCTAssertEqual(secondary.applying(to: workspace).spaces[0].visibleTabIDs, [second])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, first)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try workspace.saveMobile(to: file, includeSessionHistory: false)
        let restored = try Workspace.loadMobile(from: file)
        XCTAssertEqual(restored.selectedSpaceID, primary.spaceID)
        XCTAssertEqual(restored.spaces[0].selectedTabID, first)
        XCTAssertEqual(restored.spaces[0].visibleTabIDs, [first, companion])
        XCTAssertEqual(restored.spaces[0].tabs.first { $0.id == first }?.lastVisitedAt, primaryVisit)
        XCTAssertEqual(restored.spaces[0].tabs.first { $0.id == second }?.lastVisitedAt, secondaryVisit)
    }

    func testExternalWindowDestinationFollowsRulesBeforeItsCurrentSpace() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let primary = workspace.selectedSpaceID
        let receiver = AvenSpace(name: "Receiver", profileID: profile)
        let destination = AvenSpace(name: "Destination", profileID: profile)
        workspace.spaces += [receiver, destination]
        let url = try XCTUnwrap(URL(string: "https://example.test/destination"))
        var preferences = BrowserPreferences()
        preferences.externalLinksInGlance = false
        workspace.preferences = preferences

        guard
            case .space(let scoped) = workspace.externalDestination(
                for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected the receiver Space") }
        XCTAssertEqual(scoped, receiver.id)
        guard case .space(let unscoped) = workspace.externalDestination(for: url, glanceChord: false)
        else { return XCTFail("Expected the original default Space") }
        XCTAssertEqual(unscoped, primary)

        preferences.defaultLinkSpaceID = destination.id
        workspace.preferences = preferences
        guard
            case .space(let configured) = workspace.externalDestination(
                for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected the configured default Space") }
        XCTAssertEqual(configured, destination.id)

        preferences.externalLinksInGlance = true
        workspace.preferences = preferences
        guard case .glance = workspace.externalDestination(for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected the user’s external Glance preference") }

        preferences.trafficRules = [TrafficRule(pattern: "/destination", spaceID: destination.id)]
        workspace.preferences = preferences
        guard
            case .space(let routed) = workspace.externalDestination(
                for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected a matching Traffic Control rule to take precedence") }
        XCTAssertEqual(routed, destination.id)
        XCTAssertEqual(workspace.selectedSpaceID, primary)
    }

    func testIndependentWindowReconcilesLiveSplitReplacementCloseAndMove() throws {
        var workspace = Workspace()
        let originalURL = try XCTUnwrap(URL(string: "https://example.test/original"))
        let replacementURL = try XCTUnwrap(URL(string: "https://example.test/replacement"))
        let profile = workspace.profiles[0].id
        let primary = workspace.appendNavigationTab(originalURL, profileID: nil, inSpace: 0)
        let selected = workspace.appendNavigationTab(originalURL, profileID: nil, inSpace: 0)
        let companion = workspace.appendNavigationTab(originalURL, profileID: nil, inSpace: 0)
        workspace.spaces[0].selectedTabID = primary
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [selected, companion], layout: .sideBySide, anchor: selected)
        ]
        let other = AvenSpace(name: "Studio", profileID: profile)
        workspace.spaces.append(other)
        var secondary = RegularWindowSelection(workspace: workspace, keepSelection: false)
        let now = Date()
        XCTAssertTrue(secondary.selectTab(selected, in: &workspace, visitedAt: now))
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [selected, companion])

        var previous = workspace
        let replacement = try XCTUnwrap(
            workspace.replaceNavigationTab(
                selected, url: replacementURL, profile: profile, webLink: false, visitedAt: now))
        secondary.reconcile(from: previous, in: workspace, replacing: [selected: replacement.id])
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.selectedTabID, replacement.id)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [replacement.id, companion])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, primary)

        previous = workspace
        XCTAssertNotNil(workspace.finishClosing(replacement, selectNext: true))
        secondary.reconcile(from: previous, in: workspace)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [companion])

        let request = TabTransfer(
            tabID: companion, destinationID: other.id, placement: .tabs, before: nil, activate: false)
        guard case .ready(let move) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
        else { return XCTFail("Expected the same-profile tab to move live") }
        previous = workspace
        workspace = try XCTUnwrap(move.applying(to: workspace, replacementID: companion, hasLivePage: true))
        secondary.reconcile(from: previous, in: workspace)
        XCTAssertEqual(secondary.spaceID, other.id)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.selectedTabID, companion)
        XCTAssertEqual(workspace.spaces[0].selectedTabID, primary)

        previous = workspace
        workspace.deleteSpace(at: 1)
        secondary.reconcile(from: previous, in: workspace)
        XCTAssertEqual(secondary.spaceID, workspace.selectedSpaceID)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, primary)
    }
}
