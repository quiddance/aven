import AppKit
import AvenBridge
import XCTest
@testable import AvenKit

final class OpenerNavigationTests: XCTestCase {
    @MainActor
    private func withTabs(_ body: (AvenStore, TestEngine, UUID, TestPage) -> Void) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        store.navigate("https://example.test/parent")
        let parent = store.selectedTab!.id
        let child = TestPage(UUID().uuidString)
        child.url = URL(string: "https://example.test/child")!
        store.didCreatePage(
            child, profile: store.space.profileID.uuidString, opener: parent.uuidString, foreground: false)
        body(store, engine, parent, child)
    }

    func testNewBackgroundSiblingAndDuplicateStayBesideTheirOwnSource() async {
        await MainActor.run {
            withTabs { store, _, parent, child in
                let sibling = TestPage(UUID().uuidString)
                let original = store.selectedPage
                store.didCreatePage(
                    sibling, profile: store.space.profileID.uuidString, opener: parent.uuidString, foreground: false)
                XCTAssertEqual(store.selectedTab?.id, parent)
                XCTAssertTrue(store.selectedPage === original)
                XCTAssertEqual(
                    store.space.tabs.map(\.id.uuidString), [parent.uuidString, sibling.identifier, child.identifier])
                let copy = store.duplicateTab(parent)
                guard let copy, store.space.tabs.count == 4 else { return XCTFail("Duplicate missing") }
                XCTAssertEqual(store.selectedTab?.id, copy)
                XCTAssertEqual(store.space.tabs[1].id, copy)
                XCTAssertFalse(store.canGoBack)
                XCTAssertEqual(store.space.tabs[2].id.uuidString, sibling.identifier)
                store.selectTab(store.space.tabs[2].id)
                XCTAssertTrue(store.canGoBack)
            }
        }
    }

    func testBackUsesChildHistoryThenClosesAndReturnsToItsOpener() async {
        await MainActor.run {
            withTabs { store, engine, parent, child in
                let id = UUID(uuidString: child.identifier)!
                let original = store.selectedPage
                XCTAssertEqual(store.selectedTab?.id, parent)
                XCTAssertFalse(store.canGoBack)
                store.selectTab(id)
                XCTAssertTrue(store.canGoBack)
                child.canGoBack = true
                store.performCommand(.back)
                XCTAssertEqual(child.backNavigations, 1)
                XCTAssertEqual(store.selectedTab?.id, id)
                XCTAssertTrue(engine.closed.isEmpty)
                child.canGoBack = false
                store.performCommand(.back)
                XCTAssertNil(store.tab(id))
                XCTAssertEqual(store.selectedTab?.id, parent)
                XCTAssertTrue(store.selectedPage === original)
                XCTAssertEqual(engine.closed, [child.identifier])
                XCTAssertEqual(store.workspace.archivedTabs?.last?.tab.id, id)
            }
        }
    }

    func testBackgroundToastSelectsItsExistingPageAndDismisses() async {
        await MainActor.run {
            withTabs { store, engine, parent, child in
                let notification = store.toast!
                XCTAssertEqual(notification.tabID?.uuidString, child.identifier)
                XCTAssertEqual(store.selectedTab?.id, parent)
                store.librarySection = .downloads
                store.activateToast(notification.id)
                XCTAssertEqual(store.selectedTab?.id.uuidString, child.identifier)
                XCTAssertTrue(store.selectedPage === child)
                XCTAssertNil(store.librarySection)
                XCTAssertNil(store.toast)
                XCTAssertTrue(engine.closed.isEmpty)
            }
        }
    }

    func testOldOrUnavailableToastCannotSwitchTabs() async {
        await MainActor.run {
            for change in ["replace", "dismiss", "close", "remove"] {
                withTabs { store, _, parent, child in
                    let notification = store.toast!
                    let id = UUID(uuidString: child.identifier)!
                    switch change {
                    case "replace": store.showToast("Link copied")
                    case "dismiss": store.dismissToast(notification.id)
                    case "close":
                        store.closeTab(id)
                        XCTAssertNil(store.toast)
                    default: store.workspace.spaces[0].tabs.removeAll { $0.id == id }
                    }
                    store.activateToast(notification.id)
                    XCTAssertEqual(store.selectedTab?.id, parent, change)
                    if change == "replace" {
                        XCTAssertEqual(store.toast?.message, "Link copied")
                        store.activateToast(store.toast!.id)
                        XCTAssertEqual(store.selectedTab?.id, parent)
                        XCTAssertNotNil(store.toast)
                    } else {
                        XCTAssertNil(store.toast)
                    }
                }
            }
        }
    }

    func testVetoPreservesTheChildAndAllowsALaterBack() async {
        await MainActor.run {
            withTabs { store, engine, parent, child in
                let id = UUID(uuidString: child.identifier)!
                store.selectTab(id)
                child.allowsClose = false
                store.performCommand(.back)
                XCTAssertEqual(store.selectedTab?.id, id)
                XCTAssertNotNil(store.tab(id))
                XCTAssertTrue(engine.closed.isEmpty)
                XCTAssertTrue(store.canGoBack)
                child.allowsClose = true
                store.performCommand(.back)
                XCTAssertEqual(store.selectedTab?.id, parent)
                XCTAssertNil(store.tab(id))
            }
        }
    }

    func testPendingBackDoesNotCloseAfterSelectionHistoryOrOpenerChanges() async {
        await MainActor.run {
            for change in ["selection", "history", "opener", "page"] {
                withTabs { store, engine, parent, child in
                    let id = UUID(uuidString: child.identifier)!
                    store.selectTab(id)
                    var answer: (@Sendable (Bool) -> Void)?
                    child.closeRequest = { answer = $0 }
                    store.performCommand(.back)
                    XCTAssertNotNil(answer)
                    switch change {
                    case "selection": store.selectTab(parent)
                    case "history": child.canGoBack = true
                    case "opener": store.closeTab(parent)
                    default: store.pages[id] = TestPage(child.identifier)
                    }
                    answer?(true)
                    XCTAssertNotNil(store.tab(id), change)
                    XCTAssertFalse(engine.closed.contains(child.identifier), change)
                }
            }
        }
    }

    func testIndependentAndPinnedTabsAreNotClosedByBack() async {
        await MainActor.run {
            withTabs { store, engine, parent, child in
                store.performCommand(.back)
                XCTAssertNotNil(store.tab(parent))
                let id = UUID(uuidString: child.identifier)!
                store.selectTab(id)
                store.togglePin(id)
                XCTAssertFalse(store.canGoBack)
                store.performCommand(.back)
                XCTAssertNotNil(store.tab(id))
                XCTAssertTrue(engine.closed.isEmpty)
            }
        }
    }

    func testNestedForegroundTabsReturnOneOpenerAtATime() async {
        await MainActor.run {
            withTabs { store, _, parent, child in
                let id = UUID(uuidString: child.identifier)!
                let nested = TestPage(UUID().uuidString)
                nested.url = URL(string: "https://example.test/nested")!
                store.didCreatePage(
                    nested, profile: store.space.profileID.uuidString, opener: child.identifier, foreground: true)
                XCTAssertEqual(store.selectedPage?.identifier, nested.identifier)
                store.performCommand(.back)
                XCTAssertEqual(store.selectedTab?.id, id)
                store.performCommand(.back)
                XCTAssertEqual(store.selectedTab?.id, parent)
                XCTAssertFalse(store.canGoBack)
            }
        }
    }

    func testClosingPinnedOpenerDoesNotLeaveAStaleReturn() async {
        await MainActor.run {
            withTabs { store, _, parent, child in
                store.togglePin(parent)
                let id = UUID(uuidString: child.identifier)!
                store.selectTab(id)
                XCTAssertTrue(store.canGoBack)
                store.closeTab(parent)
                XCTAssertNotNil(store.tab(parent))
                XCTAssertFalse(store.canGoBack)
                store.performCommand(.back)
                XCTAssertEqual(store.selectedTab?.id, id)
                XCTAssertNotNil(store.tab(id))
            }
        }
    }
}
