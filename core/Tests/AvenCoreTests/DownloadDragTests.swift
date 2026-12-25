import XCTest

@testable import AvenCore

final class DownloadDragTests: XCTestCase {
    func testDownloadsAndMediaKeepThePageAvailableForDrops() {
        XCTAssertEqual(Set(LibrarySection.allCases.filter(\.sharesPage)), [.downloads, .media])
    }

    func testPreviewMenuActionRequiresSupportAndAnUnblockedCompletion() {
        for state in DownloadState.allCases {
            for blocked in [true, false] {
                let presentation = DownloadPresentation(
                    state: state, blocked: blocked, paused: false, canResume: false)
                XCTAssertFalse(presentation.contextActions(isScreenshot: false).contains(.preview))
                let menu = presentation.contextActions(isScreenshot: false, supportsPreview: true)
                XCTAssertEqual(menu.contains(.preview), state == .complete && !blocked)
                if menu.contains(.preview) {
                    XCTAssertEqual(Array(menu.prefix(3)), [.open, .preview, .reveal])
                }
            }
        }
    }

    private var row: DownloadRecord {
        var record = DownloadRecord(
            id: "report", profile: UUID(), name: "Report.pdf", path: "/Report.pdf",
            source: "https://example.test/report", mime: "application/pdf", state: .complete, started: Date())
        record.fileIdentity = "original"
        return record
    }

    func testOnlyAnAccessibleCurrentCompletionCanResolveItsFile() {
        let gate = DownloadDragGate()
        let item = row
        func resolve(
            _ row: DownloadRecord, access: Bool = true, pending: Bool = false, valid: Bool = true
        ) -> String? {
            gate.file(
                for: row, in: .downloads, current: row, hasAccess: access, pendingUpdate: pending,
                acceptsPath: { _ in valid },
                readableIdentity: { _ in
                    XCTFail("An ineligible row must not touch disk")
                    return nil
                })
        }
        XCTAssertNil(resolve(item, access: false))
        XCTAssertNil(resolve(item, pending: true))
        XCTAssertNil(resolve(item, valid: false))
        var invalid = item
        for state in DownloadState.allCases where state != .complete {
            invalid.state = state
            XCTAssertNil(resolve(invalid))
        }
        invalid = item
        invalid.blocked = true
        XCTAssertNil(resolve(invalid))
        invalid.blocked = false
        invalid.fileIdentity = nil
        XCTAssertNil(resolve(invalid))
        for current in [nil, row, item] {
            for identity in [nil, "replacement", "original"] {
                let path = gate.file(
                    for: item, in: .recent, current: current, hasAccess: true, pendingUpdate: false,
                    acceptsPath: { _ in true }, readableIdentity: { _ in identity })
                XCTAssertEqual(path, current == item && identity == "original" ? item.path : nil)
            }
        }
    }

    func testEachListMustCatchUpWithOverlappingIndexWritesAndRecovery() {
        var gate = DownloadDragGate()
        let item = row
        func allowed(_ list: DownloadDragGate.List) -> Bool {
            gate.file(
                for: item, in: list, current: item, hasAccess: true, pendingUpdate: false,
                acceptsPath: { _ in true }, readableIdentity: { _ in item.fileIdentity }) != nil
        }
        gate.begin(item.id)
        gate.begin(item.id)
        gate.finish(item.id, succeeded: true)
        let old = gate.revision
        XCTAssertTrue(gate.published(.recent, at: old))
        XCTAssertFalse(allowed(.recent))
        gate.finish(item.id, succeeded: false)
        XCTAssertTrue(gate.published(.downloads, at: gate.revision))
        XCTAssertFalse(allowed(.downloads))
        for newerSucceeded in [false, true] {
            gate.begin(item.id)
            gate.begin(item.id)
            gate.finish(item.id, succeeded: newerSucceeded)
            gate.finish(item.id, succeeded: true)
            XCTAssertTrue(gate.published(.downloads, at: gate.revision))
            XCTAssertTrue(gate.published(.recent, at: gate.revision))
            XCTAssertFalse(allowed(.downloads))
            XCTAssertFalse(allowed(.recent))
        }
        gate.begin(item.id)
        gate.finish(item.id, succeeded: true)
        XCTAssertFalse(allowed(.downloads))
        XCTAssertTrue(gate.published(.recent, at: gate.revision))
        XCTAssertTrue(allowed(.recent))
        XCTAssertFalse(allowed(.downloads))
        XCTAssertTrue(gate.published(.downloads, at: gate.revision))
        XCTAssertFalse(gate.published(.recent, at: old))
        XCTAssertTrue(allowed(.downloads))
    }
}
