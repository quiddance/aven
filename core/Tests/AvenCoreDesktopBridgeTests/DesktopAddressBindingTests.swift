import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopAddressBindingTests: XCTestCase {
    private typealias Address = DesktopAddressBinding

    private func fixture(_ address: String? = nil, full: Bool = false) throws -> (DesktopWorkspace, Address.Selection) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.showFullURL = full
        workspace.preferences = preferences
        var page: Address.Page?
        if let address {
            let tab = AvenTab(url: try XCTUnwrap(URL(string: address)))
            workspace.spaces[0].tabs = [tab]
            workspace.spaces[0].selectedTabID = tab.id
            page = Address.Page(
                tab: tab.id, profile: workspace.spaces[0].profileID, workspaceURL: tab.url, visible: tab.url,
                document: UUID())
        }
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        return (owner, .init(window: owner.primaryWindowID, isPrivate: false, epoch: UUID(), page: page))
    }

    private func event(_ frame: Address.Presentation) -> Data {
        Data("1|\(frame.window.uuidString)|\(frame.token.uuidString)|edit-current".utf8)
    }

    func testSharedFramesAndSingleUse() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("platforms/desktop/address-view/tests/fixtures/address-v1.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        let addresses = [
            nil, "https://example.test/path?hidden", "https://example.test/path", "http://http.test/a",
            "http://http.test/a", "file:///tmp/example.html",
        ]
        XCTAssertEqual(lines.count, addresses.count)
        for (i, line) in lines.prefix(addresses.count).enumerated() {
            let (owner, initial) = try fixture(addresses[i], full: i == 2)
            defer { withExtendedLifetime(owner) {} }
            var live = initial
            if var page = live.page, i != 3 {
                page.committed = .init(id: page.document, url: page.visible, security: i == 2 ? .warning : .unknown)
                live.page = page
            }
            let binding = Address(owner: owner, window: live.window) { live }
            let frame = try XCTUnwrap(binding.present())
            var expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            expected["window"] = frame.window.uuidString
            expected["token"] = frame.token.uuidString
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            XCTAssertEqual(
                try encoder.encode(frame), try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys]))
            XCTAssertNil(binding.resolve(event(frame) + Data([32])))
            XCTAssertEqual(binding.resolve(event(frame)), .openCommandBar(edit: true, split: false))
            XCTAssertNil(binding.resolve(event(frame)))
        }
    }

    func testChangesRevokeEvenWithSameVisibleHost() throws {
        let (owner, initial) = try fixture("https://example.test/one")
        var live = initial
        let binding = Address(owner: owner, window: live.window) { live }
        let changes: [(inout Address.Selection) -> Void] = [
            { $0.window = UUID() }, { $0.isPrivate = true }, { $0.page = nil }, { $0.epoch = UUID() },
            { $0.page?.document = UUID() }, { $0.page?.profile = UUID() }, { $0.page?.tab = UUID() },
            { $0.page?.visible = URL(string: "https://example.test/two")! },
        ]
        for change in changes {
            let frame = try XCTUnwrap(binding.present())
            change(&live)
            XCTAssertNil(binding.resolve(event(frame)))
            live = initial
            XCTAssertNil(binding.resolve(event(frame)))
        }
        let old = try XCTUnwrap(binding.present())
        let next = try XCTUnwrap(binding.present())
        XCTAssertNil(binding.resolve(event(old)))
        try owner.mutate {
            $0.spaces[0].selectedTabID = nil; $0.spaces[0].tabs = []
        }
        XCTAssertNil(binding.resolve(event(next)))
        XCTAssertNil(binding.present())
    }

    func testPrivateUsesLiveRegularPreferenceAndNoStaleWarning() throws {
        let (owner, _) = try fixture()
        let window = try DesktopPrivateWindow(owner: owner, source: XCTUnwrap(owner.snapshot))
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        _ = try window.apply(.addTab, id: space.uuidString, value: "https://private.test/path", argument: "Private")
        let snapshot = try XCTUnwrap(window.snapshot)
        let tab = try XCTUnwrap(snapshot.spaces[0].tabs.first)
        let page = Address.Page(
            tab: tab.id, profile: snapshot.spaces[0].profileID, workspaceURL: tab.url, visible: tab.url,
            document: UUID(),
            committed: .init(id: UUID(), url: tab.url, security: .dangerous))
        var live = Address.Selection(window: window.generation, isPrivate: true, epoch: UUID(), page: page)
        let binding = Address(privateWindow: window) { live }
        let first = try XCTUnwrap(binding.present())
        XCTAssertEqual(first.label, "private.test")
        XCTAssertEqual(first.hint, "")
        try owner.mutate { $0.preferences?.showFullURL = true }
        XCTAssertNil(binding.resolve(event(first)))
        let next = try XCTUnwrap(binding.present())
        XCTAssertEqual(next.label, "https://private.test/path")
        XCTAssertEqual(binding.resolve(event(next)), .openCommandBar(edit: true, split: false))
        live.page?.committed = nil
        live.page?.visible = try XCTUnwrap(URL(string: "https://pending.test/path"))
        live.page?.document = UUID()
        let pending = try XCTUnwrap(binding.present())
        XCTAssertEqual(pending.label, "https://pending.test/path")
        XCTAssertEqual(pending.hint, "")
        live.page?.document = UUID()
        XCTAssertNil(binding.resolve(event(pending)))
        live.isPrivate = false
        XCTAssertNil(binding.present())
        withExtendedLifetime(owner) {}
    }

    func testLocalAndInternalAddressEligibility() throws {
        for address in [
            "file:///C:/example.html", "view-source:https://example.test/path", "view-source:http://example.test/",
            "view-source:file:///tmp/a", "chrome-untrusted://example.test/path", "devtools://devtools/path",
        ] {
            let url = try XCTUnwrap(URL(string: address))
            let page = Address.Page(tab: UUID(), profile: UUID(), workspaceURL: url, visible: url, document: UUID())
            XCTAssertEqual(Address.content(page, full: true)?.label, address)
        }
    }

    func testSelectedFolioOffersEditingWithoutAWebPage() throws {
        let (owner, initial) = try fixture("https://ordinary.test/")
        var live = initial
        var folio = AvenTab(url: try XCTUnwrap(URL(string: "about:blank")))
        folio.folioID = UUID()
        try owner.mutate {
            $0.spaces[0].tabs.append(folio)
            $0.spaces[0].selectedTabID = folio.id
        }
        let binding = Address(owner: owner, window: live.window) { live }
        live.page?.tab = folio.id
        live.page?.workspaceURL = folio.url
        live.page?.visible = folio.url
        XCTAssertNil(binding.present())
        live.page = nil
        let frame = try XCTUnwrap(binding.present())
        XCTAssertEqual(frame.label, "Search or Enter URL…")
        XCTAssertTrue(frame.hint.isEmpty)
        XCTAssertEqual(binding.resolve(event(frame)), .openCommandBar(edit: true, split: false))
        let old = try XCTUnwrap(binding.present())
        try owner.mutate { $0.spaces[0].selectedTabID = initial.page?.tab }
        XCTAssertNil(binding.resolve(event(old)))
        XCTAssertNil(binding.present())
        live = initial
        XCTAssertEqual(binding.present()?.label, "ordinary.test")
    }

    func testCredentialsAndRawSchemesAreNeverPresented() throws {
        for url in [
            "https://name:secret@example.test/path", "data:text/plain,hidden", "javascript:alert(1)",
            "view-source:https://name:secret@example.test/", "view-source:file://remote/path",
        ] {
            let page = Address.Page(
                tab: UUID(), profile: UUID(), workspaceURL: try XCTUnwrap(URL(string: url)),
                visible: try XCTUnwrap(URL(string: url)), document: UUID())
            XCTAssertNil(Address.content(page, full: true))
            XCTAssertNil(Address.content(page, full: false))
        }
    }
}
