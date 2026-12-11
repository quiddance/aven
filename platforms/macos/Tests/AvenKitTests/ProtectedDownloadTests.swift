import XCTest

@testable import AvenKit

final class ProtectedDownloadTests: XCTestCase {
    func testExclusionAppliesBeforePaginationAndRecentSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = try DownloadIndex(url: directory.appendingPathComponent("index.sqlite"))
        let hidden = UUID(), visible = UUID()
        let rows = (0..<181).map { number in
            DownloadRecord(
                id: "file-\(number)", profile: number % 2 == 0 ? hidden : visible,
                name: "file-\(number).txt", path: directory.appendingPathComponent("file-\(number).txt").path,
                source: "https://example.test/file", mime: "text/plain", state: .running,
                started: Date(timeIntervalSince1970: Double(number)))
        }
        try await index.upsert(rows)
        let first = try await index.search(DownloadFilter(), excluding: [hidden])
        let next = try await index.search(DownloadFilter(), before: first.last, excluding: [hidden])
        XCTAssertEqual(first.count, 80)
        XCTAssertEqual(next.count, 10)
        XCTAssertTrue((first + next).allSatisfy { $0.profile == visible })
        let recent = try await index.recent(excluding: [hidden])
        XCTAssertEqual(recent.count, 5)
        XCTAssertTrue(recent.allSatisfy { $0.profile == visible })
        var filter = DownloadFilter()
        filter.profile = hidden
        let filtered = try await index.search(filter, excluding: [hidden])
        XCTAssertTrue(filtered.isEmpty)
    }
}
