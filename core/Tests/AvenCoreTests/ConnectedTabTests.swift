import AvenCore
import Foundation
import XCTest

final class ConnectedTabTests: XCTestCase {
    private func connections(_ space: AvenSpace) -> [UUID: SidebarRows.Connection] {
        SidebarRows(space: space, manager: false).connections
    }

    func testRepeatedChildrenAndDescendantsKeepSourceOrderAndSelection() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://news.test/"))
        let source = AvenTab(url: url)
        let unrelated = AvenTab(url: url)
        workspace.spaces[0].tabs = [source, unrelated]
        workspace.spaces[0].selectedTabID = source.id
        let profile = workspace.spaces[0].profileID
        let first = UUID()
        let second = UUID()
        for id in [first, second] {
            let adoption = workspace.adoptRendererTab(id, opener: source.id, profile: profile, url: url, title: "Link")
            guard case .adopted = adoption else { return XCTFail("Child was rejected") }
        }
        let duplicate = try XCTUnwrap(workspace.duplicateTab(second, websiteProfile: nil))
        XCTAssertEqual(workspace.spaces[0].selectedTabID, source.id)
        let expected = [source.id, second, duplicate, first, unrelated.id]
        XCTAssertEqual(workspace.spaces[0].tabs.map(\.id), expected)
        let restored = try WorkspaceSnapshot.decode(
            WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        ).workspace.spaces[0]
        XCTAssertEqual(restored.tabs.map(\.id), expected)
        let members = connections(restored)
        XCTAssertNil(members[unrelated.id])
        for (index, id) in expected.prefix(4).enumerated() {
            XCTAssertEqual(members[id]?.index, index)
            XCTAssertEqual(members[id]?.count, 4)
        }
    }

    func testIndependentRunsBreakAndReconnectWithoutAdoptingAnUnrelatedRow() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let first = AvenTab(url: url)
        let second = AvenTab(url: url)
        workspace.spaces[0].tabs = [first, second]
        let child = try XCTUnwrap(workspace.duplicateTab(first.id, websiteProfile: nil))
        let sibling = try XCTUnwrap(workspace.duplicateTab(first.id, websiteProfile: nil))
        let other = try XCTUnwrap(workspace.duplicateTab(second.id, websiteProfile: nil))
        var space = workspace.spaces[0]
        XCTAssertEqual(connections(space)[child]?.count, 3)
        XCTAssertEqual(connections(space)[other]?.count, 2)
        space.tabs.removeFirst()
        XCTAssertEqual(connections(space)[sibling]?.count, 2)
        space.tabs.swapAt(1, 2)
        XCTAssertTrue(connections(space).isEmpty)
        space.tabs.swapAt(1, 2)
        XCTAssertEqual(connections(space)[child]?.index, 1)
        space.tabs.removeFirst()
        XCTAssertNil(connections(space)[child])
    }

    func testSplitSourceUsesVisibleAnchorAndPinCreatesAnOrdinaryTab() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let tabs = (0..<4).map { _ in AvenTab(url: url) }
        var pin = AvenTab(url: url, pinned: true)
        pin.pinnedTitle = "Saved"
        workspace.spaces[0].tabs = tabs + [pin]
        workspace.spaces[0].setSplit([tabs[0].id, tabs[2].id], layout: .sideBySide)
        let copy = try XCTUnwrap(workspace.duplicateTab(tabs[2].id, websiteProfile: nil))
        let pinnedCopy = try XCTUnwrap(workspace.duplicateTab(pin.id, websiteProfile: nil))
        let space = workspace.spaces[0]
        XCTAssertEqual(space.sidebarTabRows.map(\.id), [pinnedCopy, tabs[0].id, copy, tabs[1].id, tabs[3].id])
        XCTAssertEqual(space.tabs.last, pin)
        XCTAssertEqual(connections(space)[copy]?.count, 2)
        XCTAssertNil(connections(space)[pinnedCopy])
    }

    func testChangingProfileRetainsConnectionsWhenTabIdentitiesChange() throws {
        var workspace = Workspace()
        let source = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].tabs = [source]
        workspace.spaces[0].selectedTabID = source.id
        let copy = try XCTUnwrap(workspace.duplicateTab(source.id, websiteProfile: nil))
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        let replaced = workspace.changeSpaceProfile(at: 0, to: other.id)
        XCTAssertEqual(replaced.map(\.0), [source.id, copy])
        let rows = connections(workspace.spaces[0])
        XCTAssertEqual(rows.count, 2)
        for (index, pair) in replaced.enumerated() {
            XCTAssertNotEqual(pair.0, pair.1)
            XCTAssertEqual(rows[pair.1]?.index, index)
        }
    }

    func testMovingBetweenSpacesClearsTheConnection() throws {
        var workspace = Workspace()
        let source = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].tabs = [source]
        let copy = try XCTUnwrap(workspace.duplicateTab(source.id, websiteProfile: nil))
        let target = AvenSpace(name: "Other", profileID: workspace.spaces[0].profileID)
        workspace.spaces.append(target)
        let move = TabTransfer(tabID: copy, destinationID: target.id, placement: .tabs, before: nil, activate: false)
        guard case .ready(let plan) = move.decide(in: workspace, isPrivate: false, hasLivePage: false) else {
            return XCTFail("Expected a valid move")
        }
        let result = try XCTUnwrap(plan.applying(to: workspace, replacementID: UUID(), hasLivePage: false))
        XCTAssertEqual(result.spaces[1].tabs.first?.id, copy)
        XCTAssertNil(result.spaces[1].tabs.first?.connectionID)
        XCTAssertTrue(connections(result.spaces[0]).isEmpty)
    }
}
