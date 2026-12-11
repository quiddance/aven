import Foundation
import XCTest

@testable import AvenCore

final class ProtectedSpaceAccessTests: XCTestCase {
    private func fixture() throws -> Workspace {
        var workspace = Workspace()
        workspace.spaces[0].protection = .init(method: .password)
        workspace.version = 2
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://protected.example.test/owned")), title: "Private tab")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].folders = [AvenFolder(name: "Private folder")]
        workspace.spaces[0].selectedTabID = tab.id
        return workspace
    }

    func testLockedProjectionAndEnrollmentBoundGrant() throws {
        var workspace = try fixture()
        var access = ProtectedSpaceAccess()
        let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[0]))
        XCTAssertFalse(access.isProfileAccessible(identity.profile, in: workspace))
        let hidden = access.presentation(workspace)
        XCTAssertEqual(hidden.spaces[0].name, workspace.spaces[0].name)
        XCTAssertEqual(hidden.spaces[0].profileID, identity.profile)
        XCTAssertTrue(hidden.spaces[0].tabs.isEmpty)
        XCTAssertTrue(hidden.spaces[0].folders.isEmpty)
        XCTAssertNil(hidden.spaces[0].selectedTabID)
        XCTAssertEqual(hidden.profiles[0].name, "Private Profile")
        XCTAssertTrue(access.grant(identity, in: workspace))
        XCTAssertEqual(access.presentation(workspace), workspace)
        workspace.spaces[0].protection = .init(method: .password)
        XCTAssertFalse(access.isAccessible(workspace.spaces[0]))
        XCTAssertFalse(access.grant(identity, in: workspace))
        access.prune(in: workspace)
        XCTAssertFalse(access.isProfileAccessible(identity.profile, in: workspace))
    }

    func testLockRevokesGrantWithoutChangingDurableContent() throws {
        let workspace = try fixture()
        let original = workspace
        var access = ProtectedSpaceAccess()
        let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[0]))
        XCTAssertTrue(access.grant(identity, in: workspace))
        access.lock(identity.space)
        XCTAssertFalse(access.isAccessible(workspace.spaces[0]))
        XCTAssertEqual(workspace, original)
        XCTAssertFalse(access.isProfileAccessible(UUID(), in: workspace))
    }

    func testLockedMutationsFailWhileOrdinarySpaceReorderPreservesSelection() throws {
        var workspace = try fixture()
        let profile = AvenProfile(name: "Ordinary profile")
        workspace.profiles.append(profile)
        let ordinary = AvenSpace(name: "Ordinary Space", profileID: profile.id)
        workspace.spaces.append(ordinary)
        workspace.selectedSpaceID = ordinary.id
        let access = ProtectedSpaceAccess()
        var changed = workspace
        changed.spaces[0].tabs[0].title = "Changed"
        XCTAssertFalse(access.permitsMutation(from: workspace, to: changed))
        changed = workspace
        changed.spaces[0].protection = nil
        XCTAssertFalse(access.permitsMutation(from: workspace, to: changed))
        changed = workspace
        changed.spaces.swapAt(0, 1)
        XCTAssertTrue(access.permitsMutation(from: workspace, to: changed))
        XCTAssertEqual(changed.selectedSpaceID, ordinary.id)
        changed = workspace
        changed.selectedSpaceID = workspace.spaces[0].id
        XCTAssertTrue(access.permitsMutation(from: workspace, to: changed))
        changed.spaces[0].selectedTabID = nil
        XCTAssertFalse(access.permitsMutation(from: workspace, to: changed))
    }

    func testLockedRoutingAndArchivedNavigationCannotBeChanged() throws {
        var workspace = try fixture()
        let space = workspace.spaces[0]
        let archived = AvenTab(url: try XCTUnwrap(URL(string: "https://protected.example.test/archived")))
        workspace.archivedTabs = [ArchivedTab(tab: archived, spaceID: space.id, profileID: space.profileID)]
        workspace.tabNavigation = [
            archived.id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://protected.example.test/first", "https://protected.example.test/archived"],
                    "selectedIndex": 1,
                ]))
        ]
        var preferences = BrowserPreferences()
        preferences.trafficRules = [TrafficRule(pattern: "protected.example.test", spaceID: space.id)]
        preferences.defaultLinkSpaceID = space.id
        workspace.preferences = preferences
        let access = ProtectedSpaceAccess()
        var changed = workspace
        changed.preferences?.trafficRules.removeAll()
        XCTAssertFalse(access.permitsMutation(from: workspace, to: changed))
        changed = workspace
        changed.preferences?.defaultLinkSpaceID = nil
        XCTAssertFalse(access.permitsMutation(from: workspace, to: changed))
        changed = workspace
        changed.tabNavigation?.removeValue(forKey: archived.id)
        XCTAssertFalse(access.permitsMutation(from: workspace, to: changed))
    }
}
