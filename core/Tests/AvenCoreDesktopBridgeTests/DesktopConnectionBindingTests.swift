import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopConnectionBindingTests: XCTestCase {
    private typealias Binding = DesktopConnectionBinding

    private func evidence(_ selection: DesktopAddressBinding.Selection, _ security: PageSecurity) throws
        -> Binding.Evidence
    {
        var live = selection
        let page = try XCTUnwrap(live.page)
        live.page?.committed = .init(id: page.document, url: page.visible, security: security)
        let native = UUID()
        return .init(
            opening: UUID(), selection: live, nativePage: native, committedPage: native, availability: .ready,
            hasCertificate: true)
    }

    private func click(_ frame: Binding.Presentation) -> Data {
        Data("1|\(frame.window.uuidString)|\(frame.token.uuidString)|certificate".utf8)
    }

    private final class Visitor {
        var fields: [String] = []
        var inspect = false
    }

    private func compareVisitor(
        _ frame: Binding.Presentation, _ url: URL, _ security: PageSecurity, _ certificate: Bool
    ) {
        let output = Visitor()
        visitDesktopPageActionPresentation(
            url.absoluteString, Int32(security.rawValue), 1, certificate ? 1 : 0,
            Unmanaged.passUnretained(output).toOpaque()
        ) { context, title, detail, symbol, _, _, inspect in
            guard let context else { return }
            let result = Unmanaged<Visitor>.fromOpaque(context).takeUnretainedValue()
            result.fields = [String(cString: title), String(cString: detail), String(cString: symbol)]
            result.inspect = inspect == 1
        }
        XCTAssertEqual(output.fields, [frame.title, frame.detail, frame.symbol])
        XCTAssertEqual(output.inspect, frame.inspect)
    }

    func testOnlyFixedSummaryFieldsCrossBoundaryAndAgreeWithVisitor() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("platforms/desktop/connection-view/tests/fixtures/connection-v1.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        let https = "https://private.test/path?hidden#fragment"
        let http = "http://private.test/path"
        let cases: [(String, PageSecurity)] = [
            (https, .secure), (https, .secure), (https, .warning), (https, .dangerous), (https, .unknown),
            (http, .unknown), (http, .warning), (http, .dangerous), ("file:///tmp/secret.html", .unknown),
            ("chrome://settings/", .unknown),
        ]
        guard lines.count == cases.count else { return XCTFail() }
        for (index, line) in lines.enumerated() {
            let fixture = try ToolbarFixture()
            defer { withExtendedLifetime(fixture) {} }
            let (text, security) = cases[index]
            let url = try XCTUnwrap(URL(string: text))
            try fixture.owner.mutate { $0.spaces[0].tabs[0].url = url }
            var selection = fixture.selection.address
            selection.page?.workspaceURL = url
            selection.page?.visible = url
            var live = try evidence(selection, security)
            live.hasCertificate = index != 1
            let binding = Binding(scope: .init(owner: fixture.owner, window: fixture.window), opening: live.opening) {
                live
            }
            let frame = try XCTUnwrap(binding.present())
            compareVisitor(frame, url, security, live.hasCertificate)
            var expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            expected["window"] = fixture.window.uuidString
            expected["token"] = frame.token.uuidString
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            XCTAssertEqual(
                try encoder.encode(frame), try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys]))
            XCTAssertEqual(binding.resolve(click(frame)) != nil, frame.inspect)
            XCTAssertNil(binding.resolve(click(frame)))
        }
    }

    func testMissingPendingExpiredAndReplacedPages() throws {
        let fixture = try ToolbarFixture()
        defer { withExtendedLifetime(fixture) {} }
        let original = try evidence(fixture.selection.address, .secure)
        var live = original
        let binding = Binding(scope: .init(owner: fixture.owner, window: fixture.window), opening: live.opening) {
            live
        }
        let changes: [(inout Binding.Evidence) -> Void] = [
            { $0.selection.page = nil }, { $0.selection.page?.committed = nil }, { $0.opening = UUID() },
            { $0.nativePage = UUID() }, { $0.selection.page?.document = UUID() }, { $0.selection.window = UUID() },
            { $0.selection.page?.tab = UUID() }, { $0.selection.page?.profile = UUID() },
            { $0.selection.page?.committed?.url = URL(string: "https://other.test")! },
            { $0.selection.isPrivate = true }, { $0.availability = .pending }, { $0.availability = .hidden },
            { $0.availability = .failed }, { $0.availability = .blocked },
        ]
        for change in changes {
            let frame = try XCTUnwrap(binding.present())
            change(&live)
            XCTAssertNil(binding.resolve(click(frame)))
            XCTAssertNil(binding.present())
            live = original
            XCTAssertNil(binding.resolve(click(frame)))
        }
        for change: (inout Binding.Evidence) -> Void in [
            { $0.hasCertificate = false }, { $0.selection.epoch = UUID() },
            { $0.selection.page?.committed?.security = .warning },
        ] {
            let frame = try XCTUnwrap(binding.present())
            change(&live)
            XCTAssertNil(binding.resolve(click(frame)))
            live = original
            XCTAssertNil(binding.resolve(click(frame)))
        }
        let old = try XCTUnwrap(binding.present())
        fixture.owner.protectedAccessChanged()
        XCTAssertNil(binding.resolve(click(old)))
        let expired = try XCTUnwrap(binding.present())
        binding.retire()
        XCTAssertNil(binding.resolve(click(expired)))
        XCTAssertNil(binding.present())
    }

    func testRegularLocalAndInternalPagesAreReadOnly() throws {
        let fixture = try ToolbarFixture()
        defer { withExtendedLifetime(fixture) {} }
        let scope = DesktopPageScope(owner: fixture.owner, window: fixture.window)
        for (text, title) in [
            ("file:///C:/example", "Local file"), ("chrome://settings/", "Aven internal page"),
            ("file://remote/example", nil),
        ] {
            let url = try XCTUnwrap(URL(string: text))
            try fixture.owner.mutate { $0.spaces[0].tabs[0].url = url }
            var selection = fixture.selection.address
            selection.page?.visible = url
            selection.page?.workspaceURL = url
            let live = try evidence(selection, .unknown)
            let binding = Binding(scope: scope, opening: live.opening) { live }
            let frame = binding.present()
            XCTAssertEqual(frame?.title, title)
            if let frame {
                XCTAssertFalse(frame.inspect)
                XCTAssertNil(binding.resolve(click(frame)))
            }
        }
    }

    func testPrivateOwnerCannotAdmitInformationPagesAsTabs() throws {
        let fixture = try ToolbarFixture()
        let window = try DesktopPrivateWindow(owner: fixture.owner, source: XCTUnwrap(fixture.owner.snapshot))
        defer { withExtendedLifetime((fixture, window)) {} }
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        let addresses = ["file:///C:/example", "file://remote/example", "chrome://settings/"]
        for address in addresses {
            XCTAssertThrowsError(try window.apply(.addTab, id: space.uuidString, value: address, argument: ""))
        }
        XCTAssertNil(window.snapshot?.spaces.first?.selectedTabID)
        _ = try window.apply(.addTab, id: space.uuidString, value: "https://private.test/", argument: "")
        let selected = try XCTUnwrap(window.snapshot?.spaces.first)
        let tab = try XCTUnwrap(selected.tabs.first)
        for text in addresses {
            XCTAssertThrowsError(try window.apply(.updateTab, id: tab.id.uuidString, value: text, argument: ""))
            XCTAssertEqual(window.snapshot?.spaces.first?.tabs.first?.url, tab.url)
            let url = try XCTUnwrap(URL(string: text))
            let page = DesktopAddressBinding.Page(
                tab: tab.id, profile: selected.profileID, workspaceURL: tab.url, visible: url, document: UUID())
            var live = try evidence(
                .init(window: window.generation, isPrivate: true, epoch: UUID(), page: page), .unknown)
            let binding = Binding(scope: .init(privateWindow: window), opening: live.opening) { live }
            XCTAssertNil(binding.present())
            live.privateInformation = true
            XCTAssertNil(binding.present())
        }
    }

    func testPrivateWindowTokenCannotInspectAnotherOpening() throws {
        let fixture = try ToolbarFixture()
        let window = try DesktopPrivateWindow(owner: fixture.owner, source: XCTUnwrap(fixture.owner.snapshot))
        defer { withExtendedLifetime((fixture, window)) {} }
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        _ = try window.apply(.addTab, id: space.uuidString, value: "https://private.test/", argument: "Private")
        let selected = try XCTUnwrap(window.snapshot?.spaces.first)
        let tab = try XCTUnwrap(selected.tabs.first)
        let page = DesktopAddressBinding.Page(
            tab: tab.id, profile: selected.profileID, workspaceURL: tab.url, visible: tab.url, document: UUID())
        var live = try evidence(.init(window: window.generation, isPrivate: true, epoch: UUID(), page: page), .secure)
        let scope = DesktopPageScope(privateWindow: window)
        let old = Binding(scope: scope, opening: live.opening) { live }
        let first = try XCTUnwrap(old.present())
        live.opening = UUID()
        let next = Binding(scope: scope, opening: live.opening) { live }
        let second = try XCTUnwrap(next.present())
        XCTAssertNil(old.resolve(click(first)))
        XCTAssertNil(next.resolve(click(first)))
        XCTAssertNil(next.resolve(click(second) + Data([0])))
        let target = try XCTUnwrap(next.resolve(click(second)))
        XCTAssertTrue(target.isPrivate)
        XCTAssertEqual(target.document, page.document)
        XCTAssertEqual(target.page, live.nativePage)
        XCTAssertEqual(target.window, window.generation)
        XCTAssertNil(next.present())
    }
}
