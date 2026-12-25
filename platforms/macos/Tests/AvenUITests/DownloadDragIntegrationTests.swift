import AppKit
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

@MainActor
final class DownloadDragIntegrationTests: XCTestCase {
    func testDrawerAndPrivateRecentTransferTheFileOnADisposablePasteboard() async throws {
        for compact in [false, true] {
            try await withRow(privateWindow: compact) { store, row, url in
                let board = NSPasteboard.withUniqueName()
                defer { board.releaseGlobally() }
                if !compact {
                    store.librarySection = .downloads
                    store.downloads.select(row)
                    XCTAssertTrue(store.browsingContentVisible)
                }
                let source = DownloadFileDrag { store.verifiedDownloadURL(row, recentOnly: compact) }
                let writer = try XCTUnwrap(source.writer())
                XCTAssertEqual(writer.types, [.fileURL])
                XCTAssertTrue(board.writeObjects([writer]))
                let files = try XCTUnwrap(board.readObjects(forClasses: [NSURL.self]) as? [URL])
                XCTAssertEqual(files, [url])
                XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first)), Data("fixture".utf8))
                XCTAssertEqual(store.downloads.selection, compact ? nil : row)
                XCTAssertEqual(store.librarySection, compact ? nil : .downloads)
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    func testSelectionAndExplicitPreviewAreIndependentAndDismissInOrder() async throws {
        try await withRow(privateWindow: true) { store, row, url in
            store.librarySection = .downloads
            store.downloads.select(row)
            XCTAssertNil(store.mediaLibrary.preview)
            XCTAssertTrue(store.browsingContentVisible)
            store.previewDownload(row)
            XCTAssertEqual(store.mediaLibrary.preview?.fileURL, url)
            XCTAssertEqual(store.mediaLibrary.preview?.download, row)
            XCTAssertTrue(store.dismissActiveFeature())
            XCTAssertNil(store.mediaLibrary.preview)
            XCTAssertEqual(store.downloads.selection, row)
            XCTAssertEqual(store.librarySection, .downloads)
            store.previewDownload(row)
            XCTAssertEqual(store.mediaLibrary.preview?.download, row)
            store.librarySection = .media
            XCTAssertNil(store.mediaLibrary.preview)
            store.previewDownload(row)
            XCTAssertNil(store.mediaLibrary.preview)
        }
    }

    func testCommandBarDismissesDownloadPreviewAndKeepsSelection() async throws {
        try await withRow { store, row, _ in
            store.librarySection = .downloads
            for command in [BrowserCommand.openLocation, .newTab] {
                store.previewDownload(row)
                XCTAssertNotNil(store.mediaLibrary.preview)
                store.performCommand(command)
                XCTAssertNil(store.mediaLibrary.preview)
                XCTAssertTrue(store.commandBarPresented)
                XCTAssertEqual(store.downloads.selection, row)
                XCTAssertTrue(store.dismissActiveFeature())
            }
        }
    }

