import AvenBridge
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

    @MainActor
    func testCommandsFollowThePageOrDownloadsPreview() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/document.pdf")
        let page = try XCTUnwrap(store.selectedPage as? TestPage)
        let web = PDFCommandRecorder(), local = PDFCommandRecorder()
        page.pdfController = web
        store.librarySection = .downloads
        store.performCommand(.zoomIn)
        XCTAssertEqual(web.commands, ["in"])

        let url = directory.appendingPathComponent("local.pdf")
        try Data("%PDF-1.7".utf8).write(to: url)
        var item = record(url)
        item.profile = store.selectedProfileID
        store.downloads.receive(item)
        let deadline = ContinuousClock.now + .seconds(5)
        while store.downloads.items.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let row = try XCTUnwrap(store.downloads.items.first)
        store.downloads.select(row)
        XCTAssertNil(store.mediaLibrary.preview)
        store.performCommand(.savePage)
        XCTAssertEqual(web.commands, ["in", "download"])

        store.previewDownload(row)
        XCTAssertEqual(store.mediaLibrary.preview?.download, row)
        store.performCommand(.printPage)
        XCTAssertEqual(web.commands, ["in", "download"], "Loading a PDF must not print the page behind it")
        let originalID = try XCTUnwrap(store.mediaLibrary.preview?.id)
        store.setDownloadPDFController(local, previewID: originalID)
        for command in [BrowserCommand.zoomOut, .printPage, .savePage] {
            store.performCommand(command)
        }
        XCTAssertEqual(local.commands, ["out", "print"])
        XCTAssertTrue(store.dismissActiveFeature())
        XCTAssertEqual(store.librarySection, .downloads)
        XCTAssertEqual(store.downloads.selection, row)
        for command in [BrowserCommand.zoomOut, .printPage, .savePage] {
            store.performCommand(command)
        }
        XCTAssertEqual(web.commands, ["in", "download", "out", "print", "download"])
        XCTAssertNil(store.currentPreviewURL(row))
        store.librarySection = .media
        store.mediaLibrary.openPreview(try XCTUnwrap(MediaItem.file(url, source: "Media")))
        for command in [BrowserCommand.zoomOut, .printPage, .savePage] {
            store.performCommand(command)
        }
        XCTAssertEqual(web.commands, ["in", "download", "out", "print", "download"])
        XCTAssertTrue(store.dismissActiveFeature())
        store.librarySection = .downloads
        store.previewDownload(row)
        XCTAssertNotEqual(store.mediaLibrary.preview?.id, originalID)
        store.setDownloadPDFController(local, previewID: originalID)
        XCTAssertNil(store.downloadPDFController)
        store.performCommand(.printPage)
        XCTAssertEqual(local.commands, ["out", "print"])
        XCTAssertEqual(web.commands, ["in", "download", "out", "print", "download"])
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

@MainActor
private final class PDFCommandRecorder: NSObject, AVPDFController {
    let pageNumber = 1
    let pageCount = 2
    let zoomPercent = 100
    let showsSidebar = false
    let documentName = "Fixture"
    var commands: [String] = []

    func send(_ command: String, value: Int) { commands.append(command) }
}
