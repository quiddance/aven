import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandSubmissionTests: XCTestCase {
    private struct Fixture {
        let owner: DesktopWorkspace
        let state: DesktopSidebarState
        let root: DesktopWindowTransfer
        let bar: DesktopCommandBar

        func event(frequent: Bool = false, matching: (DesktopCommandRows.Row) -> Bool = { _ in true }) throws -> Data {
            var data = Data()
            XCTAssertTrue(
                root.present(state, find: nil, bar: bar) {
                    data = $0; return true
                })
            let rows = try XCTUnwrap(bar.projectedRows(includeFrequent: true))
            let index = try XCTUnwrap((frequent ? rows.frequent : rows.list).firstIndex(where: matching))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let content = try XCTUnwrap(frame["content"] as? [String: Any])
            let commands = try XCTUnwrap(content["commands"] as? [String: Any])
            let projected = try XCTUnwrap(commands["state"] as? [String: Any])
            let group = try XCTUnwrap(projected[frequent ? "frequent" : "list"] as? [[String: Any]])
            let row = try XCTUnwrap(group.dropFirst(index).first)
            let payload = try JSONSerialization.data(
                withJSONObject: [
                    "handle": try XCTUnwrap(row["handle"]), "kind": frequent ? "frequent" : "result",
                    "revision": try XCTUnwrap(commands["revision"]), "session": try XCTUnwrap(commands["session"]),
                    "version": 1,
                ], options: .sortedKeys)
            return try JSONSerialization.data(
                withJSONObject: [
                    "kind": "commands", "payload": String(decoding: payload, as: UTF8.self), "revision": root.revision,
                    "window": state.windowID.uuidString, "space": state.spaceID.uuidString, "version": 1,
                ], options: .sortedKeys)
        }

        func reject(_ bytes: Data, bar other: DesktopCommandBar? = nil) {
            XCTAssertFalse(
                root.submitCommand(
                    bytes, state: state, bar: other ?? bar,
                    admit: { _ in
                        XCTFail(); return true
                    }
                ) { _, _, _ in XCTFail() })
        }
    }

    private func fixture(split: Bool = false, protected: Bool = false) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var model = Workspace()
        var preferences = ProfilePreferences()
        preferences.searchProviders = [
            try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/?q={query}"))
        ]
        model.profiles[0].preferences = preferences
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://current.test/")))
        let other = AvenTab(url: try XCTUnwrap(URL(string: "https://another.test/")), title: "Example destination")
        model.spaces[0].tabs = [tab, other]
        model.spaces[0].selectedTabID = tab.id
        if protected {
            model.version = 2
            model.spaces[0].protection = .init(method: .password)
        }
        try JSONEncoder().encode(model).write(to: path)
        let owner = try DesktopWorkspace(path: path.path, supportsProtection: protected)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
        if protected {
            try owner.enableProtection()
            let request = try owner.beginSpaceAuthentication(in: nil, space: state.spaceID)
            try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
        }
        return Fixture(
            owner: owner, state: state, root: DesktopWindowTransfer(owner: owner, window: state.windowID),
            bar: try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: split)))
    }

    func testFrequentAfterDocumentConsumesBeforeDelivery() throws {
        let f = try fixture()
        XCTAssertTrue(f.bar.enableNewDocument())
        let request = try XCTUnwrap(f.bar.beginHistory())
        let url = "https://example.test/news"
        let match = try XCTUnwrap(HistoryMatch(snapshot: ["url": url, "title": "News", "visited": 1.0]))
        XCTAssertTrue(
            f.bar.finishHistory(token: request.token, profile: request.profile, count: 1, counted: true) { _ in match })
        let document = try f.event { $0.id.target == .newDocument }
        XCTAssertTrue(
            f.root.submitCommand(document, state: f.state, bar: f.bar, admit: { $0 == .newDocument }) { _, kind, _ in
                XCTAssertEqual(kind, .newDocument)
            })
        let bytes = try f.event(frequent: true)
        for _ in 0..<2 {
            guard case .command(.frequent(match.id)) = f.root.resolve(bytes, state: f.state) else { return XCTFail() }
        }
        XCTAssertTrue(
            f.root.submitCommand(
                bytes, state: f.state, bar: f.bar,
                admit: { target in
                    f.reject(bytes)
                    return target == .frequent(match.id)
                }
            ) { _, kind, value in
                XCTAssertEqual(kind, .navigate)
                XCTAssertEqual(value, url)
                XCTAssertNil(f.root.resolve(bytes, state: f.state))
                f.reject(bytes)
            })
        f.reject(bytes)
    }

    func testProviderOnlyMutatesAfterCurrentAdmission() throws {
        let f = try fixture()
        f.bar.setQuery("Docs")
        func provider(_ row: DesktopCommandRows.Row) -> Bool {
            if case .provider = row.id.target { return true }
            return false
        }
        let bytes = try f.event(matching: provider)
        for replace in [false, true] {
            XCTAssertFalse(
                f.root.submitCommand(
                    bytes, state: f.state, bar: f.bar,
                    admit: { _ in
                        if replace { XCTAssertTrue(f.root.present(f.state, find: nil, bar: f.bar) { _ in true }) }
                        return replace
                    }
                ) { _, _, _ in XCTFail() })
            XCTAssertNil(f.bar.providerName)
        }
        f.reject(bytes)
        let fresh = try f.event(matching: provider)
        XCTAssertTrue(
            f.root.submitCommand(fresh, state: f.state, bar: f.bar, admit: { _ in true }) { _, kind, value in
                XCTAssertEqual(kind, .provider)
                XCTAssertEqual(value, "Docs")
            })
        XCTAssertEqual(f.bar.providerName, "Docs")
    }

    func testSameVisibleRowsWithChangedSearchDestination() throws {
        let f = try fixture()
        f.bar.setQuery("coffee")
        let request = try XCTUnwrap(f.bar.beginHistory())
        func change(_ url: URL) -> Bool {
            f.bar.setNativeSearch(
                profile: request.profile, query: "coffee", state: 1, suggestions: false, epoch: 1, urls: ["coffee": url]
            )
        }
        let second = try XCTUnwrap(URL(string: "https://search.test/second"))
        XCTAssertTrue(try change(XCTUnwrap(URL(string: "https://search.test/first"))))
        let bytes = try f.event()
        let rows = f.bar.projectedRows()
        XCTAssertFalse(
            f.root.submitCommand(
                bytes, state: f.state, bar: f.bar,
                admit: { _ in
                    XCTAssertTrue(change(second))
                    XCTAssertEqual(rows, f.bar.projectedRows())
                    return true
                }
            ) { _, _, _ in XCTFail() })
        f.reject(bytes)
        let fresh = try f.event()
        XCTAssertTrue(
            f.root.submitCommand(fresh, state: f.state, bar: f.bar, admit: { $0 == .navigation }) { _, _, value in
                XCTAssertEqual(value, second.absoluteString)
            })
    }

    func testDisabledActionWrongOwnerAndStaleContext() throws {
        let f = try fixture()
        XCTAssertTrue(f.bar.configureCatalog(.all))
        f.bar.setQuery(">")
        f.reject(try f.event { !$0.enabled })
        let target = DesktopCommandRows.Target.action(.command(.downloads))
        let bytes = try f.event { $0.id.target == target }
        f.reject(bytes, bar: try fixture().bar)
        XCTAssertTrue(
            f.root.submitCommand(bytes, state: f.state, bar: f.bar, admit: { $0 == target }) { _, kind, _ in
                XCTAssertEqual(kind, .action)
            })
        let stale = try f.event { $0.id.target == target }
        try f.owner.mutate { $0.spaces[0].name = "Changed" }
        f.reject(stale)
    }

    func testBrowseAndOpenTabUseExplicitTargets() throws {
        let f = try fixture()
        XCTAssertTrue(f.bar.configureCatalog(.all))
        let browse = try f.event { $0.id.target == .browse }
        XCTAssertTrue(
            f.root.submitCommand(browse, state: f.state, bar: f.bar, admit: { $0 == .browse }) { _, kind, value in
                XCTAssertEqual(kind, .browse)
                XCTAssertEqual(value, ">")
            })
        f.bar.setQuery("Example destination")
        let bytes = try f.event { row in
            if case .openTab = row.id.target { return true }
            return false
        }
        XCTAssertTrue(
            f.root.submitCommand(bytes, state: f.state, bar: f.bar, admit: { _ in true }) { target, kind, value in
                guard case .openTab(let id) = target else { return XCTFail() }
                XCTAssertEqual(kind, .selectTab)
                XCTAssertEqual(value, id.uuidString)
            })
    }

    func testDedicatedRoutesExcluded() throws {
        let f = try fixture(split: true)
        f.bar.setQuery("https://other.test/")
        f.reject(try f.event())
        let normal = try fixture()
        XCTAssertFalse(normal.bar.supportsSubmission(of: .folio(UUID(), generation: UUID())))
    }

    #if !os(Windows)
        func testAccessRevocationInvalidatesEvent() throws {
            let f = try fixture(protected: true)
            XCTAssertTrue(f.bar.enableNewDocument())
            let bytes = try f.event()
            try f.owner.lockProtectedSpace(f.state.spaceID)
            f.reject(bytes)
            let request = try f.owner.beginSpaceAuthentication(in: nil, space: f.state.spaceID)
            try f.owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            f.reject(bytes)
        }
    #endif
}
