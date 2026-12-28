import Foundation
import XCTest

@testable import AvenCore

final class ChromiumSessionImportTests: XCTestCase {
    private struct Snapshot {
        var data = Data([83, 78, 83, 83, 3, 0, 0, 0])

        func integer<T: FixedWidthInteger>(_ value: T) -> Data {
            withUnsafeBytes(of: value.littleEndian) { Data($0) }
        }

        func values(_ args: Int32...) -> Data { args.reduce(Data()) { $0 + integer($1) } }

        func text(_ string: String, wide: Bool) -> Data {
            var field = string.data(using: wide ? .utf16LittleEndian : .utf8)!
            let length = wide ? string.utf16.count : field.count
            while field.count % 4 != 0 { field.append(0) }
            return values(Int32(length)) + field
        }

        mutating func record(_ id: UInt8, _ body: Data = Data()) {
            data += integer(UInt16(body.count + 1))
            data.append(id)
            data += body
        }

        mutating func pickle(_ id: UInt8, _ value: Data) {
            record(id, values(Int32(value.count)) + value)
        }

        mutating func window(_ id: Int32, _ type: Int32 = 0) { record(9, values(id, type)) }

        mutating func page(_ id: Int32, _ index: Int32, _ url: String, _ title: String) {
            var body = values(id, index)
            body += text(url, wide: false)
            body += text(title, wide: true)
            body += text("Ignored field", wide: false)
            pickle(6, body)
        }

        mutating func tab(
            _ id: Int32, _ position: Int32, window: Int32 = 1, address: String = "https://repeat.test/",
            group: Int32? = nil
        ) {
            record(0, values(window, id))
            record(2, values(id, position))
            page(id, 0, address, "Tab \(id)")
            record(7, values(id, 0))
            if let group {
                record(25, values(id, 0, group, 0, 1, 0, 1, 0))
            }
        }
    }

    func testSnapshotNamesAdmitOnlyCanonicalRegularFiles() {
        XCTAssertEqual(ChromiumSessionImport.timestamp("Session_13370000000000000"), 13_370_000_000_000_000)
        for name in [
            "Apps_3", "Tabs_3", "Session_-4", "Session_03", "Session_3.tmp", "Session_1/x", "Session_",
            "Session_0", "Session_9223372036854775808", "session_3", "Session_9١",
        ] { XCTAssertNil(ChromiumSessionImport.timestamp(name)) }
    }

    func testWindowAndGroupRunsKeepPinsOrderAndRepeatedURLsAcrossProfiles() throws {
        var saved = Snapshot()
        saved.window(1)
        saved.window(9)
        saved.tab(12, 2, group: 40)
        saved.tab(10, 0)
        saved.record(12, saved.values(10, 1))
        saved.tab(13, 3)
        saved.tab(11, 1, group: 40)
        saved.tab(14, 4, group: 41)
        saved.tab(15, 0, window: 9)
        for group in [Int32(40), 41] {
            saved.pickle(27, saved.values(group, 0, 1, 0) + saved.text("Work 🧭", wide: true) + saved.values(1, 0, 0))
        }
        saved.record(255)
        var batch = BrowserImportBatch()
        try batch.add(format: .chromiumTabs, name: "Saved tabs", data: saved.data)
        XCTAssertEqual(
            batch.spaces.map(\.name),
            [
                "Window 1", "Window 1 · Work 🧭", "Window 1 · Tabs 3", "Window 1 · Work 🧭", "Window 2",
            ])
        let tabs = batch.spaces.flatMap(\.tabs)
        XCTAssertEqual(tabs.map(\.title), (10...15).map { "Tab \($0)" })
        XCTAssertEqual(Set(tabs.map(\.url)).count, 1)
        XCTAssertEqual(tabs.filter(\.pinned).map(\.title), ["Tab 10"])
        XCTAssertTrue(batch.spaces.allSatisfy { $0.selectedTabID == nil && $0.profileID == batch.profiles[0].id })
        XCTAssertEqual(batch.duplicates, 0)
        XCTAssertFalse(batch.allowsSpaceSelection)
        try batch.add(format: .chromiumTabs, name: "Saved tabs", data: saved.data)
        XCTAssertEqual(batch.profiles.map(\.name), ["Saved tabs", "Saved tabs (2)"])
        XCTAssertEqual(batch.spaces.last?.profileID, batch.profiles[1].id)
        XCTAssertEqual(Set(batch.spaces.flatMap(\.tabs).map(\.id)).count, 12)
        XCTAssertTrue(batch.historyProfiles.isEmpty)
        XCTAssertNil(batch.historyDestination)
        XCTAssertTrue(batch.iconTargets.isEmpty)
        XCTAssertThrowsError(try batch.add(format: .databaseWithVisits, name: "Visits", data: Data()))
    }

