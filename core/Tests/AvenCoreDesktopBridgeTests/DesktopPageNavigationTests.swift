import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPageNavigationTests: XCTestCase {
    private typealias Navigation = DesktopPageNavigation
    private typealias Page = Navigation.Page

    private func page(window: UUID = UUID(), tab: UUID = UUID(), profile: UUID = UUID()) -> Page {
        Page(
            identity: .init(window: window, tab: tab, profile: profile, page: UUID(), document: UUID(), epoch: UUID()),
            back: true, forward: true, reload: .reload, opener: nil, admitted: true)
    }

    private func click(_ frame: Navigation.Presentation, _ action: String) -> Data {
        Data("1|\(frame.window.uuidString)|\(frame.token.uuidString)|\(action)".utf8)
    }

    func testPrivateHistoryWithoutWindowsOpenerAndNoPageData() throws {
        var selected = page()
        selected.opener = UUID()
        let owner = Navigation(privateWindowsOwner: selected.identity.window) { selected }
        let first = try XCTUnwrap(owner.present())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? NSDictionary)
        XCTAssertEqual(
            json,
            [
                "version": 1, "window": first.window.uuidString, "token": first.token.uuidString,
                "back": true, "forward": true, "loading": false, "enabled": true,
            ] as NSDictionary)
        XCTAssertEqual(
            owner.resolve(click(first, "back")), .init(identity: selected.identity, destination: .historyBack))
        XCTAssertNil(owner.resolve(click(first, "back")))
        selected.back = false
        let next = try XCTUnwrap(owner.present())
        XCTAssertFalse(next.back)
        XCTAssertNil(owner.resolve(click(next, "back")))
        XCTAssertEqual(owner.resolve(click(next, "forward"))?.destination, .historyForward)
    }

    func testLoadingAndAdmissionAreSeparate() throws {
        var selected = page()
        let owner = Navigation(privateWindowsOwner: selected.identity.window) { selected }
        selected.reload = .stop
        selected.admitted = false
        let blocked = try XCTUnwrap(owner.present())
        XCTAssertTrue(blocked.loading)
        XCTAssertFalse(blocked.enabled || blocked.back || blocked.forward)
        XCTAssertNil(owner.resolve(click(blocked, "stop")))
        selected.admitted = true
        let live = try XCTUnwrap(owner.present())
        XCTAssertTrue(live.enabled && live.loading)
        XCTAssertNil(owner.resolve(click(live, "reload")))
        XCTAssertEqual(owner.resolve(click(live, "stop"))?.destination, .stop)
        selected.reload = .unavailable
        let blank = try XCTUnwrap(owner.present())
        XCTAssertFalse(blank.enabled || blank.loading)
        XCTAssertTrue(blank.forward)
        XCTAssertNil(owner.resolve(click(blank, "reload")))
    }

    func testRetainedRetryAndChangedCapabilities() throws {
        var selected = page()
        let owner = Navigation(privateWindowsOwner: selected.identity.window) { selected }
        let entry = UUID()
        selected.reload = .retryInitial(entry)
        let retry = try XCTUnwrap(owner.present())
        XCTAssertEqual(owner.resolve(click(retry, "reload"))?.destination, .retryInitial(entry))
        let saved = selected
        let changes: [(inout Page) -> Void] = [
            { $0.reload = .retryInitial(UUID()) }, { $0.reload = .reload }, { $0.reload = .stop },
            { $0.admitted = false }, { $0.forward = false }, { $0.reload = .unavailable },
        ]
        for change in changes {
            let frame = try XCTUnwrap(owner.present())
            change(&selected)
            XCTAssertNil(owner.resolve(click(frame, "reload")))
            selected = saved
            XCTAssertNil(owner.resolve(click(frame, "reload")))
        }
    }

    func testSameTabIdentityChangesAndLostPage() throws {
        var selected = page()
        let old = selected.identity
        var available = true
        let owner = Navigation(privateWindowsOwner: old.window) { available ? selected : nil }
        for i in 0..<6 {
            let frame = try XCTUnwrap(owner.present())
            selected.identity = .init(
                window: i == 0 ? UUID() : old.window, tab: i == 1 ? UUID() : old.tab,
                profile: i == 2 ? UUID() : old.profile, page: i == 3 ? UUID() : old.page,
                document: i == 4 ? UUID() : old.document,
                epoch: i == 5 ? UUID() : old.epoch)
            XCTAssertNil(owner.resolve(click(frame, "reload")))
            selected.identity = old
        }
        let frame = try XCTUnwrap(owner.present())
        available = false
        XCTAssertNil(owner.present())
        available = true
        XCTAssertNil(owner.resolve(click(frame, "reload")))
    }

    func testReplacementRetirementAndStrictWire() throws {
        let selected = page()
        let owner = Navigation(privateWindowsOwner: selected.identity.window) { selected }
        let old = try XCTUnwrap(owner.present())
        let next = try XCTUnwrap(owner.present())
        XCTAssertNil(owner.resolve(click(old, "reload")))
        for action in ["Reload", "reload|", "reload\0", "reload\n", "", String(repeating: "a", count: 90)] {
            XCTAssertNil(owner.resolve(click(next, action)))
        }
        XCTAssertNil(owner.resolve(Data([255])))
        XCTAssertNil(owner.resolve(Data("1|\(UUID())|\(next.token)|reload".utf8)))
        XCTAssertEqual(owner.resolve(click(next, "reload"))?.destination, .reload)
        let retired = try XCTUnwrap(owner.present())
        owner.retire()
        XCTAssertNil(owner.resolve(click(retired, "reload")))
    }

    func testSessionOpenerHistoryPinningAndSelection() throws {
        for privateWindow in [false, true] {
            var workspace = Workspace()
            var parent = AvenTab(url: URL(string: "https://parent.test")!)
            parent.pinned = true
            let tab = AvenTab(url: URL(string: "https://child.test")!)
            workspace.spaces[0].tabs = [parent, tab]
            workspace.spaces[0].selectedTabID = tab.id
            let session = BrowserSession<UUID>(workspace: workspace, isPrivate: privateWindow)
            let window = session.primaryWindowID
            var selected = page(window: window, tab: tab.id, profile: workspace.spaces[0].profileID)
            selected.opener = parent.id
            selected.back = false
            let owner = Navigation(window: window, session: session, privateWindow: privateWindow) { selected }
            XCTAssertFalse(try XCTUnwrap(owner.present()).back)
            session.recordOpener(forTab: tab.id, opener: parent.id, in: window)
            let frame = try XCTUnwrap(owner.present())
            XCTAssertEqual(owner.resolve(click(frame, "back"))?.destination, .requestReturn(parent.id))
            selected.back = true
            let history = try XCTUnwrap(owner.present())
            XCTAssertEqual(owner.resolve(click(history, "back"))?.destination, .historyBack)
            selected.back = false
            let stale = try XCTUnwrap(owner.present())
            workspace.spaces[0].tabs[1].pinned = true
            session.updateWorkspace(workspace, in: window)
            XCTAssertNil(owner.resolve(click(stale, "back")))
            XCTAssertFalse(try XCTUnwrap(owner.present()).back)
            workspace.spaces[0].tabs[1].pinned = false
            session.updateWorkspace(workspace, in: window)
            XCTAssertFalse(try XCTUnwrap(owner.present()).back)
            let before = try XCTUnwrap(owner.present())
            XCTAssertTrue(session.selectTab(parent.id, in: window, visitedAt: Date(timeIntervalSince1970: 100)))
            XCTAssertNil(owner.resolve(click(before, "forward")))
            XCTAssertNil(owner.present())
        }
    }

    func testRetirementDuringRead() throws {
        let selected = page()
        var invalidate: (() -> Void)?
        let owner = Navigation(privateWindowsOwner: selected.identity.window) {
            invalidate?()
            return selected
        }
        let frame = try XCTUnwrap(owner.present())
        invalidate = { [weak owner] in owner?.retire() }
        XCTAssertNil(owner.resolve(click(frame, "forward")))
        XCTAssertNil(owner.present())
    }

    func testClosedSessionWindowAndMismatchedProfile() throws {
        var workspace = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test")))
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let session = BrowserSession<UUID>(workspace: workspace)
        let window = session.openWindow()
        XCTAssertTrue(session.selectTab(tab.id, in: window, visitedAt: Date(timeIntervalSince1970: 100)))
        var selected = page(window: window, tab: tab.id)
        let owner = Navigation(window: window, session: session, privateWindow: false) { selected }
        XCTAssertNil(owner.present())
        selected = page(window: window, tab: tab.id, profile: workspace.spaces[0].profileID)
        let frame = try XCTUnwrap(owner.present())
        session.closeWindow(window)
        XCTAssertNil(owner.resolve(click(frame, "forward")))
        XCTAssertNil(owner.present())
    }

    func testRustFixtures() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("platforms/desktop/nav-view/tests/fixtures/navigation-v1.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: { $0.isNewline })
        XCTAssertEqual(lines.count, 4)
        let window = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"))
        var selected = page(window: window)
        let owner = Navigation(privateWindowsOwner: window) { selected }
        for (index, line) in lines.enumerated() {
            selected.back = index == 0
            selected.forward = index == 1
            selected.reload = index == 0 ? .reload : index == 3 ? .unavailable : .stop
            selected.admitted = index != 2
            let frame = try XCTUnwrap(owner.present())
            let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
            let data = try JSONEncoder().encode(frame)
            var actual = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(actual["token"] as? String, frame.token.uuidString)
            actual["token"] = expected["token"]
            XCTAssertEqual(actual as NSDictionary, expected)
        }
    }
}
