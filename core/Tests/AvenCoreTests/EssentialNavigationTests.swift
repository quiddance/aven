import Foundation
import XCTest

@testable import AvenCore

final class EssentialNavigationTests: XCTestCase {
    func testAddressBarSubmissionsNeverReplaceAnEssential() throws {
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/home")), pinned: true)
        XCTAssertEqual(CommandBarSession.navigationTab(editingCurrent: true, selectedTab: tab), tab.id)
        tab.essential = true
        XCTAssertNil(CommandBarSession.navigationTab(editingCurrent: true, selectedTab: tab))
        tab.pinned = false
        tab.essential = nil
        XCTAssertEqual(CommandBarSession.navigationTab(editingCurrent: true, selectedTab: tab), tab.id)
        XCTAssertNil(CommandBarSession.navigationTab(editingCurrent: false, selectedTab: tab))
        XCTAssertNil(CommandBarSession.navigationTab(editingCurrent: true, selectedTab: nil))
    }

    func testEssentialNewPagesUseQuickViewWhileExplicitCommandsAndSamePageLinksKeepTheirRules() throws {
        var preferences = BrowserPreferences()
        preferences.quickViewPinnedLinks = false
        preferences.quickViewShiftClick = false
        let url = try XCTUnwrap(URL(string: "https://example.test/next"))
        func presentation(
            essential: Bool = true, newPage: Bool = true, noModifiers: Bool = true,
            contextMenu: Bool = false, glance: Bool = false, address: URL? = nil
        ) -> LinkPresentation? {
            preferences.linkPresentation(
                address ?? url, openerPinned: true, openerEssential: essential,
                glanceChord: glance, shiftOnly: false, noModifiers: noModifiers,
                fromContextMenu: contextMenu, opensNewPage: newPage)
        }
        XCTAssertEqual(presentation(), .quickView)
        XCTAssertEqual(presentation(noModifiers: false), .quickView)
        XCTAssertNil(presentation(newPage: false))
        XCTAssertNil(presentation(essential: false))
        XCTAssertNil(presentation(contextMenu: true))
        XCTAssertEqual(presentation(noModifiers: false, glance: true), .glance)
        XCTAssertNil(presentation(address: try XCTUnwrap(URL(string: "chrome://settings"))))
    }
}
