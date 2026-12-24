import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpaceTransactionTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, Workspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        workspace.spaces[0].tabs = [
            AvenTab(url: try XCTUnwrap(URL(string: "https://transactions.example.test/owned")), title: "Owned draft")
        ]
        workspace.spaces[0].selectedTabID = workspace.spaces[0].tabs[0].id
        workspace.spaces.append(AvenSpace(name: "Other Space", profileID: workspace.profiles[0].id))
        try JSONEncoder().encode(workspace).write(to: url)
        #if os(Windows)
            let owner = try DesktopWorkspace(path: url.path, supportsProtection: true, encrypted: true)
            try owner.enableWindowsCustosStorageV2()
        #else
            let owner = try DesktopWorkspace(path: url.path, supportsProtection: true)
        #endif
        try owner.enableProtection()
        try body(owner, workspace, url)
    }

    // Windows success needs a real SDK mount; these auth-only fixtures cannot admit one.
    #if !os(Windows)
        func testProtectionReservesFreshProfileOnlyAfterAuthenticatedCommit() throws {
            try withWorkspace { owner, original, _ in
                let space = original.spaces[0].id
                let rejected = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: space, name: "", method: .password)
                XCTAssertNotEqual(rejected.profile, original.spaces[0].profileID)
                XCTAssertFalse(owner.profileIsAccessible(rejected.profile))
                XCTAssertFalse(owner.profileIsAccessible(UUID()))
                XCTAssertEqual(owner.rawSnapshot, original)
                XCTAssertThrowsError(
                    try owner.finishSpaceChange(in: nil, token: rejected.token, authenticated: false, commit: true))
                XCTAssertNil(owner.spaceAuthentication)
                XCTAssertEqual(owner.rawSnapshot, original)
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: space, name: "", method: .password)
                _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
                let protected = try XCTUnwrap(owner.rawSnapshot?.spaces.first { $0.id == space })
                XCTAssertEqual(protected.profileID, plan.profile)
                XCTAssertEqual(protected.protection, plan.protection)
                XCTAssertNotEqual(protected.tabs[0].id, original.spaces[0].tabs[0].id)
                XCTAssertNil(protected.tabs[0].profileID)
                XCTAssertTrue(owner.profileIsAccessible(plan.profile))
                try owner.lockProtectedSpace(space)
                XCTAssertFalse(owner.profileIsAccessible(plan.profile))
                XCTAssertTrue(try XCTUnwrap(owner.snapshot).spaces[0].tabs.isEmpty)
            }
        }
    #endif

    #if !os(Windows)
        func testIndependentCreationSurvivesSourceRelockDuringOwnPrompt() throws {
            try withWorkspace { owner, original, _ in
                let source = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: original.spaces[0].id, name: "", method: .password)
                _ = try owner.finishSpaceChange(in: nil, token: source.token, authenticated: true, commit: true)
                let before = try XCTUnwrap(owner.rawSnapshot)
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .createPrivateSpace, space: nil, name: "Independent private",
                    method: .deviceOwner)
                XCTAssertFalse(owner.profileIsAccessible(plan.profile))
                try owner.lockProtectedSpace(nil, preserving: plan.token)
                XCTAssertFalse(owner.profileIsAccessible(source.profile))
                _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
                XCTAssertTrue(owner.profileIsAccessible(plan.profile))
                XCTAssertFalse(owner.profileIsAccessible(source.profile))
                XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, plan.space)
                XCTAssertEqual(owner.rawSnapshot?.spaces[0], before.spaces[0])
                XCTAssertEqual(owner.rawSnapshot?.profiles.count, before.profiles.count + 1)
            }
        }
    #endif

    func testCanceledEnrollmentCannotGrantOrAddDurableProfile() throws {
        try withWorkspace { owner, original, _ in
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .createPrivateSpace, space: nil, name: "Canceled private", method: .password)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: false)
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true))
            XCTAssertFalse(owner.profileIsAccessible(plan.profile))
            XCTAssertEqual(owner.rawSnapshot, original)
        }
    }

    func testFailedSaveConsumesEnrollmentWithoutChangingModelOrGrant() throws {
        try withWorkspace { owner, original, url in
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .protectSpace, space: original.spaces[0].id, name: "", method: .password)
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true))
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertNil(owner.spaceAuthentication)
            XCTAssertFalse(owner.profileIsAccessible(plan.profile))
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true))
        }
    }

    func testDeleteAndCancelPreserveOtherWindowSelection() throws {
        try withWorkspace { owner, original, _ in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 1, target: original.spaces[1].id.uuidString)
            let canceled = try owner.prepareSpaceChange(
                in: nil, operation: .deleteSpace, space: original.spaces[0].id, name: "", method: nil)
            XCTAssertEqual(canceled.retiring, original.spaces[0].tabs.map(\.id))
            _ = try owner.finishSpaceChange(in: nil, token: canceled.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot?.spaces, original.spaces)
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .deleteSpace, space: original.spaces[0].id, name: "", method: nil)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.spaces.count, 1)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original.spaces[1].id)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, original.spaces[1].id)
        }
    }

    #if !os(Windows)
        func testRemoveProtectionKeepsProfileAndTabsButRequiresFreshProof() throws {
            try withWorkspace { owner, original, _ in
                let space = original.spaces[0].id
                let protected = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: space, name: "", method: .password)
                _ = try owner.finishSpaceChange(in: nil, token: protected.token, authenticated: true, commit: true)
                let before = try XCTUnwrap(owner.rawSnapshot?.spaces[0])
                try owner.lockProtectedSpace(space)
                let rejected = try owner.prepareSpaceChange(
                    in: nil, operation: .removeProtection, space: space, name: "", method: nil)
                XCTAssertThrowsError(
                    try owner.finishSpaceChange(in: nil, token: rejected.token, authenticated: false, commit: true))
                XCTAssertEqual(owner.rawSnapshot?.spaces[0], before)
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .removeProtection, space: space, name: "", method: nil)
                _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
                XCTAssertEqual(owner.rawSnapshot?.spaces[0].profileID, before.profileID)
                XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs, before.tabs)
                XCTAssertNil(owner.rawSnapshot?.spaces[0].protection)
                XCTAssertTrue(owner.profileIsAccessible(before.profileID))
            }
        }
    #endif

    func testResetKeepsPinsInOneInactiveSpaceAndNeverArchives() throws {
        try withWorkspace { owner, original, file in
            let source = original.spaces[1].id
            let ordinary = AvenTab(url: original.spaces[0].tabs[0].url)
            let other = AvenTab(url: ordinary.url, pinned: true)
            var folder = AvenFolder(name: "Reading")
            folder.collapsed = true
            let profile = AvenProfile(name: "Mapped")
            func prepare() throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(in: nil, operation: .resetSpacePins, space: source, name: "", method: nil)
            }
            XCTAssertThrowsError(try prepare())
            let pins = try (0...3).map { index in
                var pin = AvenTab(url: ordinary.url, title: "Current \(index)", pinned: true)
                pin.pinnedURL = try XCTUnwrap(URL(string: "https://saved.example.test/\(index)"))
                pin.pinnedTitle = "Saved \(index)"
                if index == 0 { pin.essential = true }
                if index == 1 { pin.profileID = profile.id }
                if index == 3 { pin.folderID = folder.id }
                return pin
            }
            try owner.mutate {
                $0.profiles.append(profile)
                $0.spaces[0].tabs.append(other)
                $0.spaces[1].folders = [folder]
                $0.spaces[1].tabs = pins + [ordinary]
                $0.spaces[1].selectedTabID = ordinary.id
            }
            let before = try XCTUnwrap(owner.rawSnapshot)
            let cancelled = try prepare()
            XCTAssertEqual(cancelled.retiring, pins.map(\.id))
            XCTAssertEqual(owner.rawSnapshot, before)
            _ = try owner.finishSpaceChange(in: nil, token: cancelled.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, before)
            let stale = try prepare()
            try owner.mutate { $0.spaces[1].tabs[1].title = "Changed after confirmation" }
            let changed = owner.rawSnapshot
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: stale.token, authenticated: false, commit: true))
            XCTAssertEqual(owner.rawSnapshot, changed)
            let approved = try prepare()
            _ = try owner.finishSpaceChange(in: nil, token: approved.token, authenticated: false, commit: true)
            var expected = before
            for index in pins.indices {
                expected.spaces[1].tabs[index].title = "Saved \(index)"
                expected.spaces[1].tabs[index].url = try XCTUnwrap(pins[index].pinnedURL)
            }
            XCTAssertEqual(owner.rawSnapshot, expected)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)), expected)
        }
    }

    func testPinResetRechecksLiveConflictsAndDeselectsOnlyRetiredDocuments() throws {
        try withWorkspace { owner, original, _ in
            let space = original.spaces[0].id
            let ordinary = original.spaces[0].tabs[0]
            let pin = AvenTab(url: ordinary.url, pinned: true)
            try owner.mutate {
                $0.spaces[0].tabs.append(pin)
                $0.spaces[0].selectedTabID = pin.id
            }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.mutate(in: child.id) { $0.spaces[0].selectedTabID = ordinary.id }
            func prepare() throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: child.id, operation: .resetSpacePins, space: space, name: "", method: nil)
            }
            let stale = try prepare()
            let page = UUID()
            let token = try owner.beginTabClose(in: nil, tab: pin.id, page: page)
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: child.id, token: stale.token, authenticated: false, commit: true))
            XCTAssertThrowsError(try prepare())
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].selectedTabID, pin.id)
            try owner.finishTabClose(in: nil, tab: pin.id, page: page, token: token, allowed: false)
            let accepted = try prepare()
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: accepted.token, authenticated: false, commit: true))
            _ = try owner.finishSpaceChange(in: child.id, token: accepted.token, authenticated: false, commit: true)
            XCTAssertNil(owner.rawSnapshot?.spaces[0].selectedTabID)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID, ordinary.id)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.last, pin)
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: child.id, token: accepted.token, authenticated: false, commit: true))
        }
    }

    #if !os(Windows)
        func testPinResetRejectsLockedSpaceAndRelockDuringApproval() throws {
            try withWorkspace { owner, original, _ in
                let space = original.spaces[0].id
                try owner.mutate { $0.spaces[0].tabs[0].pinned = true }
                let protect = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: space, name: "", method: .password)
                _ = try owner.finishSpaceChange(in: nil, token: protect.token, authenticated: true, commit: true)
                let before = owner.rawSnapshot
                let attempt = try owner.prepareSpaceChange(
                    in: nil, operation: .resetSpacePins, space: space, name: "", method: nil)
                try owner.lockProtectedSpace(space)
                XCTAssertThrowsError(
                    try owner.finishSpaceChange(in: nil, token: attempt.token, authenticated: false, commit: true))
                XCTAssertThrowsError(
                    try owner.prepareSpaceChange(
                        in: nil, operation: .resetSpacePins, space: space, name: "", method: nil))
                XCTAssertEqual(owner.rawSnapshot, before)
            }
        }
    #endif

    func testSelectionCloseIsAtomicAndKeepsOnlyLoadedPins() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let tab = source.tabs[0]
            var pin = AvenTab(url: tab.url)
            pin.pinned = true
            pin.pinnedURL = try XCTUnwrap(URL(string: "https://home.example.test"))
            var unloaded = AvenTab(url: tab.url)
            unloaded.pinned = true
            unloaded.pinnedURL = tab.url
            let survivor = AvenTab(url: tab.url)
            try owner.mutate { $0.spaces[0].tabs += [survivor, pin, unloaded] }
            let before = owner.rawSnapshot
            func close(_ text: String) throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: nil, operation: .closeSelection, space: source.id, name: text, method: nil)
            }
            XCTAssertThrowsError(try close("\(tab.id),\(tab.id)"))
            XCTAssertThrowsError(try close("\(tab.id),\(UUID())"))
            XCTAssertThrowsError(try close("-\(tab.id)"))
            let members = "\(tab.id),\(pin.id),-\(unloaded.id)"
            let cancelled = try close(members)
            XCTAssertEqual(Set(cancelled.retiring), [tab.id, pin.id, unloaded.id])
            _ = try owner.finishSpaceChange(in: nil, token: cancelled.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, before)
            let plan = try close(members)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            let result = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(result.spaces[0].selectedTabID, survivor.id)
            XCTAssertEqual(result.spaces[0].tabs.map(\.id), [survivor.id, pin.id])
            XCTAssertEqual(result.spaces[0].tabs.last?.url, pin.pinnedURL)
            XCTAssertEqual(result.archivedTabs?.count, 2)
        }
    }

    func testSelectionMoveBetweenProfilesRetiresOnlyInheritedIdentities() throws {
        try withWorkspace { owner, original, _ in
            let first = original.spaces[0].tabs[0]
            let other = AvenTab(url: first.url)
            let profile = AvenProfile(name: "Second")
            try owner.mutate { workspace in
                workspace.profiles.append(profile)
                workspace.spaces[0].tabs.append(other)
                workspace.spaces[1].profileID = profile.id
            }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .moveSelection, space: original.spaces[0].id,
                name: "\(other.id),\(first.id)", method: nil, target: original.spaces[1].id, placement: .tabs)
            XCTAssertEqual(plan.retiring, [first.id, other.id])
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            let result = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertTrue(result.spaces[0].tabs.isEmpty)
            XCTAssertEqual(result.spaces[1].tabs.map(\.id), plan.replacements.map(\.next))
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, original.spaces[0].id)
            XCTAssertNil(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID)
        }
    }

    func testSelectionMovePreservesDocumentBoundTabsOrRejectsTheWholeSet() throws {
        try withWorkspace { _, original, _ in
            for address in ["file:///C:/fixture.html", "chrome://settings/"] {
                var workspace = original
                let local = AvenTab(url: try XCTUnwrap(URL(string: address)))
                workspace.spaces[0].tabs.append(local)
                let source = workspace.spaces[0]
                let web = source.tabs[0]
                let batch = try DesktopSidebarBatch("\(local.id),\(web.id)", in: source)
                for placement in [TabPlacement.pins, .essentials] {
                    XCTAssertThrowsError(try batch.move(in: workspace, to: source, placement: placement, before: nil))
                }
                let target = workspace.spaces[1]
                let plan = try batch.move(in: workspace, to: target, placement: .tabs, before: nil)
                XCTAssertTrue(plan.replacements.isEmpty)
                XCTAssertEqual(plan.workspace.spaces[1].tabs.map(\.id), [web.id, local.id])
                XCTAssertEqual(plan.workspace.spaces[1].tabs.last?.url, local.url)

                let second = AvenProfile(name: "Other profile")
                workspace.profiles.append(second)
                workspace.spaces[1].profileID = second.id
                XCTAssertThrowsError(
                    try batch.move(in: workspace, to: workspace.spaces[1], placement: .tabs, before: nil))
            }
        }
    }

    func testSelectionMovesInVisualOrderAndRejectsStaleCommit() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let tab = source.tabs[0]
            let other = AvenTab(url: tab.url)
            try owner.mutate { $0.spaces[0].tabs.append(other) }
            let ids = "\(other.id),\(tab.id)"
            func prepare(_ space: UUID, _ placement: TabPlacement) throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: nil, operation: .moveSelection, space: source.id, name: ids, method: nil,
                    target: space, placement: placement)
            }
            XCTAssertThrowsError(try prepare(UUID(), .tabs))
            let draft = try prepare(source.id, .pins)
            try owner.mutate { $0.spaces[0].name = "Changed" }
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: draft.token, authenticated: false, commit: true))
            XCTAssertTrue(owner.rawSnapshot?.spaces[0].tabs.allSatisfy { !$0.pinned } == true)
            let plan = try prepare(original.spaces[1].id, .tabs)
            XCTAssertTrue(plan.retiring.isEmpty)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.map(\.id), [tab.id, other.id])
            XCTAssertTrue(owner.rawSnapshot?.spaces[0].tabs.isEmpty == true)
        }
    }

    func testReturningSelectionToSameSpaceDoesNotReselectItInAnotherWindow() throws {
        try withWorkspace { owner, original, _ in
            let first = original.spaces[0], second = original.spaces[1]
            let selected = first.tabs[0]
            let other = AvenTab(url: selected.url), survivor = AvenTab(url: selected.url)
            try owner.mutate { $0.spaces[0].tabs += [other, survivor] }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.mutate(in: child.id) { $0.spaces[0].selectedTabID = survivor.id }
            for (source, target) in [(first.id, second.id), (second.id, first.id)] {
                try owner.mutate(in: child.id) { $0.selectedSpaceID = source }
                let draft = try owner.prepareSpaceChange(
                    in: child.id, operation: .moveSelection, space: source,
                    name: "\(selected.id),\(other.id)", method: nil, target: target, placement: .tabs)
                _ = try owner.finishSpaceChange(in: child.id, token: draft.token, authenticated: false, commit: true)
                XCTAssertNil(owner.rawSnapshot?.spaces[0].selectedTabID)
                XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID, survivor.id)
            }
        }
    }

    func testChildCloseClearsMirroredLivePinsAndRejectsWrongOwnerAndReplay() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let survivor = source.tabs[0]
            var pin = AvenTab(url: survivor.url)
            pin.pinned = true
            pin.pinnedURL = survivor.url
            let other = AvenTab(url: survivor.url)
            try owner.mutate {
                $0.spaces[0].tabs += [pin, other]
                $0.spaces[0].selectedTabID = pin.id
            }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.mutate(in: child.id) { $0.spaces[0].selectedTabID = other.id }
            let draft = try owner.prepareSpaceChange(
                in: child.id, operation: .closeSelection, space: source.id, name: "\(other.id),\(pin.id)", method: nil)
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: draft.token, authenticated: false, commit: true))
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].selectedTabID, pin.id)
            _ = try owner.finishSpaceChange(in: child.id, token: draft.token, authenticated: false, commit: true)
            XCTAssertNil(owner.rawSnapshot?.spaces[0].selectedTabID)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID, survivor.id)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.map(\.id), [survivor.id, pin.id])
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: child.id, token: draft.token, authenticated: false, commit: true))
        }
    }

    func testInactiveManagerSplitCloseChecksEveryMemberAtCommit() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[1].id
            let first = AvenTab(url: original.spaces[0].tabs[0].url)
            let last = AvenTab(url: first.url)
            try owner.mutate {
                $0.spaces[1].tabs = [first, last]
                $0.spaces[1].selectedTabID = first.id
                $0.spaces[1].setSplit([first.id, last.id], layout: .sideBySide)
            }
            let before = owner.rawSnapshot
            func prepare() throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: nil, operation: .closeSelection, space: source, name: "\(last.id),\(first.id)", method: nil)
            }
            let veto = try prepare()
            _ = try owner.finishSpaceChange(in: nil, token: veto.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, before)
            let stale = try prepare()
            let page = UUID()
            let token = try owner.beginTabClose(in: nil, tab: last.id, page: page)
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: stale.token, authenticated: false, commit: true))
            XCTAssertThrowsError(try prepare())
            try owner.finishTabClose(in: nil, tab: last.id, page: page, token: token, allowed: false)
            XCTAssertEqual(owner.rawSnapshot, before)
            let draft = try prepare()
            XCTAssertEqual(draft.retiring, [first.id, last.id])
            _ = try owner.finishSpaceChange(in: nil, token: draft.token, authenticated: false, commit: true)
            let after = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(after.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(after.spaces[0], original.spaces[0])
            XCTAssertTrue(after.spaces[1].tabs.isEmpty)
            XCTAssertTrue(after.spaces[1].splits.isEmpty)
            XCTAssertEqual(after.archivedTabs?.count, 2)
        }
    }

    func testChildSelectionMoveUsesChildSpaceAndPreservesPrimarySelection() throws {
        try withWorkspace { owner, original, _ in
            let destination = original.spaces[1].id
            let first = AvenTab(url: original.spaces[0].tabs[0].url)
            let second = AvenTab(url: first.url)
            let folder = AvenFolder(name: "Reading")
            try owner.mutate {
                $0.spaces[1].tabs = [first, second]
                $0.spaces[1].folders = [folder]
            }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.mutate(in: child.id) {
                $0.selectedSpaceID = destination
                $0.spaces[1].selectedTabID = second.id
            }
            func prepare(in window: UUID?, before: UUID?) throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: window, operation: .moveSelection, space: destination, name: "\(second.id),\(first.id)",
                    method: nil, target: destination, placement: .pins, before: before)
            }
            XCTAssertThrowsError(try prepare(in: nil, before: folder.id))
            XCTAssertThrowsError(try prepare(in: child.id, before: second.id))
            XCTAssertThrowsError(try prepare(in: child.id, before: UUID()))
            let plan = try prepare(in: child.id, before: folder.id)
            XCTAssertTrue(plan.retiring.isEmpty)
            _ = try owner.finishSpaceChange(in: child.id, token: plan.token, authenticated: false, commit: true)
            let after = try XCTUnwrap(owner.regularWindowSnapshot(child.id))
            XCTAssertEqual(after.selectedSpaceID, destination)
            XCTAssertEqual(after.spaces[1].selectedTabID, second.id)
            XCTAssertEqual(after.spaces[1].pinnedItems, [.tab(first.id), .tab(second.id), .folder(folder.id)])
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0], original.spaces[0])
        }
    }

    func testSidebarMoveFollowsOnlyTheChosenPaneInItsWindow() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let target = original.spaces[1].id
            let tab = source.tabs[0].id
            let sibling = AvenTab(url: try XCTUnwrap(URL(string: "https://transactions.example.test/sibling")))
            try owner.mutate { workspace in
                workspace.spaces[0].tabs.append(sibling)
                workspace.spaces[0].setSplit([tab, sibling.id], layout: .sideBySide)
            }
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let before = owner.rawSnapshot
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .moveToSpace, space: source.id, name: "", method: nil,
                target: target, moving: tab)
            XCTAssertTrue(plan.retiring.isEmpty)
            XCTAssertEqual(owner.rawSnapshot, before)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            let after = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(after.selectedSpaceID, target)
            XCTAssertEqual(after.spaces[1].selectedTabID, tab)
            XCTAssertEqual(after.spaces[0].tabs.map(\.id), [sibling.id])
            XCTAssertNil(after.spaces[0].split(containing: sibling.id))
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, source.id)
        }
    }

    func testTransferPreviewUsesBothUnderlyingSplitEssentialsAndKeepsPendingCommit() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let target = original.spaces[1].id
            let anchor = source.tabs[0]
            var child = AvenTab(url: anchor.url, pinned: true)
            child.essential = true
            let other = AvenTab(url: anchor.url)
            try owner.mutate { workspace in
                workspace.spaces[0].tabs[0].pinned = true
                workspace.spaces[0].tabs[0].essential = true
                workspace.spaces[0].tabs += [child, other]
                workspace.spaces[0].setSplit([anchor.id, child.id], layout: .sideBySide)
                workspace.spaces[1].tabs = (0..<AvenSpace.essentialsLimit).map { _ in
                    var item = AvenTab(url: anchor.url, pinned: true)
                    item.essential = true
                    return item
                }
            }
            let before = owner.rawSnapshot
            let pending = try owner.prepareSpaceChange(
                in: nil, operation: .moveToSpace, space: source.id, name: "", method: nil, target: target,
                moving: other.id)
            for id in [anchor.id, child.id] {
                for operation in [DesktopSpaceChangeOperation.checkTransfer, .moveToSpace, .transfer] {
                    XCTAssertThrowsError(
                        try owner.prepareSpaceChange(
                            in: nil, operation: operation, space: source.id, name: "", method: nil,
                            target: target, moving: id))
                }
            }
            let preview = try owner.prepareSpaceChange(
                in: nil, operation: .checkTransfer, space: source.id, name: "", method: nil, target: target,
                moving: other.id)
            XCTAssertEqual(preview.token, 0)
            XCTAssertEqual(before, owner.rawSnapshot)
            _ = try owner.finishSpaceChange(in: nil, token: pending.token, authenticated: false, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].selectedTabID, other.id)
        }
    }

    func testTransferPreviewChecksProfileAndProtectedBoundaries() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let target = original.spaces[1].id
            let profile = AvenProfile(name: "Other profile")
            let other = AvenSpace(name: "Elsewhere", profileID: profile.id)
            let local = try ["file:///C:/fixture.html", "chrome://settings/"].map {
                AvenTab(url: try XCTUnwrap(URL(string: $0)))
            }
            try owner.mutate { workspace in
                workspace.spaces[0].tabs += local
                workspace.profiles.append(profile)
                workspace.spaces.append(other)
            }
            func check(_ id: UUID, _ destination: UUID, _ placement: TabPlacement? = nil) throws {
                _ = try owner.prepareSpaceChange(
                    in: nil, operation: .checkTransfer, space: source.id, name: "", method: nil,
                    target: destination, moving: id, placement: placement)
            }
            for item in local {
                XCTAssertNoThrow(try check(item.id, target))
                XCTAssertThrowsError(try check(item.id, other.id))
                XCTAssertThrowsError(try check(item.id, other.id, .tabs))
            }
            XCTAssertNoThrow(try check(source.tabs[0].id, other.id))
            #if !os(Windows)
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: target, name: "", method: .password)
                _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
                XCTAssertNoThrow(try check(source.tabs[0].id, target))
                for item in local {
                    XCTAssertThrowsError(try check(item.id, target))
                }
                try owner.lockProtectedSpace(target)
                XCTAssertThrowsError(try check(source.tabs[0].id, target))
            #endif
        }
    }

    func testSidebarMoveRejectsSameSpaceAndInactiveSource() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let other = original.spaces[1]
            for space in [source.id, other.id] {
                XCTAssertThrowsError(
                    try owner.prepareSpaceChange(
                        in: nil, operation: .moveToSpace, space: space, name: "", method: nil,
                        target: source.id, moving: source.tabs[0].id))
            }
            XCTAssertEqual(owner.rawSnapshot, original)
        }
    }

    func testMoveToNewSpaceSelectsMovedTabOnlyAfterCommit() throws {
        try withWorkspace { owner, original, _ in
            let source = original.spaces[0]
            let tab = source.tabs[0].id
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .createSpace, space: nil, name: "Study", method: nil,
                target: source.profileID, moving: tab)
            XCTAssertEqual(owner.rawSnapshot, original)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, plan.space)
            XCTAssertEqual(owner.rawSnapshot?.spaces.last?.selectedTabID, tab)
        }
    }

    func testGroupPreviewConsentAndStaleTargetKeepTheOriginalPins() throws {
        try withWorkspace { owner, original, _ in
            let moving = original.spaces[0].tabs[0]
            let profile = AvenProfile(name: "Work")
            let pin = AvenTab(url: moving.url, title: "Work Pin", pinned: true)
            let source = original.spaces[0].id
            let destination = original.spaces[1].id
            try owner.mutate { workspace in
                workspace.profiles.append(profile)
                workspace.spaces[1].profileID = profile.id
                workspace.spaces[1].tabs = [pin]
                workspace.spaces[1].selectedTabID = pin.id
            }
            let before = owner.rawSnapshot
            func group(_ action: DesktopSpaceChangeOperation, _ target: UUID) throws
                -> DesktopWorkspace.SpaceProfilePlan
            {
                try owner.prepareSpaceChange(
                    in: nil, operation: action, space: source, name: "New Folder", method: nil, target: target,
                    moving: moving.id, placement: .pins, before: pin.id)
            }
            XCTAssertThrowsError(try group(.checkGroupTabs, source))
            let denied = try group(.groupTabs, destination)
            XCTAssertEqual(denied.retiring, [moving.id])
            XCTAssertEqual(try group(.checkGroupTabs, destination).token, 0)
            _ = try owner.finishSpaceChange(in: nil, token: denied.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, before)
            let stale = try group(.groupTabs, destination)
            try owner.mutate { $0.spaces[1].tabs[0].title = "Replaced" }
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: stale.token, authenticated: false, commit: true))
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].folders, [])
            let accepted = try group(.groupTabs, destination)
            _ = try owner.finishSpaceChange(in: nil, token: accepted.token, authenticated: false, commit: true)
            let after = try XCTUnwrap(owner.rawSnapshot?.spaces[1])
            let folder = try XCTUnwrap(after.folders.first)
            let replacement = try XCTUnwrap(accepted.replacements.first?.next)
            XCTAssertNotEqual(replacement, moving.id)
            XCTAssertEqual(after.tabs.map(\.id), [pin.id, replacement])
            XCTAssertTrue(after.tabs.allSatisfy { $0.folderID == folder.id })
            XCTAssertEqual(after.pinnedItems, [.folder(folder.id)])
        }
    }

    func testBatchFolderFirstUsesSavedMembersAndExcludesTheWholeSelection() throws {
        try withWorkspace { _, original, _ in
            var workspace = original
            var folder = AvenFolder(name: "Collapsed")
            folder.collapsed = true
            let ordinary = original.spaces[0].tabs[0]
            var moving = AvenTab(url: ordinary.url, title: "Moving", pinned: true)
            var hidden = AvenTab(url: ordinary.url, title: "Sleeping", pinned: true)
            moving.folderID = folder.id
            hidden.folderID = folder.id
            let loose = AvenTab(url: ordinary.url, title: "Loose", pinned: true)
            workspace.spaces[0].folders = [folder]
            workspace.spaces[0].tabs = [moving, hidden, ordinary, loose]
            let source = workspace.spaces[0]
            let batch = try DesktopSidebarBatch("\(ordinary.id),\(moving.id),\(loose.id)", in: source)
            let result = try batch.move(
                in: workspace, to: source, placement: .folder(folder.id), before: folder.id)
            let updated = result.workspace.spaces[0]
            XCTAssertTrue(updated.folders[0].collapsed)
            XCTAssertEqual(updated.tabs.map(\.id), batch.ids + [hidden.id])
            XCTAssertTrue(updated.tabs.allSatisfy { $0.folderID == folder.id })
            XCTAssertThrowsError(try DesktopSidebarBatch(folder.id.uuidString, in: source))
        }
    }

    func testManagerFolderRowsResolveAgainstSavedOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        var folder = AvenFolder(name: "Projects")
        folder.collapsed = true
        let next = AvenFolder(name: "Archive")
        let tabs = try (0...3).map { index in
            AvenTab(
                url: try XCTUnwrap(URL(string: "https://example.test/\(index)")),
                title: "Page \(index)", pinned: index != 3)
        }
        let space = workspace.selectedSpaceID
        let moving = tabs[3].id
        workspace.spaces[0].folders = [folder, next]
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].tabs[0].folderID = folder.id
        workspace.spaces[0].tabs[1].folderID = folder.id
        workspace.spaces[0].selectedTabID = moving
        workspace.spaces[0].pinnedOrder = [.folder(folder.id), .tab(tabs[2].id), .folder(next.id)]
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let original = owner.rawSnapshot
        func preview(_ placement: TabPlacement, before: UUID?) throws -> AvenSpace {
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .transfer, space: space, name: "", method: nil, target: space,
                moving: moving, placement: placement, before: before)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, original)
            return try XCTUnwrap(plan.updated.spaces.first)
        }
        let first = try preview(.folder(folder.id), before: folder.id)
        XCTAssertTrue(first.folders[0].collapsed)
        XCTAssertEqual(first.selectedTabID, moving)
        XCTAssertEqual(first.tabs.filter { $0.folderID == folder.id }.map(\.id), [moving, tabs[0].id, tabs[1].id])
        let middle = try preview(.folder(folder.id), before: tabs[1].id)
        XCTAssertEqual(middle.tabs.filter { $0.folderID == folder.id }.map(\.id), [tabs[0].id, moving, tabs[1].id])
        let root = try preview(.pins, before: next.id)
        XCTAssertEqual(root.pinnedItems, [.folder(folder.id), .tab(tabs[2].id), .tab(moving), .folder(next.id)])
        XCTAssertThrowsError(try preview(.pins, before: tabs[0].id))
        XCTAssertThrowsError(try preview(.pins, before: UUID()))
        XCTAssertThrowsError(try preview(.folder(folder.id), before: tabs[2].id))
        XCTAssertThrowsError(try preview(.folder(UUID()), before: folder.id))
        XCTAssertEqual(owner.rawSnapshot, original)
    }

    func testManagerDropRejectsDestinationChangeAndRetriesAgainstFreshOrder() throws {
        try withWorkspace { owner, original, file in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let source = original.spaces[0]
            let destination = original.spaces[1].id
            let folder = AvenFolder(name: "Later")
            let moving = source.tabs[0].id
            try owner.mutate { $0.spaces[1].folders = [folder] }
            func prepare() throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: nil, operation: .transfer, space: source.id, name: "", method: nil,
                    target: destination, moving: moving, placement: .folder(folder.id), before: folder.id)
            }
            let stale = try prepare()
            let pin = AvenTab(url: source.tabs[0].url, pinned: true)
            try owner.mutate(in: child.id) { workspace in
                workspace.spaces[1].tabs = [pin]
                workspace.spaces[1].tabs[0].folderID = folder.id
            }
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: stale.token, authenticated: false, commit: true))
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.first?.id, moving)
            let fresh = try prepare()
            _ = try owner.finishSpaceChange(in: nil, token: fresh.token, authenticated: false, commit: true)
            let restored = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(restored.selectedSpaceID, source.id)
            XCTAssertEqual(restored.spaces[1].tabs.map(\.id), [moving, pin.id])
            XCTAssertTrue(restored.spaces[1].tabs.allSatisfy { $0.folderID == folder.id && $0.pinned })
        }
    }

    func testInactiveTransferPreservesOtherWindowAndLocalSelection() throws {
        try withWorkspace { owner, original, _ in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let source = original.spaces[0]
            let destination = original.spaces[1]
            let tab = source.tabs[0].id
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .transfer, space: source.id,
                name: "", method: nil, target: destination.id, moving: tab, placement: .pins)
            XCTAssertTrue(plan.retiring.isEmpty)
            XCTAssertEqual(owner.rawSnapshot, original)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, source.id)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.selectedSpaceID, source.id)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first?.id, tab)
            XCTAssertTrue(owner.rawSnapshot?.spaces[1].tabs.first?.pinned == true)
        }
    }

    func testCrossProfileTransferCancelThenAtomicRekey() throws {
        try withWorkspace { owner, original, _ in
            let profile = AvenProfile(name: "Destination profile")
            try owner.mutate { workspace in
                workspace.profiles.append(profile)
                workspace.spaces[1].profileID = profile.id
            }
            let source = original.spaces[0]
            let tab = source.tabs[0].id
            let before = owner.rawSnapshot
            let rejected = try owner.prepareSpaceChange(
                in: nil, operation: .transfer, space: source.id,
                name: "", method: nil, target: original.spaces[1].id, moving: tab, placement: .tabs)
            XCTAssertEqual(rejected.retiring, [tab])
            XCTAssertNotEqual(rejected.replacements.first?.next, tab)
            _ = try owner.finishSpaceChange(in: nil, token: rejected.token, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, before)
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .transfer, space: source.id,
                name: "", method: nil, target: original.spaces[1].id, moving: tab, placement: .tabs)
            _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: false, commit: true)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs.first?.id, plan.replacements.first?.next)
            XCTAssertTrue(owner.rawSnapshot?.spaces[0].tabs.isEmpty == true)
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, source.id)
        }
    }

    #if !os(Windows)
        func testMoveToNewPrivateSpaceIsOneAuthenticatedDraft() throws {
            try withWorkspace { owner, original, _ in
                let tab = original.spaces[0].tabs[0].id
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .createPrivateSpace, space: nil,
                    name: "Private destination", method: .password, moving: tab)
                XCTAssertEqual(owner.rawSnapshot, original)
                XCTAssertFalse(owner.profileIsAccessible(plan.profile))
                _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
                XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, plan.space)
                XCTAssertTrue(owner.rawSnapshot?.spaces[0].tabs.isEmpty == true)
                XCTAssertEqual(owner.rawSnapshot?.spaces.last?.tabs[0].id, plan.replacements.first?.next)
                XCTAssertTrue(owner.profileIsAccessible(plan.profile))
            }
        }
    #endif

}
