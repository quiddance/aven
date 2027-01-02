import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabSwitcherTransferTests: XCTestCase {
    private typealias Transfer = DesktopTabSwitcherTransfer
    private var owner: DesktopWorkspace!
    private var ids: [UUID] = []
    private var elsewhere: Set<UUID> = []

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // XCTest runs these blocks before tearDown. Release the Windows file lease first.
        addTeardownBlock { [weak self] in
            self?.owner = nil
            try FileManager.default.removeItem(at: directory)
        }
        let file = directory.appendingPathComponent("workspace.json")
        var model = Workspace()
        let url = try XCTUnwrap(URL(string: "https://user:pass@example.test/path?secret=1"))
        let tabs = [AvenTab(url: url, title: "Same"), AvenTab(url: url, title: "Same")]
        model.spaces[0].tabs = tabs
        model.spaces[0].name = "General"
        model.spaces[0].selectedTabID = tabs[0].id
        ids = tabs.map(\.id)
        try JSONEncoder().encode(model).write(to: file)
        owner = try DesktopWorkspace(path: file.path)
    }

    private func open() throws -> DesktopTabSwitcher {
        try XCTUnwrap(
            DesktopTabSwitcher(
                owner: owner, windowID: owner.primaryWindowID, platform: .macOS,
                ownership: { _ in .regular(elsewhere: self.elsewhere) }, previous: ids[1],
                loaded: [], backward: false))
    }

    private func event(_ transfer: Transfer, _ suffix: String = "1|pick|1") -> Data {
        Data("1|\(transfer.window.uuidString)|\(transfer.session.uuidString)|\(suffix)".utf8)
    }

    func testDuplicateTitlesAndOneTimeExactEvent() throws {
        let transfer = Transfer(hold: try open())
        let data = try XCTUnwrap(transfer.frame(revision: 1))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["version", "layout", "revision", "window", "session", "selected", "rows"])
        XCTAssertEqual(json["window"] as? String, owner.primaryWindowID.uuidString)
        XCTAssertEqual(json["session"] as? String, transfer.session.uuidString)
        XCTAssertEqual(json["selected"] as? Int, 1)
        let expected = ["title": "Same", "space": "General"]
        XCTAssertEqual(json["rows"] as? [[String: String]], [expected, expected])
        let other = Transfer(hold: try open())
        XCTAssertNil(transfer.resolve(event(other), admitted: true))
        XCTAssertEqual(transfer.resolve(event(transfer), admitted: true), ids[1])
        XCTAssertNil(transfer.resolve(event(transfer), admitted: true))
        XCTAssertNil(transfer.frame(revision: 2))
    }

    func testOnlyLatestMountCanResolveTheSameHold() throws {
        let hold = try open()
        let old = Transfer(hold: hold)
        XCTAssertNotNil(old.frame(revision: 1))
        let current = Transfer(hold: hold)
        XCTAssertNil(old.resolve(event(old), admitted: true))
        XCTAssertNotNil(current.frame(revision: 1))
        XCTAssertNil(old.frame(revision: 2))
        XCTAssertNil(old.resolve(event(old, "2|pick|1"), admitted: true))
        XCTAssertEqual(current.resolve(event(current), admitted: true), ids[1])
    }

    func testMalformedCurrentPickConsumesFrame() throws {
        for invalid in ["1|pick|2", "1|pick|01", "1|pick|1\n", "1|close|1"] {
            let transfer = Transfer(hold: try open())
            XCTAssertNotNil(transfer.frame(revision: 1))
            XCTAssertNil(transfer.resolve(event(transfer, invalid), admitted: true))
            XCTAssertNil(transfer.resolve(event(transfer), admitted: true))
        }
    }

    func testSupersededFramesAndDeniedPicks() throws {
        let hold = try open()
        let transfer = Transfer(hold: hold)
        XCTAssertNil(transfer.frame(revision: 0))
        XCTAssertNotNil(transfer.frame(revision: 1))
        XCTAssertNil(transfer.frame(revision: 1))
        XCTAssertNil(transfer.resolve(event(transfer), admitted: true))
        XCTAssertNotNil(transfer.frame(revision: 2))
        _ = hold.refresh(try XCTUnwrap(hold.choices), stepBackward: false)
        XCTAssertNil(transfer.resolve(event(transfer, "2|pick|0"), admitted: true))
        XCTAssertNotNil(transfer.frame(revision: 3))
        XCTAssertNil(transfer.resolve(event(transfer, "2|pick|0"), admitted: true))
        XCTAssertNil(transfer.resolve(event(transfer, "3|pick|0"), admitted: false))
        XCTAssertNil(transfer.resolve(event(transfer, "3|pick|0"), admitted: true))
    }

    func testAnyRowOrSpaceChangeInvalidatesDisplayedChoices() throws {
        let transfer = Transfer(hold: try open())
        XCTAssertNotNil(transfer.frame(revision: 1))
        try owner.mutate { $0.spaces[0].tabs[0].title = "Other" }
        XCTAssertNil(transfer.resolve(event(transfer), admitted: true))
        let renamed = Transfer(hold: try open())
        XCTAssertNotNil(renamed.frame(revision: 1))
        try owner.mutate { $0.spaces[0].name = "Moved" }
        XCTAssertNil(renamed.resolve(event(renamed), admitted: true))
        let lost = Transfer(hold: try open())
        XCTAssertNotNil(lost.frame(revision: 1))
        elsewhere = [ids[0]]
        XCTAssertNil(lost.resolve(event(lost), admitted: true))
    }

    func testAddressFallbackIsHostOnlyAndGalleryIsSeparate() throws {
        try owner.mutate { model in
            model.spaces[0].tabs[0].title = model.spaces[0].tabs[0].url.absoluteString
        }
        let transfer = Transfer(hold: try open())
        let data = try XCTUnwrap(transfer.frame(revision: 1))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(json["rows"] as? [[String: String]])
        XCTAssertEqual(rows.first?["title"], "example.test")
        try owner.mutate { model in
            var preferences = BrowserPreferences()
            preferences.tabSwitcher.layout = .gallery
            model.preferences = preferences
        }
        XCTAssertNil(transfer.resolve(event(transfer), admitted: true))
        XCTAssertNil(try Transfer(hold: open()).frame(revision: 1))
    }
}

