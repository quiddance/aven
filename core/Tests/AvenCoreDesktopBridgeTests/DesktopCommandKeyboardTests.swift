import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandKeyboardTests: XCTestCase {
    private typealias Event = DesktopCommandKeyboard

    private struct Fixture {
        let owner: DesktopWorkspace
        let root: DesktopWindowTransfer
        let state: DesktopSidebarState
        let bar: DesktopCommandBar

        func show(_ key: Event.Key = .enter, alt: Bool = false, shift: Bool = false) throws -> Event {
            var data = Data()
            XCTAssertTrue(
                root.present(state, find: nil, bar: bar) {
                    data = $0; return true
                })
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let content = try XCTUnwrap(frame["content"] as? [String: Any])
            let commands = try XCTUnwrap(content["commands"] as? [String: Any])
            let session = try XCTUnwrap(commands["session"] as? String)
            return Event(
                window: state.windowID, space: state.spaceID, rootRevision: root.revision,
                session: try XCTUnwrap(UUID(uuidString: session)),
                revision: try XCTUnwrap(commands["revision"] as? UInt64), generation: 1,
                key: key, shift: shift, control: false, alt: alt, command: false)
        }

        func reject(_ event: Event, _ draft: String, other: DesktopCommandBar? = nil) {
            XCTAssertFalse(
                root.submitKeyboard(
                    event, state: state, bar: other ?? bar,
                    editor: {
                        .init(generation: 1, draft: draft, focused: true, composing: false, completionPending: false)
                    },
                    admit: { _ in
                        XCTFail(); return true
                    }
                ) { _, _, _ in XCTFail() })
        }
    }

    private func fixture(split: Bool = false) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var preferences = ProfilePreferences()
        preferences.searchProviders = [
            try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/?q={query}"))
        ]
        workspace.profiles[0].preferences = preferences
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://current.test/")))
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: split))
        return Fixture(
            owner: owner, root: DesktopWindowTransfer(owner: owner, window: state.windowID),
            state: state, bar: bar)
    }

    private func editor(
        _ draft: String = "Docs", generation: UInt64 = 1, focused: Bool = true,
        composing: Bool = false, completion: Bool = false
    ) -> Event.Editor {
        .init(
            generation: generation, draft: draft, focused: focused, composing: composing, completionPending: completion)
    }

    func testCanonicalReplacementRequiresCurrentDraftBytes() throws {
        let f = try fixture()
        let previous = "caf\u{e9}"
        let current = "cafe\u{301}"
        f.bar.setEditorQuery(previous)
        let stale = try f.show()
        f.bar.setEditorQuery(current)
        f.reject(stale, previous)
        let fresh = try f.show()
        f.reject(fresh, previous)
        XCTAssertTrue(
            f.root.submitKeyboard(
                fresh, state: f.state, bar: f.bar, editor: { self.editor(current) },
                admit: { $0 == .navigation }
            ) { _, kind, _ in XCTAssertEqual(kind, .navigate) })
        f.reject(fresh, current)
    }

    func testDefaultReturnAndMovedSelectionUseDistinctCurrentTargets() throws {
        let f = try fixture()
        f.bar.setEditorQuery("Docs")
        let first = try f.show()
        XCTAssertTrue(
            f.root.submitKeyboard(
                first, state: f.state, bar: f.bar, editor: { self.editor() },
                admit: { target in
                    f.reject(first, "Docs")
                    return target == .navigation
                }
            ) { _, kind, _ in
                XCTAssertEqual(kind, .navigate)
                f.reject(first, "Docs")
            })
        f.reject(first, "Docs")
        let old = try f.show()
        f.bar.moveSelection(1)
        f.reject(old, "Docs")
        let moved = try f.show()
        XCTAssertTrue(
            f.root.submitKeyboard(
                moved, state: f.state, bar: f.bar, editor: { self.editor() },
                admit: { _ in true }
            ) { target, kind, value in
                guard case .provider = target else { return XCTFail() }
                XCTAssertEqual(kind, .provider)
                XCTAssertEqual(value, "Docs")
            })
        XCTAssertEqual(f.bar.providerName, "Docs")
    }

    func testProviderTabRequiresFreshEditorAndCurrentAdmission() throws {
        let f = try fixture()
        f.bar.setEditorQuery("Docs")
        let event = try f.show(.tab)
        for facts: Event.Editor? in [
            nil, editor(generation: 0), editor(focused: false),
            editor(composing: true), editor(completion: true), editor("Other"),
        ] {
            XCTAssertFalse(
                f.root.submitKeyboard(
                    event, state: f.state, bar: f.bar, editor: { facts },
                    admit: { _ in
                        XCTFail(); return true
                    }
                ) { _, _, _ in XCTFail() })
        }
        for approved in [false, true] {
            var focused = true
            XCTAssertFalse(
                f.root.submitKeyboard(
                    event, state: f.state, bar: f.bar,
                    editor: { self.editor(focused: focused) },
                    admit: { _ in
                        focused = false; return approved
                    }
                ) { _, _, _ in XCTFail() })
            XCTAssertNil(f.bar.providerName)
        }
        XCTAssertTrue(
            f.root.submitKeyboard(
                event, state: f.state, bar: f.bar, editor: { self.editor() },
                admit: { target in
                    guard case .provider = target else { return false }
                    return true
                }
            ) { _, kind, _ in XCTAssertEqual(kind, .provider) })
        XCTAssertEqual(f.bar.providerName, "Docs")
        f.reject(event, "Docs")
    }

    func testModifiersDisabledAndUnsupportedRoutes() throws {
        let f = try fixture()
        f.bar.setEditorQuery("Docs")
        f.reject(try f.show(.tab, shift: true), "Docs")
        f.reject(try f.show(alt: true), "Docs")
        XCTAssertTrue(
            f.root.submitKeyboard(
                try f.show(alt: true, shift: true), state: f.state, bar: f.bar,
                editor: { self.editor() }, admit: { $0 == .navigation }
            ) { _, kind, _ in XCTAssertEqual(kind, .navigate) })
        f.bar.setEditorQuery("unsupported:example")
        f.reject(try f.show(), "unsupported:example")
        f.bar.setEditorQuery("https://current.test/")
        f.reject(try f.show(.tab), "https://current.test/")
        let split = try fixture(split: true)
        split.bar.setEditorQuery("Docs")
        split.reject(try split.show(), "Docs")
        split.reject(try split.show(.tab), "Docs")
        XCTAssertFalse(f.bar.supportsSubmission(of: .folio(UUID(), generation: UUID())))
        let isolated = try DesktopPrivateWindow(owner: f.owner, source: XCTUnwrap(f.owner.snapshot))
        let bar = try XCTUnwrap(DesktopCommandBar(privateWindow: isolated, editCurrent: false))
        XCTAssertFalse(
            f.root.present(f.state, find: nil, bar: bar) { _ in
                XCTFail(); return true
            })
    }

    func testSameDraftReplacedDuringAdmissionAndStaleOwner() throws {
        let f = try fixture()
        f.bar.setEditorQuery("Docs")
        let old = try f.show(.tab)
        let replacement = try XCTUnwrap(DesktopCommandBar(workspace: f.owner, editCurrent: false))
        replacement.setEditorQuery("Docs")
        f.reject(old, "Docs", other: replacement)
        XCTAssertFalse(
            f.root.submitKeyboard(
                old, state: f.state, bar: f.bar, editor: { self.editor() },
                admit: { _ in f.root.present(f.state, find: nil, bar: f.bar) { _ in true } }
            ) { _, _, _ in XCTFail() })
        f.reject(old, "Docs")
        XCTAssertNil(f.bar.providerName)
        let stale = try f.show(.tab)
        f.owner.protectedAccessChanged()
        f.reject(stale, "Docs")
        XCTAssertFalse(
            f.root.present(f.state, find: nil, bar: f.bar) { _ in
                XCTFail(); return true
            })
    }

    func testReopeningSameBarRejectsOldSessionAndInnerRevision() throws {
        let f = try fixture()
        f.bar.setEditorQuery("Docs")
        let previous = try f.show()
        XCTAssertTrue(f.root.clear { _ in true })
        f.reject(previous, "Docs")
        let current = try f.show()
        XCTAssertNotEqual(previous.session, current.session)
        func key(_ session: UUID, _ revision: UInt64) -> Event {
            Event(
                window: current.window, space: current.space, rootRevision: current.rootRevision,
                session: session, revision: revision, generation: current.generation, key: .enter,
                shift: false, control: false, alt: false, command: false)
        }
        f.reject(key(previous.session, current.revision), "Docs")
        f.reject(key(current.session, current.revision + 1), "Docs")
        XCTAssertFalse(
            f.root.submitKeyboard(
                current, state: f.state, bar: f.bar,
                editor: { self.editor() },
                admit: { _ in
                    f.bar.moveSelection(1)
                    return true
                }
            ) { _, _, _ in XCTFail() })
        XCTAssertNil(f.bar.providerName)
        f.reject(current, "Docs")
    }

    func testNewDocumentAndFrequentStrip() throws {
        let f = try fixture()
        let request = try XCTUnwrap(f.bar.beginHistory())
        let match = try XCTUnwrap(
            HistoryMatch(snapshot: ["url": "https://news.test/", "title": "News", "visited": 1.0]))
        XCTAssertTrue(
            f.bar.finishHistory(token: request.token, profile: request.profile, count: 1, counted: true) { _ in match })
        f.reject(try f.show(), "")
        XCTAssertTrue(f.bar.enableNewDocument())
        let event = try f.show()
        XCTAssertTrue(
            f.root.submitKeyboard(
                event, state: f.state, bar: f.bar, editor: { self.editor("") },
                admit: { $0 == .newDocument }
            ) { _, kind, _ in XCTAssertEqual(kind, .newDocument) })
    }
}