    func testMenuPreviewTargetsItsRowAndRejectsChangesAtInvocation() async throws {
        try await withRow { store, row, url in
            store.librarySection = .downloads
            XCTAssertNil(store.downloads.selection)
            store.previewDownload(row)
            XCTAssertEqual(store.downloads.selection, row)
            XCTAssertEqual(store.mediaLibrary.preview?.download, row)
            try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("old"))
            try Data("replacement".utf8).write(to: url)
            XCTAssertNil(store.currentPreviewURL(row))
            XCTAssertTrue(store.dismissActiveFeature())
            store.previewDownload(row)
            XCTAssertNil(store.mediaLibrary.preview)
        }
        try await withRow { store, row, _ in
            store.librarySection = .downloads
            store.downloads.excludeProfiles([row.profile])
            store.previewDownload(row)
            XCTAssertNil(store.mediaLibrary.preview)
        }
    }

    func testPromisedDataRechecksProfileAndSamePathReplacement() async throws {
        try await withRow { store, row, url in
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            var requests = 0
            let source = DownloadFileDrag {
                requests += 1
                return store.verifiedDownloadURL(row, recentOnly: false)
            }
            let writer = try XCTUnwrap(source.writer())
            XCTAssertTrue(board.writeObjects([writer]))
            try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("old"))
            XCTAssertNil(source.writer())
            try Data("different".utf8).write(to: url)
            let beforeRead = requests
            XCTAssertNil(board.string(forType: .fileURL))
            XCTAssertGreaterThan(requests, beforeRead)
            XCTAssertNil(source.writer())
        }
        try await withRow { store, row, _ in
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            var requests = 0
            let source = DownloadFileDrag {
                requests += 1
                return store.verifiedDownloadURL(row, recentOnly: true)
            }
            let writer = try XCTUnwrap(source.writer())
            XCTAssertTrue(board.writeObjects([writer]))
            store.downloads.excludeProfiles([row.profile])
            let beforeRead = requests
            XCTAssertNil(board.string(forType: .fileURL))
            XCTAssertGreaterThan(requests, beforeRead)
            XCTAssertNil(source.writer())
        }
    }

    func testRenamedFileUsesNewNameAndPendingBlockOrRemovalRevokesOldRow() async throws {
        try await withRow { store, row, url in
            let renamed = url.deletingLastPathComponent().appendingPathComponent("Renamed.pdf")
            try FileManager.default.moveItem(at: url, to: renamed)
            XCTAssertNil(store.verifiedDownloadURL(row, recentOnly: false))
            store.downloads.reconcileFiles()
            try await waitFor { store.downloads.items.first?.name == renamed.lastPathComponent }
            let current = try XCTUnwrap(store.downloads.items.first)
            let resolved = try XCTUnwrap(store.verifiedDownloadURL(current, recentOnly: false))
            XCTAssertEqual(resolved.resolvingSymlinksInPath(), renamed.resolvingSymlinksInPath())
            var blocked = current
            blocked.blocked = true
            store.downloads.receive(blocked)
            XCTAssertNil(store.verifiedDownloadURL(current, recentOnly: false))
            XCTAssertNil(store.verifiedDownloadURL(current, recentOnly: true))
            try await waitFor { store.downloads.items.first?.blocked == true }
            XCTAssertNil(store.verifiedDownloadURL(current, recentOnly: false))
        }
        try await withRow { store, row, _ in
            store.downloads.remove(row.id)
            XCTAssertNil(store.verifiedDownloadURL(row, recentOnly: false))
            XCTAssertNil(store.verifiedDownloadURL(row, recentOnly: true))
            try await waitFor { store.downloads.items.isEmpty }
        }
    }

    func testDragThresholdConsumesReleaseAndRowRecyclingCancelsPress() async throws {
        try await withRow { store, row, _ in
            let target = DownloadDragTarget.Target(frame: NSRect(x: 0, y: 0, width: 200, height: 55))
            var clicks: [Int] = []
            @MainActor func configure(_ item: DownloadRecord) {
                target.target = DownloadDragTarget(store: store, row: item, compact: false, scheme: .light) {
                    clicks.append($0)
                }
            }
            func mouse(_ type: NSEvent.EventType, x: CGFloat = 12, clicks: Int = 1) throws -> NSEvent {
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: x, y: 12), modifierFlags: [], timestamp: 0, windowNumber: 0,
                        context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            }
            configure(row)
            for count in [1, 2] {
                target.mouseDown(with: try mouse(.leftMouseDown, clicks: count))
                target.mouseDragged(with: try mouse(.leftMouseDragged, x: 14))
                target.mouseUp(with: try mouse(.leftMouseUp, clicks: count))
            }
            XCTAssertEqual(clicks, [1, 2])
            target.mouseDown(with: try mouse(.leftMouseDown))
            target.mouseDragged(with: try mouse(.leftMouseDragged, x: 20))
            target.mouseUp(with: try mouse(.leftMouseUp))
            target.mouseDown(with: try mouse(.leftMouseDown))
            var changed = row
            changed.blocked = true
            configure(changed)
            target.mouseUp(with: try mouse(.leftMouseUp))
            XCTAssertEqual(clicks, [1, 2])
            configure(row)
            target.mouseDown(with: try mouse(.leftMouseDown))
            target.mouseUp(with: try mouse(.leftMouseUp))
            changed = row
            changed.id = "new download"
            configure(changed)
            target.mouseDown(with: try mouse(.leftMouseDown, clicks: 2))
            target.mouseUp(with: try mouse(.leftMouseUp, clicks: 2))
            XCTAssertEqual(clicks, [1, 2, 1, 1])
        }
    }

    private func withRow(
        privateWindow: Bool = false, exercise: (AvenStore, DownloadRecord, URL) async throws -> Void
    ) async throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(
            engine: nil, stateURL: root.appendingPathComponent("workspace.json"),
            privateProfile: privateWindow ? AvenProfile(name: "Private") : nil, monitorDownloadFiles: false)
        defer { store.shutdown() }
        let url = root.appendingPathComponent(privateWindow ? "Bundle #1.zip" : "Report 1.pdf")
        try Data("fixture".utf8).write(to: url)
        store.downloads.receive(
            DownloadRecord(
                id: UUID().uuidString, profile: store.selectedProfileID, name: url.lastPathComponent, path: url.path,
                source: "https://example.test/file", mime: "", state: .complete, started: Date()))
        try await waitFor { !store.downloads.items.isEmpty && !store.downloads.recent.isEmpty }
        try await exercise(store, XCTUnwrap(store.downloads.items.first), url)
    }

    private func waitFor(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(ready())
    }
}
