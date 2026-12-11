import AvenCore
import Foundation
import XCTest

final class TabOpenerTests: XCTestCase {
    func testOpenerIsSessionOnlyAndBoundToItsWindow() {
        var workspace = Workspace()
        let parent = AvenTab(url: URL(string: "https://example.test/parent")!, pinned: true)
        let child = AvenTab(url: URL(string: "https://example.test/child")!)
        workspace.spaces[0].tabs = [parent, child]
        let session = BrowserSession<Int>(workspace: workspace)
        let window = session.primaryWindowID
        session.recordOpener(forTab: child.id, opener: parent.id, in: window)
        XCTAssertEqual(session.opener(forTab: child.id, in: window), parent.id)
        XCTAssertNil(session.opener(forTab: parent.id, in: window))
        XCTAssertNil(session.opener(forTab: child.id, in: session.openWindow()))
        let restored = BrowserSession<Int>(workspace: workspace)
        XCTAssertNil(restored.opener(forTab: child.id, in: restored.primaryWindowID))
        session.closeWindow(window)
        XCTAssertNil(session.opener(forTab: child.id, in: window))
    }

    func testRemovedPinnedOrReassignedTabsRetireTheirOpener() {
        for change in ["remove", "pin", "profile", "space"] {
            var workspace = Workspace()
            let parent = AvenTab(url: URL(string: "https://example.test/parent")!)
            let child = AvenTab(url: URL(string: "https://example.test/child")!)
            workspace.spaces[0].tabs = [parent, child]
            let session = BrowserSession<Int>(workspace: workspace)
            let window = session.primaryWindowID
            session.recordOpener(forTab: child.id, opener: parent.id, in: window)
            let original = workspace
            switch change {
            case "remove": workspace.spaces[0].tabs.removeFirst()
            case "pin": workspace.spaces[0].tabs[1].pinned = true
            case "profile":
                let profile = AvenProfile(name: "Other")
                workspace.profiles.append(profile)
                workspace.spaces[0].tabs[0].profileID = profile.id
            default:
                var space = AvenSpace(name: "Other", profileID: workspace.spaces[0].profileID)
                space.tabs = [workspace.spaces[0].tabs.removeLast()]
                workspace.spaces.append(space)
            }
            session.updateWorkspace(workspace, in: window)
            XCTAssertNil(session.opener(forTab: child.id, in: window), change)
            session.updateWorkspace(original, in: window)
            XCTAssertNil(session.opener(forTab: child.id, in: window), "Must not revive after \(change)")
        }
    }

    func testInvalidOpenerAndPageRetirementCannotCreateAHistoryEdge() {
        var workspace = Workspace()
        let parent = AvenTab(url: URL(string: "https://example.test/parent")!)
        let child = AvenTab(url: URL(string: "https://example.test/child")!)
        workspace.spaces[0].tabs = [parent, child]
        let session = BrowserSession<Int>(workspace: workspace)
        let window = session.primaryWindowID
        for opener in [child.id, UUID()] {
            session.recordOpener(forTab: child.id, opener: opener, in: window)
            XCTAssertNil(session.opener(forTab: child.id, in: window))
        }
        session.recordOpener(forTab: child.id, opener: parent.id, in: window)
        session.invalidatePage(forTab: parent.id)
        XCTAssertNil(session.opener(forTab: child.id, in: window))
        session.recordOpener(forTab: child.id, opener: parent.id, in: window)
        session.shutdown()
        XCTAssertNil(session.opener(forTab: child.id, in: window))
    }
}
