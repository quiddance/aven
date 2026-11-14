import Foundation
import XCTest

@testable import AvenCore

final class MobileSettingsTests: XCTestCase {
    func testStartupOffKeepsTabsAndPinnedDestinationsButResetsSelectedTab() throws {
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        let url = try XCTUnwrap(URL(string: "https://example.test/pin"))
        let pinned = AvenTab(url: url, title: "Pin", pinned: true)
        workspace.spaces[0].tabs = [pinned]
        workspace.spaces[0].selectedTabID = pinned.id
        workspace.applyMobileStartupSelection()
        XCTAssertEqual(workspace.spaces[0].selectedTabID, pinned.id)

        preferences.restoreSession = false
        workspace.preferences = preferences
        workspace.applyMobileStartupSelection()
        XCTAssertNil(workspace.spaces[0].selectedTabID)
        XCTAssertEqual(workspace.spaces[0].tabs, [pinned])
        XCTAssertEqual(workspace.selectedSpaceID, workspace.spaces[0].id)
    }

    func testProfileRemovalRespectsWorkspaceOwnershipAndClearsRoutes() throws {
        var workspace = Workspace()
        let profile = try XCTUnwrap(workspace.addProfile(name: "Lab", icon: "🧪", isPrivate: false))
        workspace.websiteProfiles = ["example.test": profile.id]
        let other = try XCTUnwrap(workspace.addSpace(name: "Test", profileID: profile.id, isPrivate: false))
        XCTAssertFalse(workspace.canRemoveProfile(profile.id))
        workspace.deleteSpace(at: try XCTUnwrap(workspace.spaceIndex(other)))
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test")))
        workspace.archivedTabs = [ArchivedTab(tab: tab, spaceID: other, profileID: profile.id)]
        XCTAssertFalse(workspace.removeProfile(profile.id, isImporting: false))
        workspace.clearArchivedTabs(profile: profile.id)
        XCTAssertFalse(workspace.removeProfile(profile.id, isImporting: true))
        XCTAssertTrue(workspace.removeProfile(profile.id, isImporting: false))
        XCTAssertNil(workspace.websiteProfiles)
        XCTAssertEqual(workspace.profiles.count, 1)
        XCTAssertFalse(workspace.canRemoveProfile(workspace.profiles[0].id))
        XCTAssertFalse(workspace.canRemoveProfile(profile.id))
    }

    func testArchiveOnlyUnloadedUnpinnedAndUnselectedTabsFromOptedInProfiles() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let now = Date()
        func tab(_ title: String, pinned: Bool = false) -> AvenTab {
            var result = AvenTab(url: url, title: title, pinned: pinned)
            result.lastVisitedAt = now.addingTimeInterval(-72 * 3600)
            return result
        }
        let selected = tab("Selected")
        let loaded = tab("Loaded")
        let pinned = tab("Pinned", pinned: true)
        let eligible = tab("Unloaded")
        var exempt = tab("Never")
        let profile = try XCTUnwrap(workspace.addProfile(name: "Exempt", icon: nil, isPrivate: false))
        XCTAssertTrue(workspace.updateProfilePreferences(profile.id) { $0.archiveHours = 0 })
        exempt.profileID = profile.id
        workspace.spaces[0].tabs = [eligible, selected, loaded, pinned, exempt]
        workspace.spaces[0].selectedTabID = selected.id
        XCTAssertTrue(workspace.archiveUnloadedTabs(now: now, loaded: [loaded.id]))
        XCTAssertEqual(workspace.spaces[0].tabs, [selected, loaded, pinned, exempt])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, selected.id)
        XCTAssertEqual(workspace.archivedTabs?.map(\.tab.id), [eligible.id])
        XCTAssertFalse(workspace.archiveUnloadedTabs(now: now, loaded: [loaded.id]))
    }

    func testSearchProviderEditorMatchesSharedDuplicatePolicyAndRejectsFragmentPlaceholders() throws {
        var preferences = ProfilePreferences()
        let provider = try XCTUnwrap(
            preferences.validatedProvider("Résumé", address: "https://example.test/search?q=%s", editing: nil))
        preferences.searchProviders = [provider]
        XCTAssertNil(preferences.validatedProvider("resume", address: "https://other.test/{query}", editing: nil))
        let updated = preferences.validatedProvider(
            "Resume", address: "https://other.test/{query}", editing: provider.id)
        XCTAssertEqual(updated?.id, provider.id)
        XCTAssertNil(preferences.validatedProvider("Other", address: "https://example.test/#q={query}", editing: nil))
        XCTAssertNil(preferences.validatedProvider("Other", address: "https://{query}.example.test", editing: nil))
    }
}
