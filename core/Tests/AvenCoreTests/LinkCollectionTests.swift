import XCTest

@testable import AvenCore

final class LinkCollectionTests: XCTestCase {
    func testReviewFollowsNestedAndSplitOrderWithIndependentDuplicates() throws {
        var space = AvenSpace(name: "Personal", profileID: UUID())
        var parent = AvenFolder(name: "Reading")
        parent.collapsed = true
        var child = AvenFolder(name: "Later")
        child.parentID = parent.id
        space.folders = [parent, child]
        space.pinsCollapsed = true
        let url = try XCTUnwrap(URL(string: "https://guide.test/"))
        var pin = AvenTab(url: url, title: "Saved", pinned: true)
        pin.folderID = child.id
        pin.url = try XCTUnwrap(URL(string: "https://elsewhere.test/"))
        pin.title = "Unrelated"
        let left = AvenTab(url: url, title: "Second\n\u{202E}copy")
        let right = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/?topic=abc")), title: "Search")
        space.tabs = [right, left, pin]
        space.splits = [AvenSplit(tabIDs: [left.id, right.id], layout: .sideBySide, anchor: right.id)]
        let all = try XCTUnwrap(LinkCollection(space: space, scope: .space, isPrivate: false))
        XCTAssertEqual(all.document.items.map(\.title), ["Saved", "Second copy", "Search"])
        XCTAssertEqual(
            all.document.items.map(\.address), [url.absoluteString, url.absoluteString, right.url.absoluteString])
        XCTAssertEqual(all.document.folders, ["Reading", "Later"])
        XCTAssertEqual(all.document.items.first?.path, [0, 1])
        XCTAssertTrue(all.document.hasParameters)
        XCTAssertEqual(all.document.items[1].split, .sideBySide)
        let bytes = try JSONEncoder().encode(all.document)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(space.id.uuidString))
        var recipient = Workspace()
        let home = recipient.spaces[0].id
        let newSpace = try XCTUnwrap(recipient.addCollection(all.document, to: home, isPrivate: false))
        XCTAssertNotEqual(newSpace, home)
        let copy = try XCTUnwrap(recipient.spaces.last)
        XCTAssertNotEqual(copy.tabs.first?.id, pin.id)
        XCTAssertEqual(LinkCollection(space: copy, scope: .space, isPrivate: false)?.document, all.document)
        let folder = try XCTUnwrap(LinkCollection(space: space, scope: .folder(parent.id), isPrivate: false))
        XCTAssertEqual(folder.document.items.map(\.title), ["Saved"])
        XCTAssertEqual(recipient.addCollection(folder.document, to: home, isPrivate: false), home)
        XCTAssertEqual(recipient.spaces[0].folders.map(\.name), ["Reading", "Later"])
        let selection = LinkCollection(space: space, scope: .tabs([right.id, left.id]), isPrivate: false)
        XCTAssertEqual(selection?.document.items.map(\.title), ["Second copy", "Search"])
        let split = try XCTUnwrap(LinkCollection(space: space, scope: .split(space.splits[0].id), isPrivate: false))
        XCTAssertEqual(split.document.items.first?.split, .sideBySide)
        var malformed = split.document
        malformed.items.removeLast()
        let before = recipient
        XCTAssertNil(recipient.addCollection(malformed, to: home, isPrivate: false))
        XCTAssertNil(recipient.addCollection(split.document, to: home, isPrivate: true))
        XCTAssertEqual(recipient, before)
        XCTAssertNil(LinkCollection(space: space, scope: .folder(UUID()), isPrivate: false))
        XCTAssertNil(LinkCollection(space: space, scope: .space, isPrivate: true))
        space.tabs[2].customTitle = "Reading guide"
        let renamed = LinkCollection(space: space, scope: .folder(parent.id), isPrivate: false)
        XCTAssertEqual(renamed?.document.items.first?.title, "Reading guide")
        space.tabs[2].pendingWebNavigation = true
        XCTAssertEqual(LinkCollection(space: space, scope: .folder(parent.id), isPrivate: false), renamed)
        space.protection = SpaceProtectionSettings(method: .password)
        XCTAssertNil(LinkCollection(space: space, scope: .tabs([right.id, left.id]), isPrivate: false))
    }

    func testRejectsIneligibleContentAndFlagsFragments() throws {
        var space = AvenSpace(name: "Work", profileID: UUID())
        for address in [
            "http://localhost:3000/path", "https://app.localhost/", "http://127.0.0.1/", "http://[::1]/",
            "https://router.local/", "http://intranet/", "http://10.0.0.1/", "http://127.1/", "http://[fc00::1]/",
            "file:///private/local", "chrome://settings/", "https://user:secret@host.test/",
            "https://site.test/?a=1&%74oken=sensitive", "https://site.test/#access_token=private",
            "https://site.test/?X-Amz-Signature=signed", "https://site.test/?password=private",
        ] {
            space.tabs.append(AvenTab(url: try XCTUnwrap(URL(string: address))))
        }
        let url = try XCTUnwrap(URL(string: "https://example.test/#intro"))
        var pending = AvenTab(url: url)
        pending.pendingWebNavigation = true
        var live = AvenTab(url: url)
        live.liveItem = LiveFolderItem(key: "private", url: url, title: "Project")
        var folio = AvenTab(url: url)
        folio.folioID = UUID()
        var borrowed = AvenTab(url: url)
        borrowed.keepsSourceProfile = true
        var foreign = AvenTab(url: url)
        foreign.profileID = UUID()
        space.tabs += [pending, live, folio, borrowed, foreign]
        XCTAssertNil(LinkCollection(space: space, scope: .space, isPrivate: false))
        let eligible = AvenTab(url: url, title: "https://reader:secret@example.test")
        space.tabs.append(eligible)
        let split = AvenSplit(tabIDs: [foreign.id, eligible.id], layout: .sideBySide, anchor: foreign.id)
        space.splits = [split]
        XCTAssertNil(LinkCollection(space: space, scope: .split(split.id), isPrivate: false))
        let snapshot = try XCTUnwrap(LinkCollection(space: space, scope: .space, isPrivate: false))
        XCTAssertTrue(snapshot.document.hasParameters)
        XCTAssertEqual(snapshot.document.items.map(\.title), ["example.test"])
    }
}
