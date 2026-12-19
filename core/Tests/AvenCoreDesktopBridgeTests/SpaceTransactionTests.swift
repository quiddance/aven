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

    func testResetPinsStagesOneSpaceAndCancelPreservesEveryPage() throws {
        try withWorkspace { owner, original, _ in
            let home = try XCTUnwrap(URL(string: "https://home.example.test/"))
            var pin = AvenTab(url: try XCTUnwrap(URL(string: "https://away.example.test/")))
            pin.pinned = true
            pin.pinnedURL = home
            pin.pinnedTitle = "Saved title"
            var tile = AvenTab(url: pin.url)
            tile.essential = true
            tile.pinned = true
            tile.pinnedURL = home
            let space = original.spaces[0].id
            func prepare() throws -> DesktopWorkspace.SpaceProfilePlan {
                try owner.prepareSpaceChange(
                    in: nil, operation: .resetSpacePins, space: space, name: "", method: nil)
            }
            XCTAssertThrowsError(try prepare())
            try owner.mutate { workspace in
                workspace.spaces[0].tabs += [pin, tile]
                workspace.spaces[0].selectedTabID = pin.id
                var other = AvenTab(url: pin.url)
                other.pinned = true
                other.pinnedURL = home
                workspace.spaces[1].tabs.append(other)
            }
            let before = try XCTUnwrap(owner.rawSnapshot)
            let canceled = try prepare()
            XCTAssertEqual(Set(canceled.retiring), [pin.id, tile.id])
            _ = try owner.finishSpaceChange(in: nil, token: canceled.token, authenticated: false, commit: false)
            XCTAssertEqual(before, owner.rawSnapshot)
            let approved = try prepare()
            _ = try owner.finishSpaceChange(in: nil, token: approved.token, authenticated: false, commit: true)
            let after = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(after.spaces[1], before.spaces[1])
            XCTAssertEqual(after.spaces[0].tabs.first, before.spaces[0].tabs.first)
            XCTAssertEqual(after.spaces[0].tabs.map(\.id), before.spaces[0].tabs.map(\.id))
            XCTAssertEqual(after.spaces[0].tabs[1].title, "Saved title")
            XCTAssertTrue(after.spaces[0].tabs[2].isEssential)
            XCTAssertEqual(after.spaces[0].tabs.suffix(2).map(\.url), [home, home])
            XCTAssertEqual(after.archivedTabs, before.archivedTabs)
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
