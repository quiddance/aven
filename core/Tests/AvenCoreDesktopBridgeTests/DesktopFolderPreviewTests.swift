import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopFolderPreviewTests: XCTestCase {
    private typealias Preview = DesktopFolderPreview

    private struct Fixture {
        let owner: DesktopWorkspace
        let binding: DesktopSidebarBinding
        let root, nested, empty, first, second: UUID
        var source: Preview.Source

        func open(_ folder: UUID? = nil, presentation: UUID? = nil) throws -> Preview {
            let token = try presentation ?? XCTUnwrap(binding.present(source.state)?.token)
            return Preview(binding: binding, presentation: token, folder: folder ?? root)
        }
    }

    private func fixture(windows: Bool = false) throws -> Fixture {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        var root = AvenFolder(name: "Work")
        root.collapsed = true
        var nested = AvenFolder(name: "Книги")
        nested.parentID = root.id
        nested.collapsed = true
        var empty = AvenFolder(name: "Empty")
        empty.collapsed = true
        var first = AvenTab(
            url: try XCTUnwrap(URL(string: "https://one.invalid/private-path")), title: "Café", pinned: true)
        first.folderID = nested.id
        var second = AvenTab(url: try XCTUnwrap(URL(string: "https://two.invalid/other")), title: "Café", pinned: true)
        second.folderID = root.id
        workspace.spaces[0].folders = [root, nested, empty]
        workspace.spaces[0].tabs = [second, first]
        workspace.spaces[0].selectedTabID = second.id
        workspace.spaces[0].nestedOrder = [.folder(nested.id), .tab(first.id), .tab(second.id)]
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let host: Preview.Host =
            windows ? .windows(ticket: 1, enabled: [second.id]) : .macOS(store: UUID(), revision: 1)
        return Fixture(
            owner: owner, binding: binding, root: root.id, nested: nested.id, empty: empty.id,
            first: first.id, second: second.id, source: .init(state: state, admitted: true, host: host))
    }

    private func rows(_ preview: Preview, _ source: Preview.Source) throws -> [NSDictionary] {
        let data = try XCTUnwrap(preview.present(source))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private-path"))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(frame["generation"] as? UInt64, preview.generation)
        XCTAssertEqual(frame["revision"] as? UInt64, preview.revision)
        XCTAssertEqual(frame["session"] as? String, preview.session.uuidString)
        return try XCTUnwrap(frame["rows"] as? [NSDictionary])
    }

    private func action(_ preview: Preview, _ command: String) -> Data {
        Data("1|\(preview.session)|\(preview.revision)|\(command)".utf8)
    }

    func testDeniedActionWhileSearchRefreshPendingRetiresSession() throws {
        for windows in [false, true] {
            let fixture = try fixture(windows: windows)
            let preview = try fixture.open()
            var source = fixture.source
            _ = try rows(preview, source)
            let stale = action(preview, "submit")
            XCTAssertTrue(preview.edit(session: preview.session, generation: 1, query: "two", current: source))
            source.admitted = false
            XCTAssertNil(preview.resolve(stale, current: source))
            XCTAssertNil(preview.present(fixture.source))
            XCTAssertFalse(preview.edit(session: preview.session, generation: 2, query: "one", current: fixture.source))
        }
    }

    func testNativeOrderDetailsUnicodeAndFirstEnabledReturn() throws {
        for windows in [false, true] {
            let fixture = try fixture(windows: windows)
            let source = fixture.source
            let before = fixture.owner.rawSnapshot
            let preview = try fixture.open()
            let initial = try rows(preview, source)
            XCTAssertEqual(
                initial,
                [
                    [
                        "title": windows ? "Work › Книги › Café" : "Café",
                        "detail": windows ? "one.invalid" : "Work › Книги",
                        "enabled": !windows, "selected": false,
                    ],
                    ["title": "Café", "detail": windows ? "two.invalid" : "Work", "enabled": true, "selected": true],
                ])
            let stale = action(preview, "open|1")
            XCTAssertTrue(preview.edit(session: preview.session, generation: 1, query: "КНИГИ", current: source))
            XCTAssertNil(preview.resolve(stale, current: source))
            XCTAssertEqual(try rows(preview, source), Array(initial.prefix(1)))
            if windows {
                XCTAssertNil(preview.resolve(action(preview, "submit"), current: source))
                XCTAssertNil(preview.resolve(action(preview, "open|0"), current: source))
            }
            XCTAssertTrue(preview.edit(session: preview.session, generation: 2, query: "CAFÉ", current: source))
            XCTAssertEqual(try rows(preview, source), initial)
            XCTAssertNil(preview.resolve(stale, current: source))
            let submit = action(preview, "submit")
            XCTAssertEqual(
                preview.resolve(submit, current: source),
                .select(space: source.state.spaceID, tab: windows ? fixture.second : fixture.first))
            XCTAssertNil(preview.resolve(submit, current: source))
            XCTAssertEqual(fixture.owner.rawSnapshot, before)
        }
    }

    func testURLSearchNoMatchesDeletionAndVisibleIndex() throws {
        let fixture = try fixture()
        let source = fixture.source
        let preview = try fixture.open()
        let all = try rows(preview, source)
        XCTAssertFalse(preview.edit(session: UUID(), generation: 1, query: "wrong", current: source))
        XCTAssertTrue(preview.edit(session: preview.session, generation: 1, query: "absent", current: source))
        XCTAssertTrue(try rows(preview, source).isEmpty)
        XCTAssertNil(preview.resolve(action(preview, "submit"), current: source))
        XCTAssertTrue(preview.edit(session: preview.session, generation: 2, query: "PRIVATE-path", current: source))
        XCTAssertEqual(try rows(preview, source), Array(all.prefix(1)))
        XCTAssertTrue(preview.edit(session: preview.session, generation: 3, query: "", current: source))
        XCTAssertEqual(try rows(preview, source), all)
        XCTAssertTrue(preview.edit(session: preview.session, generation: 4, query: "two", current: source))
        XCTAssertTrue(preview.edit(session: preview.session, generation: 5, query: "two.invalid", current: source))
        XCTAssertFalse(preview.edit(session: preview.session, generation: 4, query: "old", current: source))
        XCTAssertEqual(try rows(preview, source), Array(all.suffix(1)))
        for bad in ["open|1", "open|00", "open|-1", "open|0|0"] {
            XCTAssertNil(preview.resolve(action(preview, bad), current: source))
        }
        XCTAssertEqual(
            preview.resolve(action(preview, "open|0"), current: source),
            .select(space: source.state.spaceID, tab: fixture.second))
    }

    func testPreviewRevokesClearAndSidebarActionRevokesPreview() throws {
        for windows in [false, true] {
            let fixture = try fixture(windows: windows)
            let source = fixture.source
            let state = source.state
            let binding = fixture.binding
            let ordinary = AvenTab(url: try XCTUnwrap(URL(string: "https://ordinary.invalid/")))
            try fixture.owner.mutate { $0.spaces[0].tabs.append(ordinary) }
            let profile = try XCTUnwrap(fixture.owner.snapshot?.spaces.first?.profileID)
            let clear = DesktopSidebarClear.Source(
                window: state.windowID, space: state.spaceID,
                host: windows ? .windows(ticket: 1) : .macOS(store: UUID(), revision: 1), admitted: true,
                tabs: [ordinary.id: .init(profile: profile, page: nil, available: true)])
            let preview = try fixture.open()
            let token = preview.presentation
            let prefix = "1|\(state.windowID)|\(state.spaceID)|\(token)|"
            XCTAssertNotNil(binding.presentClear(state, presentation: token, current: clear))
            _ = try rows(preview, source)
            XCTAssertNil(binding.resolveClear(Data((prefix + "clear").utf8), state: state, current: clear))
            XCTAssertNil(binding.presentClear(state, presentation: token, current: clear))
            let pending = action(preview, "submit")
            XCTAssertEqual(binding.resolve(Data((prefix + "new").utf8), state: state), .command(.newTab))
            XCTAssertNil(preview.resolve(pending, current: source))
            XCTAssertNil(preview.present(source))
        }
    }

    func testHiddenHeadersAndSiblingReplacementRetireOldControls() throws {
        let fixture = try fixture()
        let source = fixture.source
        XCTAssertNil(try fixture.open(fixture.nested).present(source))
        let previous = try fixture.open()
        _ = try rows(previous, source)
        let empty = try fixture.open(fixture.empty, presentation: previous.presentation)
        XCTAssertTrue(try rows(empty, source).isEmpty)
        XCTAssertNil(previous.resolve(action(previous, "submit"), current: source))
        XCTAssertNil(previous.present(source))
        XCTAssertEqual(empty.resolve(action(empty, "cancel"), current: source), .cancel)
        XCTAssertNil(empty.present(source))
        try fixture.owner.mutate { $0.spaces[0].folders[0].collapsed = false }
        XCTAssertNil(try fixture.open().present(source))
    }

    func testWindowsAgeLabelMustBelongToVisitedMemberAndIsNotSearchText() throws {
        let fixture = try fixture(windows: true)
        try fixture.owner.mutate { $0.spaces[0].tabs[0].lastVisitedAt = Date(timeIntervalSince1970: 100) }
        XCTAssertNil(try fixture.open().present(fixture.source))
        var source = fixture.source
        source.host = .windows(ticket: 3, enabled: [fixture.second], visited: [fixture.second: "Yesterday"])
        let preview = try fixture.open()
        let members = try rows(preview, source)
        XCTAssertEqual(members.last?["detail"] as? String, "Yesterday")
        XCTAssertTrue(preview.edit(session: preview.session, generation: 1, query: "Yesterday", current: source))
        XCTAssertTrue(try rows(preview, source).isEmpty)
    }

    func testStaleOrDeniedActionsCannotReviveAndBadEditsRetire() throws {
        let fixture = try fixture(windows: true)
        for reason in ["ticket", "enabled", "access", "refresh", "generation", "size", "identity"] {
            let preview = try fixture.open()
            var source = fixture.source
            _ = try rows(preview, source)
            let submit = action(preview, "submit")
            switch reason {
            case "ticket": source.host = .windows(ticket: 2, enabled: [fixture.second])
            case "enabled": source.host = .windows(ticket: 1, enabled: [fixture.first])
            case "access": source.admitted = false
            case "refresh": XCTAssertNotNil(fixture.binding.present(source.state))
            case "identity": try fixture.owner.mutate { $0.spaces[0].tabs[0].title = "Changed" }
            default:
                XCTAssertFalse(
                    preview.edit(
                        session: preview.session, generation: reason == "size" ? 1 : 2,
                        query: String(repeating: "x", count: reason == "size" ? 8193 : 1), current: source))
            }
            XCTAssertNil(preview.resolve(submit, current: source), reason)
            XCTAssertNil(preview.resolve(submit, current: fixture.source))
            XCTAssertNil(preview.present(fixture.source))
        }
    }
}
