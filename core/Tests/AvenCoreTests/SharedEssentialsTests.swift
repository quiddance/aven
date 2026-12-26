import AvenCore
import Foundation
import XCTest

final class SharedEssentialsTests: XCTestCase {
    private func essential(_ path: String) throws -> AvenTab {
        let url = try XCTUnwrap(URL(string: "https://example.test/\(path)"))
        var tab = AvenTab(url: url, title: "Confidential document", pinned: true)
        tab.essential = true
        return tab
    }

    private func fixture() throws -> Workspace {
        var model = Workspace()
        let other = AvenProfile(name: "Work")
        model.profiles.append(other)
        model.spaces.append(AvenSpace(name: "Work", profileID: other.id))
        model.spaces.append(AvenSpace(name: "Study", profileID: model.profiles[0].id))
        model.spaces[0].tabs = try [essential("mail"), essential("calendar")]
        model.spaces[1].tabs = try [essential("private"), essential("mail")]
        return model
    }

    private func toggle(_ enabled: Bool, in session: BrowserSession<Int>) throws -> Workspace {
        var model = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        _ = model.updateBrowserPreferences { $0.shareEssentials = enabled }
        session.updateWorkspace(model, in: session.primaryWindowID)
        let updated = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        try updated.validate()
        return updated
    }

    func testDefaultLegacyAndRoundTripRestoreLocalGrids() throws {
        let legacy = try JSONDecoder().decode(BrowserPreferences.self, from: Data("{}".utf8))
        XCTAssertFalse(legacy.shareEssentials)
        let initial = try fixture()
        XCTAssertFalse(initial.sharesEssentials)
        let session = BrowserSession<Int>(workspace: initial)
        let shared = try toggle(true, in: session)
        for space in shared.spaces {
            XCTAssertEqual(space.tabs.filter(\.isSharedEssential).map(\.url), initial.spaces[0].tabs.map(\.url))
        }
        XCTAssertEqual(shared.spaces[1].tabs.filter { !$0.isEssential }.map(\.id), initial.spaces[1].tabs.map(\.id))
        let saved = try JSONEncoder().encode(shared)
        let loaded = try JSONDecoder().decode(Workspace.self, from: saved)
        XCTAssertTrue(loaded.sharesEssentials)
        let restored = try toggle(false, in: BrowserSession<Int>(workspace: loaded))
        XCTAssertFalse(restored.sharesEssentials)
        XCTAssertEqual(restored.spaces.map(\.tabs), initial.spaces.map(\.tabs))
    }

