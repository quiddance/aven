import AppKit
import AvenKit
import XCTest
@testable import AvenUI

final class CommandBarSplitTests: XCTestCase {
    @MainActor
    func testOnlyOptionReturnAddsASplitIgnoringDeviceFlags() {
        XCTAssertTrue(CommandBar.addsSplit(.option))
        XCTAssertTrue(CommandBar.addsSplit([.option, .capsLock, .numericPad, .function]))
        for flags: NSEvent.ModifierFlags in [
            [], .command, .shift, [.option, .command], [.option, .shift], [.option, .control],
        ] {
            XCTAssertFalse(CommandBar.addsSplit(flags))
        }
    }

    @MainActor
    func testURLSearchHistoryClosedAndSuggestionResultsAddAPaneInRegularAndPrivateWindows() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/destination"))
        let history = try XCTUnwrap(HistoryMatch(snapshot: ["url": url.absoluteString, "visited": 1234.0]))
        let cases: [(CommandBarResult, String)] = [
            (.navigation, url.absoluteString), (.navigation, "search words"),
            (.history(history), "history"), (.closed(AvenTab(url: url)), "closed"),
            (.suggestion("suggested words"), "suggested"),
        ]
        for isPrivate in [false, true] {
            for (item, query) in cases {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: directory) }
                let store = AvenStore(
                    engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
                    privateProfile: isPrivate ? AvenProfile(name: "Private") : nil)
                defer { store.shutdown() }
                store.navigate("https://example.test/original")
                let original = try XCTUnwrap(store.selectedTab)
                store.showCommandBar()
                var workflow = CommandBarSession()
                workflow.query = query
                XCTAssertNil(
                    CommandBar.submit(item, workflow: &workflow, store: store, canNavigate: true, addingSplit: true))
                XCTAssertEqual(store.visibleTabIDs.count, 2)
                XCTAssertEqual(store.visibleTabIDs.first, original.id)
                XCTAssertEqual(store.tab(original.id)?.url, original.url)
                XCTAssertNotEqual(store.selectedTab?.id, original.id)
                XCTAssertEqual(store.space.tabs.count, 2)
                XCTAssertFalse(store.commandBarPresented)
                try store.workspace.validate()
            }
        }
    }

    @MainActor
    func testExistingResultJoinsTheSplitWithoutDuplicatingIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/one")
        let existing = try XCTUnwrap(store.selectedTab)
        store.navigate("https://example.test/two")
        let anchor = try XCTUnwrap(store.selectedTab)
        store.showCommandBar()
        var workflow = CommandBarSession()
        XCTAssertNil(
            CommandBar.submit(.tab(existing), workflow: &workflow, store: store, canNavigate: true, addingSplit: true))
        XCTAssertEqual(store.visibleTabIDs, [anchor.id, existing.id])
        XCTAssertEqual(store.space.tabs.count, 2)
        XCTAssertFalse(store.commandBarPresented)
    }

    @MainActor
    func testFullSplitPreservesQuerySelectionTabsAndCommandBarThenAllowsOrdinaryReturn() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/one")
        for number in 2...4 { store.navigate("https://example.test/\(number)", addingSplit: true) }
        let members = store.visibleTabIDs
        let tabs = store.space.tabs
        let selected = store.selectedTab?.id
        store.showCommandBar()
        var workflow = CommandBarSession()
        workflow.query = "https://example.test/fifth"
        workflow.selectedIndex = 2
        XCTAssertEqual(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: true),
            "Split View is full (4 pages). Remove a pane to add another.")
        XCTAssertEqual(workflow.query, "https://example.test/fifth")
        XCTAssertEqual(workflow.selectedIndex, 2)
        XCTAssertTrue(store.commandBarPresented)
        XCTAssertEqual(store.space.tabs, tabs)
        XCTAssertEqual(store.visibleTabIDs, members)
        XCTAssertEqual(store.selectedTab?.id, selected)
        store.navigate(workflow.query, addingSplit: true)
        XCTAssertEqual(store.space.tabs, tabs, "Direct callers must also refuse before appending a fifth tab")
        XCTAssertTrue(store.commandBarPresented)
        XCTAssertNil(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: false))
        XCTAssertEqual(store.space.tabs.count, 5)
        XCTAssertEqual(store.visibleTabIDs.count, 1)
        XCTAssertFalse(store.commandBarPresented)
        try store.workspace.validate()
    }

    @MainActor
    func testLocationSubmissionAddsANewPaneAndDedicatedSplitModeStillAcceptsReturn() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/original")
        let original = try XCTUnwrap(store.selectedTab)
        store.showCommandBar(editCurrent: true)
        var workflow = CommandBarSession()
        workflow.query = "https://example.test/new"
        XCTAssertNil(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: true))
        XCTAssertEqual(store.tab(original.id)?.url, original.url)
        XCTAssertEqual(store.visibleTabIDs.count, 2)
        store.showCommandBar(addingSplit: true)
        workflow.query = "https://example.test/third"
        XCTAssertNil(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: false))
        XCTAssertEqual(store.visibleTabIDs.count, 3)
        XCTAssertFalse(store.commandBarPresented)
    }

    @MainActor
    func testNoPageRefusesSplitButProviderSelectionAndInvalidInputRemainAvailable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.showCommandBar()
        var workflow = CommandBarSession()
        workflow.query = "example.test"
        XCTAssertEqual(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: true),
            "Open a page before creating a split.")
        XCTAssertTrue(store.space.tabs.isEmpty)
        XCTAssertTrue(store.commandBarPresented)
        XCTAssertNil(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: false, addingSplit: true))
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://example.test/?q={query}"))
        XCTAssertNil(
            CommandBar.submit(
                .provider(provider), workflow: &workflow, store: store, canNavigate: true, addingSplit: true))
        XCTAssertEqual(workflow.provider, provider)
        XCTAssertEqual(workflow.query, "")
        workflow.query = "custom search"
        store.navigate("https://example.test/original")
        store.showCommandBar()
        XCTAssertNil(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: true))
        XCTAssertEqual(store.visibleTabIDs.count, 2)
        XCTAssertEqual(store.selectedTab?.url, provider.url(for: "custom search"))
    }

    @MainActor
    func testDedicatedSplitIntentDoesNotDisappearWhenCapacityChangesWhileTyping() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for number in 1...4 { store.navigate("https://example.test/\(number)") }
        let ids = store.space.tabs.map(\.id)
        store.showCommandBar(addingSplit: true)
        store.applySplit(ids, layout: .grid, focus: ids[0])
        XCTAssertTrue(store.commandBarAddsSplit)
        var workflow = CommandBarSession()
        workflow.query = "https://example.test/fifth"
        XCTAssertNotNil(
            CommandBar.submit(.navigation, workflow: &workflow, store: store, canNavigate: true, addingSplit: false))
        XCTAssertEqual(store.space.tabs.count, 4)
        XCTAssertTrue(store.commandBarPresented)
    }
}