    func testOnlyCurrentEligibleEntriesSurviveClosuresAndPruning() throws {
        var saved = Snapshot()
        saved.window(1)
        saved.window(2, 1)
        saved.window(3)
        saved.tab(1, 0)
        saved.page(1, 1, "https://current.test/", "Current")
        saved.record(7, saved.values(1, 1))
        saved.page(1, 2, "https://later.test/", "Later")
        saved.tab(2, 1)
        saved.tab(3, 0, window: 2)
        saved.tab(4, 0, window: 3)
        saved.tab(5, 0, window: 4)
        saved.tab(6, 2, address: "https://credentials@page.test/")
        saved.tab(7, 3, address: "https://page.test/#sessionid=ignored")
        saved.tab(8, 4, address: "chrome://newtab/")
        saved.tab(9, 5, address: "file:///unavailable")
        saved.tab(10, 6)
        saved.record(7, saved.values(10, 9))
        saved.record(255)
        saved.record(24, saved.values(1, 0, 1))
        saved.record(16, saved.values(2, 0, 0, 0))
        saved.record(17, saved.values(3, 0, 0, 0))
        saved.record(19, Data([1, 2, 3]))
        let imported = try ChromiumSessionImport.read(saved.data)
        XCTAssertEqual(imported.spaces.count, 1)
        XCTAssertEqual(imported.spaces[0].space.tabs.map(\.url.absoluteString), ["https://current.test/"])
        XCTAssertEqual(imported.spaces[0].space.tabs.first?.title, "Current")
        XCTAssertEqual(imported.skipped, 5)
        saved.record(24, saved.values(1, 0, 1))
        XCTAssertThrowsError(try ChromiumSessionImport.read(saved.data))
    }

    func testIncompleteUnsupportedAndOversizedSnapshotsNeverReplaceAcceptedProfiles() throws {
        var saved = Snapshot()
        saved.window(1)
        saved.tab(1, 0)
        let incomplete = saved.data
        saved.record(255)
        var batch = BrowserImportBatch()
        try batch.add(format: .chromiumTabs, name: "A", data: saved.data)
        let original = batch.spaces
        var encrypted = saved.data
        encrypted[4] = 5
        var badLength = saved.data
        badLength[8] = 255
        for data in [
            Data(), incomplete, saved.data.dropLast(), saved.data + Data([0]), encrypted, badLength,
            saved.data + Data([1, 0, 255]), saved.data + Data([1, 0, 251]),
            Data(repeating: 0, count: BookmarkImport.maximumFileSize + 1),
        ] {
            XCTAssertThrowsError(try batch.add(format: .chromiumTabs, name: "B", data: data))
            XCTAssertEqual(batch.spaces, original)
        }
        XCTAssertThrowsError(try batch.add(format: .chromiumTabs, name: "B", data: saved.data, preferences: Data()))
        var limit = Snapshot()
        for index in 1...257 { limit.window(Int32(index)) }
        limit.record(255)
        XCTAssertThrowsError(try ChromiumSessionImport.read(limit.data)) {
            XCTAssertEqual($0 as? WorkspaceMigrationError, .oversizedFile)
        }
    }
}
