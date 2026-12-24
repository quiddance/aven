import Foundation
import XCTest

@testable import AvenCore

final class SpaceSymbolsTests: XCTestCase {
    func testTabIconsRoundTripSharedPresetsAndLegacyCharacters() throws {
        var workspace = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].tabs = [tab]
        for symbol in SpaceSymbols.presets.map(\.symbol) + ["🌿", "👩🏽‍💻", "X"] {
            XCTAssertTrue(workspace.setTabIcon(tab.id, icon: symbol), symbol)
            try workspace.validate()
            let restored = try WorkspaceSnapshot.decode(
                WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
            ).workspace
            XCTAssertEqual(restored.spaces[0].tabs.first?.icon, symbol)
        }
        XCTAssertFalse(workspace.setTabIcon(tab.id, icon: "unknown.symbol"))
        XCTAssertTrue(workspace.setTabIcon(tab.id, icon: nil))
        XCTAssertEqual(workspace.spaces[0].tabs.first, tab)
    }

    func testNamedSourceIconsUseSharedPresetsAndKeepEmoji() {
        XCTAssertEqual(SpaceSymbols.presets.count, 84)
        let symbols = Set(SpaceSymbols.presets.map(\.symbol))
        XCTAssertEqual(symbols.count, SpaceSymbols.presets.count)
        for (alias, symbol) in SpaceSymbols.importedAliases {
            XCTAssertTrue(symbols.contains(symbol))
            XCTAssertEqual(SpaceSymbols.imported(alias), symbol)
        }
        for (source, symbol) in [
            ("construction", "hammer.fill"), ("flash", "bolt.fill"), ("github", "github"),
            ("planet", "planet"), ("code", "code"), ("bookmark", "bookmark.fill"),
            ("chrome://browser/skin/zen-icons/selectable/cafe.svg", "cup.and.saucer.fill"),
            ("chrome://browser/skin/zen-icons/selectable/school.svg", "graduationcap.fill"),
        ] { XCTAssertEqual(SpaceSymbols.imported(source), symbol) }
        for emoji in ["🏡", "👨‍👩‍👧", "🇬🇪", "💻"] { XCTAssertEqual(SpaceSymbols.imported(emoji), emoji) }
        for invalid in [
            nil, "", "unknown-symbol", "\n", "https://example.test/home.svg",
            "chrome://browser/skin/zen-icons/selectable/../home.svg", String(repeating: "a", count: 513),
        ] {
            XCTAssertEqual(SpaceSymbols.imported(invalid), "circle.fill")
        }
    }

    func testArcNamedAndLegacyEmojiMetadataSurviveRemapping() throws {
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: testFixtureData()) as? [String: Any])
        var sidebar = try XCTUnwrap(data["sidebar"] as? [String: Any])
        var containers = try XCTUnwrap(sidebar["containers"] as? [[String: Any]])
        let container = try XCTUnwrap(containers.firstIndex { $0["spaces"] != nil })
        var spaces = try XCTUnwrap(containers[container]["spaces"] as? [Any])
        let icons: [Int: [String: Any]] = [1: ["icon": "construction"], 3: ["emoji": 128187], 5: ["icon": "github"]]
        for (index, icon) in icons {
            var value = try XCTUnwrap(spaces[index] as? [String: Any])
            value["customInfo"] = ["iconType": icon]
            spaces[index] = value
        }
        containers[container]["spaces"] = spaces; sidebar["containers"] = containers; data["sidebar"] = sidebar
        let parsed = try ArcSidebarImport(data: JSONSerialization.data(withJSONObject: data))
        let additions = ArcSidebarImport.additions(
            organization: parsed, profiles: [("Default", "Home"), ("Profile 2", "Work")], includingSpaces: true)
        XCTAssertEqual(additions.spaces.map(\.symbol), ["hammer.fill", "💻", "github"])
    }
}
