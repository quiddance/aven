import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopToolbarBindingTests: XCTestCase {
    private func capture(_ owner: DesktopToolbarBinding) throws -> [String: Any] {
        var data = Data()
        XCTAssertTrue(
            owner.present {
                data = $0; return true
            })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func event(_ frame: [String: Any], _ action: String) throws -> Data {
        let key = action == "edit-current" ? "address" : "navigation"
        let part = try XCTUnwrap(frame[key] as? [String: Any])
        let window = try XCTUnwrap(part["window"] as? String)
        let token = try XCTUnwrap(part["token"] as? String)
        return Data("1|\(window)|\(token)|\(action)".utf8)
    }

    func testSharedFramesAndCrossControlConsumption() throws {
        let fixture = try ToolbarFixture()
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("platforms/desktop/toolbar-view/tests/fixtures/toolbar-v1.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        let actions = ["edit-current", "back", "forward", "stop", "reload", "edit-current"]
        guard lines.count == actions.count else { return XCTFail() }
        for (index, line) in lines.enumerated() {
            let expected: DesktopToolbarBinding.Target
            if index == 5 {
                try fixture.owner.mutate {
                    $0.spaces[0].tabs = []; $0.spaces[0].selectedTabID = nil
                }
                fixture.selection.address.page = nil
                fixture.selection.navigation = nil
                fixture.selection.nativePage = nil
                expected = .address(.openCommandBar(edit: true, split: false))
            } else {
                expected = fixture.prepare(index)
            }
            let frame = try capture(fixture.binding)
            var text = try line.replacingOccurrences(
                of: SidebarFixture.id(1).uuidString, with: fixture.window.uuidString)
            for (part, offset) in [("address", 11), ("navigation", 21)] {
                guard let body = frame[part] as? [String: Any] else { continue }
                let token = try XCTUnwrap(body["token"] as? String)
                text = try text.replacingOccurrences(of: SidebarFixture.id(offset + index).uuidString, with: token)
            }
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
            XCTAssertEqual(
                try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                try JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys]))
            let action = try event(frame, actions[index])
            XCTAssertEqual(fixture.binding.resolve(action), expected)
            XCTAssertNil(fixture.binding.resolve(action))
            if index < 5 {
                XCTAssertNil(fixture.binding.resolve(try event(frame, index == 0 ? "back" : "edit-current")))
            }
        }
    }

    func testChangedSelectionAndAccessInvalidateBothControls() throws {
        let fixture = try ToolbarFixture()
        let original = fixture.selection
        let changes: [(inout DesktopToolbarBinding.Selection) -> Void] = [
            { $0.generation = UUID() }, { $0.nativePage = UUID() }, { $0.address.epoch = UUID() },
            { $0.address.page?.tab = UUID() }, { $0.address.page?.profile = UUID() },
            { $0.address.page?.document = UUID() }, { $0.address.window = UUID() },
            { $0.navigation?.reload = .stop }, { $0.navigation = nil }, { $0.address.isPrivate = true },
        ]
        for action in ["edit-current", "forward"] {
            for change in changes {
                let click = try event(capture(fixture.binding), action)
                change(&fixture.selection)
                XCTAssertNil(fixture.binding.resolve(click))
                fixture.selection = original
                XCTAssertNil(fixture.binding.resolve(click))
            }
            let click = try event(capture(fixture.binding), action)
            fixture.owner.protectedAccessChanged()
            XCTAssertNil(fixture.binding.resolve(click))
        }
    }

    func testQueuedTokenCannotConsumeFreshButtons() throws {
        let fixture = try ToolbarFixture()
        for action in ["edit-current", "back"] {
            let stale = try capture(fixture.binding)
            fixture.selection.generation = UUID()
            let next = try capture(fixture.binding)
            XCTAssertNil(fixture.binding.resolve(try event(stale, "back")))
            XCTAssertNil(fixture.binding.resolve(try event(stale, "edit-current")))
            XCTAssertNotNil(fixture.binding.resolve(try event(next, action)))
            XCTAssertNil(fixture.binding.resolve(try event(next, action)))
        }
    }

    func testFoliosHaveDistinctAddressOnlyLifetimes() throws {
        let fixture = try ToolbarFixture()
        var folio = AvenTab(url: try XCTUnwrap(URL(string: "about:blank")))
        folio.folioID = UUID()
        try fixture.owner.mutate {
            $0.spaces[0].tabs.append(folio)
            $0.spaces[0].selectedTabID = folio.id
        }
        fixture.selection.nativePage = nil
        fixture.selection.navigation = nil
        fixture.selection.address.page = nil
        let first = try capture(fixture.binding)
        XCTAssertTrue(first["navigation"] is NSNull)
        XCTAssertEqual((first["address"] as? [String: Any])?["label"] as? String, "Search or Enter URL…")
        XCTAssertNotNil(fixture.binding.resolve(try event(first, "edit-current")))
        folio.id = UUID()
        folio.folioID = UUID()
        try fixture.owner.mutate {
            $0.spaces[0].tabs.append(folio)
            $0.spaces[0].selectedTabID = folio.id
        }
        let next = try capture(fixture.binding)
        XCTAssertEqual(next["page"] as? Int, 2)
    }

    func testPrivateWindowIsIndependentAndRechecksPreferenceChanges() throws {
        let fixture = try ToolbarFixture()
        let owner = fixture.owner
        let window = try DesktopPrivateWindow(owner: owner, source: XCTUnwrap(owner.snapshot))
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        _ = try window.apply(.addTab, id: space.uuidString, value: "https://private.test/path", argument: "Private")
        let selected = try XCTUnwrap(window.snapshot?.spaces.first)
        let tab = try XCTUnwrap(selected.tabs.first)
        let id = DesktopPageNavigation.Identity(
            window: window.generation, tab: tab.id, profile: selected.profileID,
            page: UUID(), document: UUID(), epoch: UUID())
        let page = DesktopAddressBinding.Page(
            tab: tab.id, profile: id.profile, workspaceURL: tab.url, visible: tab.url, document: id.document)
        let live = DesktopToolbarBinding.Selection(
            generation: UUID(), nativePage: id.page,
            address: .init(window: id.window, isPrivate: true, epoch: id.epoch, page: page),
            navigation: .init(identity: id, back: true, forward: false, reload: .reload, admitted: true))
        let binding = DesktopToolbarBinding(privateWindow: window) { live }
        let first = try capture(binding)
        XCTAssertNil(binding.resolve(try event(capture(fixture.binding), "back")))
        XCTAssertEqual(
            binding.resolve(try event(first, "back")), .navigation(.init(identity: id, destination: .historyBack)))
        let second = try capture(binding)
        try owner.mutate {
            var options = $0.preferences ?? BrowserPreferences()
            options.showFullURL = true
            $0.preferences = options
        }
        XCTAssertNil(binding.resolve(try event(second, "back")))
        let fresh = try capture(binding)
        XCTAssertEqual((fresh["address"] as? [String: Any])?["label"] as? String, tab.url.absoluteString)
        withExtendedLifetime(window) {}
    }

    func testRetirementFailedDeliveryAndMixedDocuments() throws {
        let fixture = try ToolbarFixture()
        let binding = fixture.binding
        let old = try capture(binding)
        XCTAssertFalse(binding.present { _ in false })
        XCTAssertNil(binding.resolve(try event(old, "back")))
        XCTAssertFalse(
            binding.present { _ in
                binding.retire(); return true
            })
        XCTAssertFalse(
            binding.present { _ in
                fixture.selection.generation = UUID(); return true
            })
        let frame = try capture(binding)
        binding.retire()
        XCTAssertNil(binding.resolve(try event(frame, "edit-current")))
        fixture.selection.address.page?.document = UUID()
        XCTAssertFalse(
            binding.present { _ in
                XCTFail(); return true
            })
    }
}
