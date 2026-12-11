import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class RetainedQuickViewTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, [AvenTab], UUID) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let tabs = try ["first", "second", "plain"].map {
            AvenTab(url: try XCTUnwrap(URL(string: "https://\($0).test/")))
        }
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].selectedTabID = tabs[0].id
        try JSONEncoder().encode(workspace).write(to: path)
        try body(DesktopWorkspace(path: path.path), tabs, workspace.spaces[0].profileID)
    }

    func testIndependentChildrenRejectDuplicatesAndKeepOtherChildWhenCloseIsCanceled() throws {
        try withWorkspace { owner, tabs, profile in
            let firstPage = UUID(), secondPage = UUID()
            let first = try XCTUnwrap(
                owner.beginQuickView(source: tabs[0].id, page: firstPage, profile: profile, in: nil))
            try owner.mutate { $0.spaces[0].selectedTabID = tabs[1].id }
            let second = try XCTUnwrap(
                owner.beginQuickView(source: tabs[1].id, page: secondPage, profile: profile, in: nil))
            XCTAssertNil(owner.beginQuickView(source: tabs[0].id, page: UUID(), profile: profile, in: nil))
            XCTAssertNil(owner.beginQuickView(source: tabs[2].id, page: firstPage, profile: profile, in: nil))
            XCTAssertTrue(owner.hasPresentedQuickView(in: nil))
            XCTAssertNil(owner.requestQuickViewClose(id: first, page: firstPage, in: UUID()))
            XCTAssertNil(owner.requestQuickViewClose(id: first, page: secondPage, in: nil))
            let request = try XCTUnwrap(owner.requestQuickViewClose(id: first, page: firstPage, in: nil))
            XCTAssertTrue(
                owner.finishQuickViewClose(id: first, page: firstPage, request: request, closed: false, in: nil))
            XCTAssertTrue(owner.retainsQuickView(source: tabs[0].id, profile: profile, in: nil))
            XCTAssertTrue(owner.retainsQuickView(source: tabs[1].id, profile: profile, in: nil))
            let retry = try XCTUnwrap(owner.requestQuickViewClose(id: first, page: firstPage, in: nil))
            XCTAssertFalse(
                owner.finishQuickViewClose(id: first, page: firstPage, request: request, closed: true, in: nil))
            XCTAssertTrue(owner.finishQuickViewClose(id: first, page: firstPage, request: retry, closed: true, in: nil))
            XCTAssertFalse(owner.retainsQuickView(source: tabs[0].id, profile: profile, in: nil))
            XCTAssertTrue(owner.discardQuickView(id: second, page: secondPage, in: nil))
        }
    }

    func testSelectedSourceControlsPresentationAndPromotionWithoutRetiringAnotherPreview() throws {
        try withWorkspace { owner, tabs, profile in
            let firstPage = UUID(), secondPage = UUID()
            let first = try XCTUnwrap(
                owner.beginQuickView(source: tabs[0].id, page: firstPage, profile: profile, in: nil))
            try owner.mutate { $0.spaces[0].selectedTabID = tabs[1].id }
            let second = try XCTUnwrap(
                owner.beginQuickView(source: tabs[1].id, page: secondPage, profile: profile, in: nil))
            XCTAssertThrowsError(
                try owner.promoteQuickView(
                    id: first, page: firstPage, profile: profile,
                    address: "https://preview.test/first", title: "First", in: nil))
            try owner.mutate { $0.spaces[0].selectedTabID = tabs[2].id }
            XCTAssertFalse(owner.hasPresentedQuickView(in: nil))
            try owner.mutate { $0.spaces[0].selectedTabID = tabs[0].id }
            XCTAssertTrue(owner.hasPresentedQuickView(in: nil))
            XCTAssertEqual(
                try owner.promoteQuickView(
                    id: first, page: firstPage, profile: profile,
                    address: "https://preview.test/first", title: "First", in: nil), first)
            XCTAssertTrue(owner.retainsQuickView(source: tabs[1].id, profile: profile, in: nil))
            XCTAssertTrue(owner.discardQuickView(id: second, page: secondPage, in: nil))
        }
    }

    func testHiddenPreviewNavigationRequiresExactRetainedEnrollment() throws {
        try withWorkspace { owner, tabs, profile in
            let page = UUID()
            let preview = try XCTUnwrap(owner.beginQuickView(source: tabs[0].id, page: page, profile: profile, in: nil))
            try owner.mutate { $0.spaces[0].selectedTabID = tabs[1].id }
            let url = try XCTUnwrap(URL(string: "https://preview.test/next"))
            XCTAssertNil(desktopHoverProfile(owner, child: nil, source: tabs[0].id, profile: profile, url: url))
            XCTAssertEqual(
                desktopHoverProfile(
                    owner, child: nil, source: tabs[0].id, profile: profile,
                    url: url, previewProfile: profile, canReopen: false), profile)
            XCTAssertNil(
                desktopHoverProfile(
                    owner, child: nil, source: tabs[0].id, profile: profile,
                    url: url, previewProfile: UUID(), canReopen: false))
            XCTAssertTrue(owner.discardQuickView(id: preview, page: page, in: nil))
            XCTAssertNil(
                desktopHoverProfile(
                    owner, child: nil, source: tabs[0].id, profile: profile,
                    url: url, previewProfile: profile, canReopen: false))
        }
    }
}
