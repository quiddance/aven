import XCTest

@testable import AvenKit

final class PDFDownloadTests: XCTestCase {
    private func record(_ url: URL, mime: String = "application/pdf") -> DownloadRecord {
        var item = DownloadRecord(
            id: "report", profile: UUID(), name: url.lastPathComponent, path: url.path,
            source: "https://example.com/report", mime: mime, state: .complete, started: Date())
        item.fileIdentity = DownloadIndex.identity(url)
        return item
    }

    func testPDFClassification() {
        let url = URL(fileURLWithPath: "/tmp/report")
        XCTAssertTrue(record(url, mime: "APPLICATION/PDF; charset=binary").isPDF)
        XCTAssertTrue(record(url, mime: "text/pdf").isPDF)
        XCTAssertTrue(record(url.appendingPathExtension("PDF"), mime: "application/octet-stream").isPDF)
        XCTAssertFalse(record(url.appendingPathExtension("txt"), mime: "text/plain").isPDF)
    }

    func testSnapshotRequiresMatchingCompletedFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("file.pdf")
        let data = Data("%PDF-1.7\n".utf8)
        try data.write(to: url)
        let item = record(url)
        let snapshot = try await item.pdfPreviewData()
        XCTAssertEqual(snapshot, data)
        var blocked = item
        blocked.blocked = true
        var running = item
        running.state = .running
        await assertRefused(blocked)
        await assertRefused(running)
        try FileManager.default.moveItem(at: url, to: directory.appendingPathComponent("original"))
        await assertRefused(item)
        try data.write(to: url)
        await assertRefused(item)
        try Data("<html>not a PDF</html>".utf8).write(to: url)
        await assertRefused(record(url))
    }

    @MainActor
    func testFinderActionForwardsOnlyVerifiedPDF() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = PDFActionEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let url = directory.appendingPathComponent("book.pdf")
        try Data("%PDF-1.7".utf8).write(to: url)
        var item = record(url)
        item.profile = store.selectedProfileID
        store.downloads.select(item)
        store.downloadAction("reveal", item: item)
        XCTAssertEqual(engine.actions, [["reveal", item.id, url.path]])
        try FileManager.default.moveItem(at: url, to: directory.appendingPathComponent("original.pdf"))
        try Data("%PDF-1.5".utf8).write(to: url)
        store.downloadAction("reveal", item: item)
        XCTAssertEqual(engine.actions.count, 1)
    }

    func testSizeLimitAndSymlinkRefusal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("file.pdf")
        try Data("%PDF-1.7".utf8).write(to: url)
        let link = directory.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        await assertRefused(record(link))
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: 256 * 1024 * 1024 + 1)
        try file.close()
        do {
            _ = try await record(url).pdfPreviewData()
            XCTFail("Preview exceeded its snapshot limit")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadTooLarge)
        }
    }

    private func assertRefused(_ item: DownloadRecord) async {
        do {
            _ = try await item.pdfPreviewData()
            XCTFail("Read unavailable PDF")
        } catch {
            XCTAssertTrue(error is CocoaError)
        }
    }
}

@MainActor
private final class PDFActionEngine: TestEngine {
    var actions: [[String]] = []

    override func performDownloadAction(_ action: String, identifier: String, resolvedPath: String) {
        actions.append([action, identifier, resolvedPath])
    }
}
