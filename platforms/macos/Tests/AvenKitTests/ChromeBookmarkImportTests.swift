import AvenCore
import Foundation
import XCTest

@testable import AvenKit

@MainActor
final class ChromeBookmarkImportTests: XCTestCase {
    private func tree(_ name: String) -> Data {
        let link = name.isEmpty ? "" : #"{"type":"url","name":"\#(name)","url":"https://\#(name).example/"}"#
        return Data(#"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[\#(link)]}}}"#.utf8)
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Application Support/Google/Chrome/Default"),
            withIntermediateDirectories: true)
        return root
    }

    func testCombinedPreviewAndImportStayInsideOneSelectedProfile() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let chrome = root.appendingPathComponent("Application Support/Google/Chrome")
        let folder = chrome.appendingPathComponent("Default")
        let account = folder.appendingPathComponent("AccountBookmarks")
        let local = folder.appendingPathComponent("Bookmarks")
        let sibling = chrome.appendingPathComponent("Profile 2")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try tree("other").write(to: sibling.appendingPathComponent("AccountBookmarks"))
        try tree("account").write(to: account)
        func selected(_ url: URL) throws -> LocalBrowserImport {
            try XCTUnwrap(
                LocalBrowserImport.discover(
                    source: .chrome, includeProfileData: false, diaExport: nil, selectedFolder: url,
                    requiresSelection: true, library: root))
        }
        let only = try selected(folder)
        XCTAssertEqual(only.defaultCategories, [.bookmarks])
        XCTAssertEqual(only.preview().bookmarks?.pins, 1)
        XCTAssertEqual(try selected(chrome).preview().bookmarks?.pins, 2)
        try tree("local").write(to: local)
        XCTAssertEqual(only.preview().bookmarks?.pins, 1)
        let plan = try selected(folder)
        let preview = plan.preview()
        XCTAssertEqual(preview.bookmarks?.pins, 2)
        XCTAssertEqual(preview.bookmarks?.folders, 1)
        XCTAssertTrue(preview.issues.isEmpty)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let report = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks])
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(report.profilesCreated, 1)
        XCTAssertEqual(store.workspace.spaces.last?.tabs.map(\.title), ["local", "account"])
        XCTAssertEqual(try Data(contentsOf: account), tree("account"))
        XCTAssertEqual(try Data(contentsOf: local), tree("local"))
    }

    func testFailedSiblingGetsOwnResultAndLeavesValidBookmarksIntact() async throws {
        for bad in ChromeBookmarkStore.allCases {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let folder = root.appendingPathComponent("Application Support/Google/Chrome/Default")
            for kind in ChromeBookmarkStore.allCases {
                try (kind == bad ? Data("invalid".utf8) : tree("valid")).write(
                    to: folder.appendingPathComponent(kind.rawValue))
            }
            let plan = LocalBrowserImport(source: .chrome, library: root, includeProfileData: false)
            let preview = plan.preview()
            XCTAssertEqual(preview.bookmarks?.pins, 1)
            XCTAssertTrue(try XCTUnwrap(preview.issues.first).contains("HTML"))
            let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
            defer { store.shutdown() }
            var progress = BrowserImportProgress(source: plan, categories: [.bookmarks], extensions: [])
            let report = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks]) {
                progress.receive($0)
            }
            XCTAssertTrue(report.hasFailures)
            XCTAssertTrue(report.hasImportedData)
            XCTAssertEqual(progress.rows.first?.failures, 1)
            XCTAssertEqual(report.profiles.first?.rows.last?.title, bad.title)
            XCTAssertEqual(store.workspace.spaces.last?.tabs.map(\.title), ["valid"])
        }
    }

    func testUnavailableOrEmptyBookmarksDoNotCreateDestination() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Application Support/Google/Chrome/Default")
        let file = folder.appendingPathComponent("AccountBookmarks")
        let local = folder.appendingPathComponent("Bookmarks")
        try tree("").write(to: local)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace.spaces.count
        for data in [
            tree(""), Data("corrupt".utf8), Data(), Data(repeating: 0, count: BookmarkImport.maximumFileSize + 1),
        ] {
            try data.write(to: file)
            let plan = LocalBrowserImport(source: .chrome, library: root, includeProfileData: false)
            let report = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks])
            XCTAssertEqual(report.hasFailures, data != tree(""))
            XCTAssertEqual(report.profilesCreated, 0)
            XCTAssertEqual(store.workspace.spaces.count, before)
        }
    }

    func testEachProfileFinishesOnceIncludingEmptyAndDamagedSources() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let chrome = root.appendingPathComponent("Application Support/Google/Chrome")
        for (id, data) in [
            ("Default", tree("same")), ("Profile 1", tree("same")), ("Profile 2", tree("")),
            ("Profile 3", Data("bad".utf8)), ("Profile 4", Data()),
        ] {
            let folder = chrome.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent("AccountBookmarks"))
        }
        let source = LocalBrowserImport(source: .chrome, library: root, includeProfileData: false)
        XCTAssertEqual(source.preview().bookmarks?.pins, 2)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        var progress = BrowserImportProgress(source: source, categories: [.bookmarks], extensions: [])
        let report = await store.importArc(try XCTUnwrap(source.chrome), categories: [.bookmarks]) {
            progress.receive($0)
        }
        XCTAssertEqual(report.profilesCreated, 2)
        XCTAssertEqual(Set(report.destinationProfiles).count, 2)
        XCTAssertEqual(report.profiles.map(\.id), ["Default", "Profile 1", "Profile 2", "Profile 3", "Profile 4"])
        XCTAssertEqual(store.workspace.spaces.suffix(2).map { $0.tabs.map(\.title) }, [["same"], ["same"]])
        XCTAssertEqual(progress.rows.first?.finished, 5)
        XCTAssertEqual(progress.rows.first?.complete, true)
        XCTAssertEqual(progress.rows.first?.failures, 2)
    }

    func testSymbolicLinkSubstitutionAfterPreviewIsRejected() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Application Support/Google/Chrome/Default")
        let account = folder.appendingPathComponent("AccountBookmarks")
        let outside = root.appendingPathComponent("outside")
        try tree("original").write(to: account)
        try tree("outside").write(to: outside)
        let plan = LocalBrowserImport(source: .chrome, library: root, includeProfileData: false)
        XCTAssertEqual(plan.preview().bookmarks?.pins, 1)
        try FileManager.default.removeItem(at: account)
        try FileManager.default.createSymbolicLink(at: account, withDestinationURL: outside)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let report = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks])
        XCTAssertTrue(report.hasFailures)
        XCTAssertFalse(report.hasImportedData)
        XCTAssertEqual(report.profilesCreated, 0)
    }
}
