import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import AvenKit
@testable import AvenUI

@MainActor
final class DownloadRowTests: XCTestCase {
    func testMovingBetweenTheLibraryButtonAndListKeepsThePreviewPresented() {
        var hover = DownloadHover()
        hover.overButton = true
        XCTAssertEqual(hover.pending, .show)
        XCTAssertFalse(hover.isPresented)
        hover.overButton = false
        XCTAssertNil(hover.pending)

        hover.overButton = true
        hover.isPresented = true
        hover.overButton = false
        XCTAssertEqual(hover.pending, .hide)
        XCTAssertTrue(hover.isPresented)
        hover.overList = true
        XCTAssertNil(hover.pending)
        hover.overButton = true
        hover.overList = false
        XCTAssertNil(hover.pending)
        XCTAssertTrue(hover.isPresented)
        hover.overButton = false
        XCTAssertEqual(hover.pending, .hide)
        hover.isPresented = false
        hover.overList = true
        XCTAssertNil(hover.pending)
    }

    func testLibraryButtonAnimatesWithinItsBoundsAndRespectsReducedMotion() throws {
        func render(hovered: Bool, reduced: Bool = false) throws -> Data {
            let renderer = ImageRenderer(
                content: LibraryButtonIcon(previewVisible: hovered, reduceMotion: reduced)
                    .frame(width: 28, height: 28)
                    .foregroundStyle(.white).background(.black))
            renderer.scale = 4
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            XCTAssertEqual(image.pixelsWide, 112)
            XCTAssertEqual(image.pixelsHigh, 112)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            if let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] {
                try data.write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("library-\(hovered)-\(reduced).png"))
            }
            return data
        }
        let resting = try render(hovered: false)
        XCTAssertNotEqual(try render(hovered: true), resting)
        XCTAssertEqual(try render(hovered: true, reduced: true), resting)
    }

    func testVerifiedImageAndPDFProduceContentThumbnails() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = ImageRenderer(content: Color(.sRGB, red: 1, green: 0, blue: 0).frame(width: 200, height: 150))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        let png = root.appendingPathComponent("Photo.png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: png)
        let pdf = root.appendingPathComponent("Report.pdf")
        var box = CGRect(x: 0, y: 0, width: 150, height: 200)
        let context = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()

        for url in [png, pdf] {
            let item = try record(url)
            XCTAssertEqual(item.rowThumbnailURL, url)
            let result = await DownloadThumbnail(url: url, record: item).load()
            let data = try XCTUnwrap(result?.tiffRepresentation, url.lastPathComponent)
            let thumbnail = try XCTUnwrap(NSBitmapImageRep(data: data))
            let center = try XCTUnwrap(
                thumbnail.colorAt(x: thumbnail.pixelsWide / 2, y: thumbnail.pixelsHigh / 2)?.usingColorSpace(.sRGB)
            )
            XCTAssertGreaterThan(center.redComponent, 0.8)
            XCTAssertLessThan(center.blueComponent, 0.2)
        }
    }

    func testDiskImagesAndUnsafeDownloadsNeverRequestContent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = root.appendingPathComponent("Installer.dmg")
        try Data("fixture".utf8).write(to: disk)
        let installer = try record(disk)
        XCTAssertTrue(try XCTUnwrap(installer.fileType).conforms(to: .diskImage))
        XCTAssertNil(installer.rowThumbnailURL)

        let png = root.appendingPathComponent("Photo.png")
        try Data("fixture".utf8).write(to: png)
        var item = try record(png)
        for state in [DownloadState.running, .cancelled, .interrupted] {
            item.state = state
            XCTAssertNil(item.rowThumbnailURL)
        }
        item.state = .complete
        item.blocked = true
        XCTAssertNil(item.rowThumbnailURL)
        item.blocked = false
        XCTAssertNotNil(item.rowThumbnailURL)
        try FileManager.default.moveItem(at: png, to: root.appendingPathComponent("old.png"))
        XCTAssertNil(item.rowThumbnailURL)
        try Data("replacement".utf8).write(to: png)
        XCTAssertNil(item.rowThumbnailURL)
        let stale = await DownloadThumbnail(url: png, record: item).load()
        XCTAssertNil(stale)
    }

    func testRecentTimestampUsesTheDownloadStart() {
        let item = DownloadRecord(
            id: "fixture", profile: UUID(), name: "Photo.png", path: "", source: "", mime: "image/png",
            state: .complete, started: Date(timeIntervalSince1970: 100_000))
        XCTAssertEqual(item.downloadAge(at: item.started.addingTimeInterval(59)), "Just now")
        let later = item.started.addingTimeInterval(7200)
        XCTAssertEqual(
            item.downloadAge(at: later),
            RelativeDateTimeFormatter().localizedString(for: item.started, relativeTo: later))
    }

    private func record(_ url: URL) throws -> DownloadRecord {
        var item = DownloadRecord(
            id: UUID().uuidString, profile: UUID(), name: url.lastPathComponent, path: url.path,
            source: "https://example.test/", mime: "", state: .complete, started: Date())
        item.fileIdentity = try XCTUnwrap(DownloadIndex.identity(url))
        return item
    }
}
