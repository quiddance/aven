import XCTest
@testable import AvenCore

final class SpaceProtectionTests: XCTestCase {
    func testPortableBindingSurvivesSealingAndRejectsMismatchedMetadata() throws {
        var workspace = Workspace()
        let id = workspace.spaces[0].id, profile = AvenProfile(name: "Private")
        workspace.profiles.append(profile)
        let protection = SpaceProtectionSettings(method: .password, storageVersion: 2, portablePassword: true)
        _ = try XCTUnwrap(workspace.prepareProtectedSpace(id, profile: profile.id, protection: protection))
        workspace.unsealedSpaces.insert(id)
        let payload = try ProtectedSpacePayload(workspace: workspace, space: id)
        struct PreviousSettings: Decodable { let method: SpaceProtection }
        let encoded = try JSONEncoder().encode(protection)
        XCTAssertThrowsError(try JSONDecoder().decode(PreviousSettings.self, from: encoded))
        let hardware = SpaceProtectionSettings(method: .password, storageVersion: 2)
        let original = try JSONEncoder().encode(hardware)
        XCTAssertEqual(try JSONDecoder().decode(PreviousSettings.self, from: original).method, .password)
        XCTAssertEqual(try JSONDecoder().decode(SpaceProtectionSettings.self, from: original), hardware)
        let bytes = try JSONEncoder().encode(workspace.sealingSpaces([id]))
        var sealed = try JSONDecoder().decode(Workspace.self, from: bytes)
        let restored = try payload.restoring(in: sealed, verifiedMethod: .password)
        XCTAssertEqual(restored.spaces[0].protection, protection)
        XCTAssertThrowsError(try payload.restoring(in: sealed, verifiedMethod: .deviceOwner))
        XCTAssertFalse(
            sealed.setSpaceProtection(
                .deviceOwner, space: id, profile: profile.id, storageVersion: 2, portablePassword: true))
        sealed.spaces[0].protection = .init(method: .password, credentialID: protection.credentialID, storageVersion: 2)
        XCTAssertThrowsError(try payload.restoring(in: sealed, verifiedMethod: .password))
    }

    func testVerifiedCredentialChangeReconcilesOnlyMethodAndKeepsEnrollment() throws {
        var workspace = Workspace()
        let id = workspace.spaces[0].id, profile = AvenProfile(name: "Private")
        workspace.profiles.append(profile)
        let protection = SpaceProtectionSettings(method: .deviceOwner, storageVersion: 2)
        _ = try XCTUnwrap(workspace.prepareProtectedSpace(id, profile: profile.id, protection: protection))
        workspace.unsealedSpaces.insert(id)
        let payload = try ProtectedSpacePayload(workspace: workspace, space: id)
        var sealed = try workspace.sealingSpaces([id])
        sealed.spaces[0].protection = .init(
            method: .password,
            credentialID: protection.credentialID, storageVersion: 2)
        XCTAssertThrowsError(try payload.restoring(in: sealed))
        let restored = try payload.restoring(in: sealed, verifiedMethod: .password)
        XCTAssertEqual(restored.spaces[0].protection, sealed.spaces[0].protection)
        XCTAssertEqual(restored.spaces[0].profileID, profile.id)
        sealed.spaces[0].protection = .init(method: .password, storageVersion: 2)
        XCTAssertThrowsError(try payload.restoring(in: sealed, verifiedMethod: .password))
        sealed.spaces[0].protection = .init(
            method: .password,
            credentialID: protection.credentialID, storageVersion: 1)
        XCTAssertThrowsError(try payload.restoring(in: sealed, verifiedMethod: .password))
    }

