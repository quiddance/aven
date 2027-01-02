import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandStatusTests: XCTestCase {
    private func fixture(name: String = "Docs", pages: Int = 0) throws -> (
        DesktopWorkspace, DesktopCommandBar, SearchProvider
    ) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var model = Workspace()
        if pages > 0 {
            let tabs = try (0..<pages).map { index in
                AvenTab(url: try XCTUnwrap(URL(string: "https://pane\(index).test/")))
            }
            model.spaces[0].tabs = tabs
            model.spaces[0].selectedTabID = tabs[0].id
            if pages == SplitLayout.limit {
                model.spaces[0].splits = [AvenSplit(tabIDs: tabs.map(\.id), layout: .grid, anchor: tabs[0].id)]
            }
        }
        let provider = try XCTUnwrap(SearchProvider(name: name, queryURL: "https://docs.test/?q={query}"))
        var preferences = ProfilePreferences()
        preferences.searchProviders = [provider]
        model.profiles[0].preferences = preferences
        try JSONEncoder().encode(model).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        return (owner, try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false)), provider)
    }

    private func frame(_ transfer: DesktopCommandTransfer) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(transfer.refresh())) as? [String: Any])
    }

    private func status(_ transfer: DesktopCommandTransfer) throws -> NSDictionary {
        try XCTUnwrap(frame(transfer)["status"] as? NSDictionary)
    }

    private func unavailable(_ bar: DesktopCommandBar) throws {
        let request = try XCTUnwrap(bar.beginHistory())
        XCTAssertTrue(
            bar.finishHistory(token: request.token, profile: request.profile, count: -1, counted: true) { _ in
                XCTFail("No history read expected")
                return nil
            })
    }

    private func split(_ transfer: DesktopCommandTransfer, _ guidance: DesktopCommandTransfer.SplitGuidance)
        throws -> String?
    {
        let bytes = try XCTUnwrap(transfer.refresh(splitGuidance: guidance))
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        return (value["status"] as? [String: Any])?["split"] as? String
    }

    func testSplitRefusalRequiresDisplayedDestinationAndExpiresOnEdit() throws {
        for (pages, reason) in [(0, "noPage"), (SplitLayout.limit, "full")] {
            let (owner, bar, _) = try fixture(pages: pages)
            defer { withExtendedLifetime(owner) {} }
            let editor = UUID()
            let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: false, editorID: editor)
            XCTAssertTrue(transfer.commitEdit(editor: editor, generation: 1, draft: "https://destination.test/"))
            let before = owner.rawSnapshot
            let lookup = bar.editorLookup
            XCTAssertNil(try split(transfer, .available))
            let refused = DesktopCommandTransfer.SplitGuidance.refused(session: transfer.session, revision: 1)
            XCTAssertNil(transfer.refresh(splitGuidance: .refused(session: UUID(), revision: 1)))
            XCTAssertEqual(try split(transfer, refused), reason)
            XCTAssertEqual(owner.rawSnapshot, before)
            XCTAssertEqual(bar.editorLookup, lookup)
            XCTAssertNil(transfer.refresh(splitGuidance: refused))
            XCTAssertTrue(transfer.commitEdit(editor: editor, generation: 2, draft: "https://destination.test/"))
            XCTAssertNil(transfer.refresh(splitGuidance: .refused(session: transfer.session, revision: 2)))
            XCTAssertNil(try frame(transfer)["status"])
        }
    }

    func testSplitGuidanceIsOptInAndRejectsCommandsAndStaleOwners() throws {
        let (owner, bar, _) = try fixture(pages: 1)
        XCTAssertTrue(bar.configureCatalog(.all))
        let editor = UUID()
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: false, editorID: editor)
        XCTAssertTrue(transfer.commitEdit(editor: editor, generation: 1, draft: "https://destination.test/"))
        XCTAssertNil(try frame(transfer)["status"])
        XCTAssertEqual(try split(transfer, .available), "ready")
        XCTAssertTrue(transfer.commitEdit(editor: editor, generation: 2, draft: ">library"))
        XCTAssertNil(try split(transfer, .available))
        bar.moveSelection(1)
        XCTAssertNil(transfer.refresh(splitGuidance: .refused(session: transfer.session, revision: 3)))
        let legacy = DesktopCommandTransfer(bar: bar, includeFrequent: false)
        XCTAssertNil(legacy.refresh(splitGuidance: .available))
        let adding = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: true))
        let excluded = DesktopCommandTransfer(bar: adding, includeFrequent: false, editorID: UUID())
        XCTAssertNil(excluded.refresh(splitGuidance: .available))
        try owner.mutate { workspace in
            let other = AvenSpace(name: "Other", profileID: workspace.profiles[0].id)
            workspace.spaces.append(other)
            workspace.selectedSpaceID = other.id
        }
        XCTAssertNil(transfer.refresh(splitGuidance: .available))
    }

    func testEmptyHintsFollowCommittedEditorOnlyAndDoNotIncludeTheDraft() throws {
        let (owner, bar, _) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let legacy = DesktopCommandTransfer(bar: bar, includeFrequent: true)
        XCTAssertNil(try frame(legacy)["status"])
        let editor = UUID()
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true, editorID: editor)
        XCTAssertEqual(try status(transfer), ["historyUnavailable": false, "empty": "start"])
        // Windows checks raw input, even when whitespace leaves no navigation row.
        XCTAssertTrue(transfer.commitEdit(editor: editor, generation: 1, draft: " "))
        XCTAssertEqual(try status(transfer), ["historyUnavailable": false, "empty": "query"])
        try unavailable(bar)
        XCTAssertEqual(try status(transfer), ["historyUnavailable": true, "empty": "start"])
        XCTAssertNil(try frame(legacy)["status"])
        XCTAssertTrue(bar.configureCatalog(.all))
        let draft = ">unmatched-synthetic-command-420197"
        XCTAssertTrue(transfer.commitEdit(editor: editor, generation: 2, draft: draft))
        let data = try XCTUnwrap(transfer.refresh())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(draft))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["status"] as? NSDictionary, ["historyUnavailable": false, "empty": "commands"])
        bar.setQuery("")
        XCTAssertNil(transfer.refresh())
    }

    func testUnavailableWithRowsOmitsHintAndInvalidatesOldActionsEvenAfterAnotherProjection() throws {
        let (owner, bar, _) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        XCTAssertTrue(bar.enableNewDocument())
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true, editorID: UUID())
        XCTAssertNil(try frame(transfer)["status"])
        let selection = Data(
            """
            {"handle":1,"kind":"result","revision":1,"session":"\(transfer.session.uuidString)","version":1}
            """.utf8)
        XCTAssertEqual(transfer.resolve(selection), .newDocument)
        try unavailable(bar)
        XCTAssertNotNil(bar.projectedRows(includeFrequent: true))
        XCTAssertNil(transfer.resolve(selection))
        XCTAssertEqual(try status(transfer), ["historyUnavailable": true])
        XCTAssertNil(transfer.resolve(selection))
        let dismissal = "2|\(transfer.session)|1|\(transfer.revision)|0"
        XCTAssertNotNil(bar.beginHistory())
        XCTAssertNotNil(bar.projectedRows(includeFrequent: true))
        XCTAssertFalse(transfer.consumeDismissal(dismissal, opening: 1))
        XCTAssertNil(try frame(transfer)["status"])
        let fresh = "2|\(transfer.session)|1|\(transfer.revision)|0"
        XCTAssertTrue(transfer.consumeDismissal(fresh, opening: 1))
        XCTAssertFalse(transfer.consumeDismissal(fresh, opening: 1))
    }

    func testProviderHintCarriesOnlyCurrentDisplayName() throws {
        try checkProvider(name: "Docs", display: "Docs")
        try checkProvider(name: "Docs\tSearch\nHelp", display: "Docs Search Help")
    }

    private func checkProvider(name: String, display: String) throws {
        let (owner, bar, provider) = try fixture(name: name)
        defer { withExtendedLifetime(owner) {} }
        bar.setQuery("Docs")
        let initial = DesktopCommandTransfer(bar: bar, includeFrequent: true, editorID: UUID())
        let list = try XCTUnwrap(frame(initial)["list"] as? [[String: Any]])
        let row = try XCTUnwrap(list.first { $0["hint"] as? String == "Press Tab to search" })
        let handle = try XCTUnwrap(row["handle"] as? UInt64)
        let click = Data(
            """
            {"handle":\(handle),"kind":"result","revision":1,"session":"\(initial.session.uuidString)","version":1}
            """.utf8)
        XCTAssertNotNil(initial.consume(click, expected: .provider(provider.id)))
        XCTAssertNil(initial.refresh())
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true, editorID: UUID())
        XCTAssertEqual(try status(transfer), ["historyUnavailable": false, "empty": "provider", "provider": display])
        XCTAssertEqual(bar.providerName, name)
        bar.clearProvider()
        XCTAssertNil(transfer.refresh())
    }
}
