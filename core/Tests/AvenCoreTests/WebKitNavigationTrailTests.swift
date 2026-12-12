import AvenCore
import Foundation
import XCTest

final class WebKitNavigationTrailTests: XCTestCase {
    func testTrailUsesOnlyExactLiveTabAndProfileAndStaysOutOfPortableData() throws {
        var workspace = Workspace()
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        let profile = workspace.spaces[0].profileID
        let current = try XCTUnwrap(URL(string: "https://current.test/article?q=work"))
        let earlier = try XCTUnwrap(URL(string: "https://earlier.test/"))
        let tab = AvenTab(url: current)
        workspace.spaces[0].tabs = [tab]
        let trail = try XCTUnwrap(WebKitNavigationTrail(profile: profile, addresses: [earlier, current], index: 1))
        XCTAssertTrue(workspace.setWebKitTrail(trail, for: tab.id))
        XCTAssertEqual(workspace.usableWebKitTrail(for: tab, profile: profile)?.step(forward: false)?.current, earlier)
        XCTAssertNil(workspace.usableWebKitTrail(for: tab, profile: other.id))
        XCTAssertNil(workspace.usableWebKitTrail(for: AvenTab(url: current), profile: profile))

        let local = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: false, includeWebKitHistory: true)
        let loaded = try WorkspaceSnapshot.decode(local).workspace
        XCTAssertEqual(loaded.webKitNavigation?[tab.id], trail)
        let portable = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: false)
        XCTAssertNil(try WorkspaceSnapshot.decode(portable).workspace.webKitNavigation)
        XCTAssertNil(try WorkspaceRestorePolicy.prepare(workspace).webKitNavigation)

        XCTAssertTrue(workspace.setWebsiteProfile(other.id, for: "earlier.test", isPrivate: false))
        XCTAssertNil(workspace.usableWebKitTrail(for: tab, profile: profile))
        let rerouted = try WorkspaceSnapshot.encode(
            workspace, includeSessionHistory: false, includeWebKitHistory: true)
        XCTAssertNil(try WorkspaceSnapshot.decode(rerouted).workspace.webKitNavigation)

        var moved = loaded
        moved.spaces[0].tabs[0].profileID = other.id
        XCTAssertNil(moved.usableWebKitTrail(for: moved.spaces[0].tabs[0], profile: other.id))
        XCTAssertNil(moved.usableWebKitTrail(for: moved.spaces[0].tabs[0], profile: profile))

        var closed = loaded
        XCTAssertNotNil(closed.finishClosing(tab, selectNext: true))
        XCTAssertNil(closed.webKitNavigation?[tab.id])
        var disabled = loaded
        XCTAssertNotNil(disabled.updateBrowserPreferences { $0.restoreSession = false })
        XCTAssertNil(disabled.webKitNavigation)
    }

    func testTrailRejectsUnsupportedOrCredentialedDestinationsAndBadCursor() throws {
        let profile = UUID()
        let current = try XCTUnwrap(URL(string: "https://example.test"))
        XCTAssertNil(WebKitNavigationTrail(profile: profile, addresses: [current, current], index: 2))
        for text in ["https://user:pass@example.test", "https://example.test/#different", "file:///temporary/file"] {
            let rejected = try XCTUnwrap(URL(string: text))
            XCTAssertNil(WebKitNavigationTrail(profile: profile, addresses: [rejected, current], index: 1))
        }
    }
}