    func testFreshProtectedProfilePreservesMixedPinOrderAndOrganization() throws {
        var workspace = Workspace()
        let privateProfile = AvenProfile(name: "Private")
        workspace.profiles.append(privateProfile)
        let firstFolder = AvenFolder(name: "First")
        var secondFolder = AvenFolder(name: "Second")
        secondFolder.collapsed = true
        let base = try XCTUnwrap(URL(string: "https://example.test/"))
        var tabs = (0..<6).map { AvenTab(url: base.appendingPathComponent("tab-\($0)"), title: "Tab \($0)") }
        for index in [1, 2, 3, 5] {
            tabs[index].pinned = true
            tabs[index].pinnedURL = tabs[index].url
            tabs[index].pinnedTitle = tabs[index].title
        }
        tabs[1].customTitle = "Custom pin"
        tabs[1].muted = true
        tabs[2].essential = true
        tabs[3].folderID = firstFolder.id
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].folders = [secondFolder, firstFolder]
        workspace.spaces[0].pinnedOrder = [
            .folder(secondFolder.id), .tab(tabs[5].id), .folder(firstFolder.id), .tab(tabs[1].id),
        ]
        workspace.spaces[0].pinsCollapsed = true
        workspace.spaces[0].selectedTabID = tabs[4].id
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [tabs[4].id, tabs[0].id], layout: .stacked, anchor: tabs[0].id)
        ]
        let original = workspace.spaces[0]
        try workspace.validate()

        let replacements = try XCTUnwrap(
            workspace.prepareProtectedSpace(
                original.id, profile: privateProfile.id,
                protection: SpaceProtectionSettings(method: .password, storageVersion: 1)))
        workspace.unsealedSpaces.insert(original.id)
        let protected = workspace.spaces[0]
        XCTAssertEqual(replacements.map(\.previous), original.tabs.map(\.id))
        XCTAssertEqual(replacements.map(\.next), protected.tabs.map(\.id))
        XCTAssertTrue(Set(original.tabs.map(\.id)).isDisjoint(with: protected.tabs.map(\.id)))
        XCTAssertEqual(protected.profileID, privateProfile.id)
        for (old, current) in zip(original.tabs, protected.tabs) {
            var expected = old
            expected.id = current.id
            XCTAssertEqual(current, expected)
        }
        let order: [AvenSpace.PinnedItem] = [
            .folder(secondFolder.id), .tab(protected.tabs[5].id),
            .folder(firstFolder.id), .tab(protected.tabs[1].id),
        ]
        XCTAssertEqual(protected.pinnedOrder, order)
        XCTAssertEqual(protected.pinnedItems, order)
        XCTAssertEqual(protected.folders, original.folders)
        XCTAssertEqual(protected.pinsCollapsed, original.pinsCollapsed)
        XCTAssertEqual(protected.selectedTabID, protected.tabs[4].id)
        XCTAssertEqual(protected.splits[0].id, original.splits[0].id)
        XCTAssertEqual(protected.splits[0].layout, original.splits[0].layout)
        XCTAssertEqual(protected.splits[0].tabIDs, [protected.tabs[4].id, protected.tabs[0].id])
        XCTAssertEqual(protected.splits[0].anchor, protected.tabs[0].id)
        try workspace.validate()

        let payload = try ProtectedSpacePayload(workspace: workspace, space: original.id)
        let decoded = try JSONDecoder().decode(ProtectedSpacePayload.self, from: JSONEncoder().encode(payload))
        let restored = try decoded.restoring(in: workspace.sealingSpaces([original.id]))
        XCTAssertEqual(restored.spaces[0], protected)
        try restored.validate()
    }

    func testProtectedProfilesBelongToOneSpaceAndCannotBeReassigned() throws {
        var workspace = Workspace()
        let regular = workspace.spaces[0].id
        let profile = AvenProfile(name: "Private")
        workspace.profiles.append(profile)
        let space = AvenSpace(name: "Private", profileID: profile.id)
        workspace.spaces.append(space)
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id))
        XCTAssertEqual(workspace.version, 2)
        try workspace.validate()
        XCTAssertEqual(workspace.protectedSpace(forProfile: profile.id)?.id, space.id)
        XCTAssertFalse(workspace.profilesAvailable(toSpace: regular).contains { $0.id == profile.id })
        XCTAssertEqual(workspace.profilesAvailable(toSpace: space.id).map(\.id), [profile.id])
        XCTAssertNil(workspace.addSpace(name: "Another", profileID: profile.id, isPrivate: false))
        XCTAssertNil(workspace.profileChangeSource(regular, to: profile.id))
        XCTAssertFalse(workspace.setWebsiteProfile(profile.id, for: "example.test", isPrivate: false))
        let decoded = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        XCTAssertEqual(decoded, workspace)
        try decoded.validate()
    }

    func testARegularOrWebsiteBoundProfileCannotProtectAnotherSpace() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let other = AvenSpace(name: "Other", profileID: profile)
        workspace.spaces.append(other)
        XCTAssertFalse(workspace.setSpaceProtection(.deviceOwner, space: other.id, profile: profile))
        workspace.spaces.removeLast()
        XCTAssertTrue(workspace.setWebsiteProfile(profile, for: "example.test", isPrivate: false))
        XCTAssertFalse(workspace.setSpaceProtection(.password, space: workspace.spaces[0].id, profile: profile))
        workspace.websiteProfiles = nil
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: workspace.spaces[0].id, profile: profile))
        workspace.spaces.append(other)
        XCTAssertThrowsError(try workspace.validate())
    }

    func testLockedProjectionHidesContentAndCrossBoundaryTransferUsesDestinationProfile() throws {
        var workspace = Workspace()
        let ordinary = workspace.spaces[0].id
        let profile = AvenProfile(name: "Secret profile")
        workspace.profiles.append(profile)
        var space = AvenSpace(name: "Personal", profileID: profile.id)
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/private")), title: "Private title")
        space.tabs = [tab]
        space.selectedTabID = tab.id
        workspace.spaces.append(space)
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id))
        let closed = AvenTab(url: tab.url, title: "Closed private title")
        workspace.archivedTabs = [ArchivedTab(tab: closed, spaceID: space.id, profileID: profile.id)]
        workspace.tabNavigation = [
            closed.id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://example.test/first", tab.url.absoluteString], "selectedIndex": 1,
                ]))
        ]
        let hidden = workspace.hidingLockedSpaces([space.id])
        XCTAssertEqual(hidden.spaces.last?.name, "Personal")
        XCTAssertTrue(hidden.spaces.last?.tabs.isEmpty == true)
        XCTAssertEqual(hidden.profiles.last?.name, "Private Profile")
        XCTAssertTrue(hidden.archivedTabs?.isEmpty == true)
        XCTAssertNil(hidden.tabNavigation?[closed.id])
        XCTAssertEqual(workspace.spaces.last?.tabs.first?.title, "Private title")
        let request = TabTransfer(tabID: tab.id, destinationID: ordinary, placement: .tabs, before: nil, activate: true)
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: false, hasLivePage: false) else {
            return XCTFail("An unlocked transfer should create a new page")
        }
        XCTAssertTrue(plan.replacesIdentity)
        let replacement = UUID()
        let updated = try XCTUnwrap(plan.applying(to: workspace, replacementID: replacement, hasLivePage: false))
        XCTAssertEqual(updated.spaces[0].tabs.map(\.id), [replacement])
        XCTAssertNil(updated.spaces[0].tabs.first?.profileID)
        XCTAssertEqual(updated.profile(forTab: replacement), workspace.spaces[0].profileID)
        try updated.validate()
    }

    func testMalformedProtectionAndLegacyVersionFailClosed() throws {
        var workspace = Workspace()
        let id = workspace.spaces[0].id
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: id, profile: workspace.profiles[0].id))
        workspace.version = 1
        XCTAssertThrowsError(try workspace.validate())
        workspace.version = 2
        let data = try JSONEncoder().encode(workspace)
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"password\"", with: "\"unknown\"")
        XCTAssertThrowsError(try JSONDecoder().decode(Workspace.self, from: Data(json.utf8)))
        XCTAssertTrue(workspace.setSpaceProtection(nil, space: id, profile: workspace.profiles[0].id))
        XCTAssertEqual(workspace.version, 1)
        try workspace.validate()
    }
}