extension DesktopTabSwitcherTransferTests {
    func testPrivateProjectionHasItsOwnRowsAndCannotCrossWindows() throws {
        let privateWindow = try owner.openPrivateWindow(from: nil)
        let space = try XCTUnwrap(privateWindow.snapshot?.selectedSpaceID)
        let id = try XCTUnwrap(
            privateWindow.apply(.addTab, id: space.uuidString, value: "https://private.test/", argument: "Private tab"))
        XCTAssertNil(
            DesktopTabSwitcher(
                privateWindow: privateWindow, generation: owner.primaryWindowID,
                platform: .windows, previous: ids[0], loaded: Set(ids), backward: false))
        let hold = try XCTUnwrap(
            DesktopTabSwitcher(
                privateWindow: privateWindow, generation: privateWindow.generation,
                platform: .windows, previous: ids[0], loaded: Set(ids), backward: false))
        let transfer = Transfer(hold: hold)
        let data = try XCTUnwrap(transfer.frame(revision: 1))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["window"] as? String, privateWindow.generation.uuidString)
        XCTAssertEqual(json["rows"] as? [[String: String]], [["title": "Private tab", "space": "Private Browsing"]])
        let wrong = Data("1|\(owner.primaryWindowID.uuidString)|\(transfer.session.uuidString)|1|pick|0".utf8)
        XCTAssertNil(transfer.resolve(wrong, admitted: true))
        XCTAssertEqual(transfer.resolve(event(transfer, "1|pick|0"), admitted: true), id)
    }

    func testRejectsInvalidTextAndOversizePayloads() throws {
        for invalid in ["\u{0}", "  ", String(repeating: "a", count: 1_048_576)] {
            try owner.mutate { $0.spaces[0].tabs[0].title = invalid }
            let transfer = Transfer(hold: try open())
            XCTAssertNil(transfer.frame(revision: 1))
            XCTAssertNil(transfer.resolve(event(transfer), admitted: true))
        }
    }
}
