import Foundation
import XCTest

@testable import AvenCore

final class SpaceEditorTests: XCTestCase {
    func testNewAndExistingProfilesLeaveSelectionToTheCaller() throws {
        var workspace = Workspace()
        let original = workspace
        let created = try XCTUnwrap(
            workspace.createSpace(
                name: "  Studio\n", symbol: "💻", profileID: nil,
                newProfile: AvenProfile(name: "  Design ", icon: "hammer.fill"), isPrivate: false))
        XCTAssertEqual(
            workspace.profiles,
            original.profiles + [
                AvenProfile(id: created.profile, name: "Design", icon: "hammer.fill")
            ])
        XCTAssertEqual(
            workspace.spaces.last,
            AvenSpace(id: created.space, name: "Studio", symbol: "💻", profileID: created.profile))
        let second = try XCTUnwrap(
            workspace.createSpace(
                name: "Review", symbol: "bookmark.fill", profileID: created.profile, newProfile: nil, isPrivate: false))
        XCTAssertEqual(second.profile, created.profile)
        XCTAssertNotEqual(second.space, created.space)
        XCTAssertEqual(workspace.profiles.count, original.profiles.count + 1)
        XCTAssertEqual(workspace.selectedSpaceID, original.selectedSpaceID)
    }

    func testRejectedCreationNeverLeavesAnOrphanProfile() {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let draft = AvenProfile(name: "Studio")
        func reject(
            _ name: String = "New", symbol: String = "circle.fill", existing: UUID? = nil,
            new: AvenProfile? = nil, isPrivate: Bool = false
        ) {
            let before = workspace
            XCTAssertNil(
                workspace.createSpace(
                    name: name, symbol: symbol, profileID: existing, newProfile: new, isPrivate: isPrivate))
            XCTAssertEqual(workspace, before)
        }
        reject(" \u{2003}\n", new: draft)
        reject(symbol: "not-a-symbol", new: draft)
        reject(new: AvenProfile(name: "   "))
        reject(new: AvenProfile(name: "Studio", icon: "not-an-icon"))
        reject(existing: profile, new: draft)
        reject(existing: UUID())
        reject(new: draft, isPrivate: true)
        workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        reject(existing: profile)
    }

    func testLinksFollowSidebarOrderIncludingHiddenPinsAndSplitPanes() throws {
        var space = AvenSpace(name: "Reading", profileID: UUID())
        var folder = AvenFolder(name: "Later")
        folder.collapsed = true
        space.folders = [folder]
        space.pinsCollapsed = true
        var essential = AvenTab(url: try XCTUnwrap(URL(string: "https://daily.test/")), pinned: true)
        essential.essential = true
        essential.customTitle = "Daily"
        var pin = AvenTab(
            url: try XCTUnwrap(URL(string: "https://reader:example@home.test/page")), title: "Home", pinned: true)
        pin.folderID = folder.id
        pin.url = try XCTUnwrap(URL(string: "https://away.test/"))
        pin.title = "Away"
        let address = try XCTUnwrap(URL(string: "http://reader:example@left.test/a"))
        let left = AvenTab(url: address, title: address.absoluteString)
        let right = AvenTab(url: try XCTUnwrap(URL(string: "https://right.test/b")), title: "Right")
        space.tabs = [right, left, pin, essential]
        space.splits = [AvenSplit(tabIDs: [left.id, right.id], layout: .sideBySide, anchor: right.id)]

        XCTAssertTrue(space.canShareWebLinks)
        XCTAssertEqual(
            space.webLinksText,
            """
            Reading

            Daily
            https://daily.test/

            Home
            https://home.test/page

            http://left.test/a
            http://left.test/a

            Right
            https://right.test/b
            """)
    }

    func testPendingDestinationAndTitleStayOutOfSpaceSharing() throws {
        var space = AvenSpace(name: "Reading", profileID: UUID())
        let pending = try XCTUnwrap(URL(string: "https://pending.test/"))
        var tab = AvenTab(url: pending, title: pending.absoluteString)
        tab.pendingWebNavigation = true
        space.tabs = [tab]
        XCTAssertFalse(space.canShareWebLinks)
        XCTAssertNil(space.webLinksText)

        var pin = AvenTab(url: try XCTUnwrap(URL(string: "https://saved.test/")), title: "Saved", pinned: true)
        pin.pendingWebNavigation = true
        pin.url = pending
        pin.title = pending.absoluteString
        space.tabs.append(pin)
        XCTAssertEqual(space.webLinksText, "Reading\n\nSaved\nhttps://saved.test/")
        space.tabs[1].pinnedTitle = nil
        XCTAssertEqual(space.webLinksText, "Reading\n\nhttps://saved.test/\nhttps://saved.test/")
    }

    func testOnlyUnprotectedSpacesWithWebPagesCanShare() throws {
        var space = AvenSpace(name: "Reading", profileID: UUID())
        var folio = AvenTab(url: try XCTUnwrap(URL(string: "https://folio.test/")), title: "Notebook")
        folio.folioID = UUID()
        space.tabs = [
            folio, AvenTab(url: URL(fileURLWithPath: "/draft")),
            AvenTab(url: try XCTUnwrap(URL(string: "about:blank"))),
        ]
        XCTAssertFalse(space.canShareWebLinks)
        XCTAssertNil(space.webLinksText)
        space.tabs.append(AvenTab(url: try XCTUnwrap(URL(string: "https://public.test/")), title: "Visible"))
        XCTAssertEqual(space.webLinksText, "Reading\n\nVisible\nhttps://public.test/")
        space.protection = SpaceProtectionSettings(method: .password)
        XCTAssertFalse(space.canShareWebLinks)
        XCTAssertNil(space.webLinksText)
    }
}