    func testOnlySavedMetadataTravelsAndWebsiteRulesCannotOverrideSpace() throws {
        var model = try fixture()
        let original = model.spaces[0].tabs[0]
        model.spaces[0].tabs[0].url = try XCTUnwrap(URL(string: "https://example.test/account"))
        model.spaces[0].tabs[0].customTitle = "Inbox"
        model.spaces[0].tabs[0].faviconData = Data([1])
        model.spaces[0].tabs[0].muted = true
        model.spaces[0].tabs[0].lastVisitedAt = Date()
        model.spaces[0].tabs[0].essentialPreview = EssentialPreviewSettings()
        model.websiteProfiles = ["example.test": model.profiles[0].id]
        let session = BrowserSession<Int>(workspace: model)
        var shared = try toggle(true, in: session)
        let copy = shared.spaces[1].tabs[0]
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.url, original.pinnedURL)
        XCTAssertEqual(copy.customTitle, "Inbox")
        XCTAssertEqual(copy.title, "example.test")
        XCTAssertNil(copy.lastVisitedAt)
        XCTAssertNil(copy.muted)
        XCTAssertNil(copy.essentialPreview)
        XCTAssertNil(copy.faviconData)
        XCTAssertNil(copy.profileID)
        let owner = shared.spaces[1].profileID
        XCTAssertEqual(shared.createdPage(for: copy.id, isPrivate: false)?.profile, owner)
        XCTAssertEqual(shared.profile(forTab: copy.id), owner)
        XCTAssertEqual(
            shared.navigationAction(tab: copy.id, to: copy.url, originatingProfile: owner, isPrivate: false),
            .load(binding: nil))
        shared.spaces[1].tabs[0].url = try XCTUnwrap(URL(string: "https://example.test/work"))
        session.updateWorkspace(shared, in: session.primaryWindowID)
        let result = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        XCTAssertEqual(result.spaces[0].tabs[0].url, model.spaces[0].tabs[0].url)
        XCTAssertEqual(result.spaces[2].tabs[0].url, original.url)
    }

    func testSecondWindowEditsAndIndependentLivePages() throws {
        let session = try BrowserSession<Int>(workspace: fixture())
        let primary = session.primaryWindowID
        let secondary = session.openWindow()
        let shared = try toggle(true, in: session)
        session.selectSpace(shared.spaces[1].id, in: secondary)
        let source = shared.spaces[0].tabs[0]
        let work = shared.spaces[1]
        let local = work.tabs[0]
        var edited = try XCTUnwrap(session.snapshot(in: secondary))
        XCTAssertTrue(edited.renameTab(local.id, name: "Inbox"))
        XCTAssertTrue(edited.editPinnedURL(local.id, address: "https://example.test/other"))
        session.hasEssentialPage = { $0 == source.id }
        session.updateWorkspace(edited, in: secondary)
        let result = try XCTUnwrap(session.snapshot(in: primary))
        XCTAssertEqual(result.selectedSpaceID, shared.spaces[0].id)
        XCTAssertEqual(result.spaces[0].tabs[0].customTitle, "Inbox")
        XCTAssertEqual(result.spaces[0].tabs[0].url, source.url)
        XCTAssertEqual(result.spaces[0].tabs[0].pinnedURL?.path, "/other")
        XCTAssertEqual(result.spaces[2].tabs[0].url.path, "/other")
        XCTAssertEqual(result.spaces[1].tabs[0].url.path, "/other")
        let move = TabTransfer(
            tabID: work.tabs[1].id, destinationID: work.id, placement: .essentials, before: local.id, activate: false)
        guard case .committed = session.transfer(move, in: secondary, page: nil) else { return XCTFail() }
        let reordered = try XCTUnwrap(session.snapshot(in: primary))
        XCTAssertEqual(reordered.spaces[0].tabs[1].id, source.id)
        XCTAssertEqual(reordered.spaces[2].tabs[0].pinnedURL?.path, "/calendar")
        let unpin = TabTransfer(tabID: local.id, destinationID: work.id, placement: .tabs, before: nil, activate: false)
        guard case .committed = session.transfer(unpin, in: secondary, page: nil) else { return XCTFail() }
        let after = try XCTUnwrap(session.snapshot(in: primary))
        try after.validate()
        XCTAssertTrue(after.spaces.allSatisfy { $0.tabs.filter(\.isEssential).count == 1 })
        XCTAssertTrue(after.spaces[0].tabs.contains { $0.id == source.id && !$0.isEssential })
        XCTAssertTrue(after.spaces[1].tabs.contains { $0.id == local.id && !$0.pinned })
        let restored = try toggle(false, in: session)
        XCTAssertFalse(restored.spaces[0].tabs.contains { $0.id == source.id && $0.isEssential })
    }

    func testFullGridNewSpaceProtectedExclusionAndProfileConflict() throws {
        var model = try fixture()
        let privateProfile = AvenProfile(name: "Locked")
        model.profiles.append(privateProfile)
        var secure = AvenSpace(name: "Protected", profileID: privateProfile.id)
        secure.protection = SpaceProtectionSettings(method: .deviceOwner)
        secure.tabs = try [essential("secret")]
        model.version = 2
        model.spaces.append(secure)
        model.spaces[0].tabs = try (0..<12).map { try essential(String($0)) }
        let original = model.spaces[0].tabs[0].id
        model.spaces[0].tabs[0].profileID = model.profiles[1].id
        XCTAssertFalse(model.canShareEssentials(in: secure.id))
        let session = BrowserSession<Int>(workspace: model)
        var shared = try toggle(true, in: session)
        XCTAssertEqual(shared.spaces.last, secure)
        XCTAssertEqual(shared.profile(forTab: original), model.profiles[1].id)
        XCTAssertNotEqual(shared.spaces[0].tabs[0].id, original)
        XCTAssertEqual(shared.profile(forTab: shared.spaces[0].tabs[0].id), model.profiles[0].id)
        let target = shared.spaces[1]
        let extra = try XCTUnwrap(target.tabs.last)
        let request = TabTransfer(
            tabID: extra.id, destinationID: target.id, placement: .essentials, before: nil, activate: false)
        guard case .rejected(.essentialsFull) = session.transfer(request, in: session.primaryWindowID, page: nil) else {
            return XCTFail()
        }
        let id = try XCTUnwrap(shared.addSpace(name: "New", profileID: target.profileID, isPrivate: false))
        session.updateWorkspace(shared, in: session.primaryWindowID)
        let fresh = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        XCTAssertEqual(fresh.spaces.first { $0.id == id }?.tabs.filter(\.isSharedEssential).count, 12)
        XCTAssertEqual(fresh.spaces[3], secure)
        try fresh.validate()
    }

    func testProfileReassignmentResetsLocalPageAndProtectionDetachesGrid() throws {
        let session = try BrowserSession<Int>(workspace: fixture())
        var model = try toggle(true, in: session)
        let work = model.spaces[1].profileID
        let previous = model.spaces[0].tabs[0].id
        model.spaces[0].tabs[0].url = try XCTUnwrap(URL(string: "https://example.test/personal"))
        model.spaces[0].tabs[0].faviconData = Data([1])
        model.spaces[0].tabs[0].essentialPreview = EssentialPreviewSettings()
        session.updateWorkspace(model, in: session.primaryWindowID)
        let replacements = model.changeSpaceProfile(at: 0, to: work)
        XCTAssertTrue(
            try session.updateWorkspace(
                model, in: session.primaryWindowID, replacingOutsideTabs: replacements, persist: { try $0.validate() }))
        model = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        let current = model.spaces[0].tabs[0]
        XCTAssertNotEqual(previous, current.id)
        XCTAssertEqual(current.url, current.pinnedURL)
        XCTAssertNil(current.faviconData)
        XCTAssertNil(current.essentialPreview)
        XCTAssertEqual(model.createdPage(for: current.id, isPrivate: false)?.profile, work)
        let isolated = AvenProfile(name: "Private")
        model.profiles.append(isolated)
        let pairs = try XCTUnwrap(
            model.prepareProtectedSpace(
                model.spaces[0].id, profile: isolated.id, protection: SpaceProtectionSettings(method: .deviceOwner)))
        XCTAssertTrue(
            try session.updateWorkspace(
                model, in: session.primaryWindowID, replacingOutsideTabs: pairs, persist: { try $0.validate() }))
        XCTAssertFalse(model.spaces[0].tabs.contains(where: \.isSharedEssential))
        let protected = model.spaces[0]
        XCTAssertTrue(model.renameTab(model.spaces[1].tabs[0].id, name: "New name"))
        session.updateWorkspace(model, in: session.primaryWindowID)
        XCTAssertEqual(session.snapshot(in: session.primaryWindowID)?.spaces[0], protected)
    }

    func testSharingEligibilityAndCrossSpacePlacementAreIndependentOfProfileEquality() throws {
        let original = try fixture()
        let source = original.spaces[0]
        XCTAssertFalse(original.canToggleSharedEssentials(in: source.id, isPrivate: true, isDetached: false))
        XCTAssertFalse(original.canToggleSharedEssentials(in: source.id, isPrivate: false, isDetached: true))
        let session = BrowserSession<Int>(workspace: original)
        var shared = try toggle(true, in: session)
        let moving = shared.spaces[0].tabs[0].id
        for index in [1, 2] {
            let folder = AvenFolder(name: "Destination")
            shared.spaces[index].folders = [folder]
            let pin = AvenTab(url: try essential("sibling").url, pinned: true)
            shared.spaces[index].tabs.append(pin)
            XCTAssertNil(TabGrouping(moving: moving, beside: pin.id, name: "Group", in: shared))
            for placement: TabPlacement? in [nil, .pins, .tabs, .folder(folder.id), .essentials] {
                let transfer = TabTransfer(
                    tabID: moving, destinationID: shared.spaces[index].id, placement: placement, before: nil,
                    activate: false)
                guard case .rejected(.unavailable) = transfer.decide(in: shared, isPrivate: false, hasLivePage: false)
                else { return XCTFail("A shared Essential cannot move to another Space.") }
            }
        }
        let local = TabTransfer(tabID: moving, destinationID: source.id, placement: .pins, before: nil, activate: false)
        guard case .ready = local.decide(in: shared, isPrivate: false, hasLivePage: false) else { return XCTFail() }
    }

    func testEmptyGridAcceptsNewShortcutAndRejectsLocalFiles() throws {
        var model = try fixture()
        model.selectedSpaceID = model.spaces[2].id
        let file = AvenTab(url: URL(fileURLWithPath: "/tmp/example.txt"))
        let web = try AvenTab(url: essential("news").url)
        model.spaces[2].tabs = [file, web]
        let session = BrowserSession<Int>(workspace: model)
        let enabled = try toggle(true, in: session)
        XCTAssertTrue(enabled.spaces.allSatisfy { !$0.tabs.contains(where: \.isEssential) })
        func add(_ tab: AvenTab) -> BrowserSession<Int>.Transfer {
            session.transfer(
                TabTransfer(
                    tabID: tab.id, destinationID: model.selectedSpaceID, placement: .essentials,
                    before: nil, activate: false), in: session.primaryWindowID, page: nil)
        }
        guard case .rejected(.unavailable) = add(file), case .committed = add(web) else { return XCTFail() }
        let after = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        XCTAssertTrue(after.spaces.allSatisfy { $0.tabs.filter(\.isSharedEssential).map(\.url) == [web.url] })
        let restored = try toggle(false, in: session)
        XCTAssertEqual(restored.spaces[0].tabs, model.spaces[0].tabs)
        XCTAssertTrue(restored.spaces[2].tabs.contains { $0.id == web.id && $0.pinned && !$0.isEssential })
    }

    func testPromotingProfileBoundPinAgainAndKeepingMutedCopy() throws {
        var model = try fixture()
        let original = model.spaces[0].tabs[0].id
        model.spaces[0].tabs[0].profileID = model.spaces[1].profileID
        let session = BrowserSession<Int>(workspace: model)
        var shared = try toggle(true, in: session)
        let copy = shared.spaces[2].tabs[0]
        XCTAssertEqual(shared.toggleMute(copy.id), true)
        session.updateWorkspace(shared, in: session.primaryWindowID)
        let add = TabTransfer(
            tabID: original, destinationID: model.spaces[0].id, placement: .essentials, before: nil, activate: false)
        guard case .committed = session.transfer(add, in: session.primaryWindowID, page: nil) else { return XCTFail() }
        let result = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        try result.validate()
        XCTAssertTrue(result.spaces.allSatisfy { $0.tabs.filter(\.isSharedEssential).count == 3 })
        let restored = try toggle(false, in: session)
        XCTAssertEqual(restored.spaces[0].tabs.filter(\.isEssential).map(\.id), model.spaces[0].tabs.map(\.id))
        XCTAssertTrue(restored.spaces[2].tabs.contains { $0.id == copy.id && $0.muted == true && !$0.isEssential })
    }
}
