import AppKit
import AvenCore
import XCTest
@testable import AvenKit

final class MediaLibraryTests: XCTestCase {
    @MainActor
    func testPendingProtectedCopyIsNotAttributedToTheNextSpace() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let access = PrivateSpaces(
            deviceAvailable: { true })
        let store = AvenStore(
            engine: nil, stateURL: root.appendingPathComponent("workspace.json"), pasteboard: board,
            privateSpaces: access)
        defer { store.shutdown() }
        let privateSpace = store.space.id
        store.addProfile(name: "Ordinary")
        let ordinary = store.space.id
        store.selectSpace(privateSpace)
        var workspace = store.workspace
        let index = try XCTUnwrap(workspace.spaces.firstIndex { $0.id == privateSpace })
        workspace.spaces[index].protection = .init(method: .deviceOwner, storageVersion: 2)
        workspace.unsealedSpaces.insert(privateSpace)
        workspace.version = 3; store.workspace = workspace
        let space = store.space
        let accepted = await access.unlock(space, secret: "", preparing: { _ in space.protection })
        XCTAssertTrue(accepted)
        store.mediaLibrary.openPreview(
            try XCTUnwrap(MediaItem.file(root.appendingPathComponent("workspace.json"), source: "Fixture")))
        store.clipboard.activate(for: store)
        let previewReset = store.mediaLibrary.previewResetID
        board.clearContents(); board.setString("Private draft copied immediately before switching", forType: .string)
        store.mediaLibrary.closePreview()
        XCTAssertTrue(store.mediaLibrary.previewDismissalAnimated)
        access.lock(privateSpace)
        store.selectSpace(ordinary)
        store.clipboard.capture()
        XCTAssertTrue(store.isSpaceLocked(privateSpace))
        XCTAssertNil(store.mediaLibrary.preview)
        XCTAssertFalse(store.mediaLibrary.previewDismissalAnimated, "Relocking must not retain a closing preview")
        XCTAssertNotEqual(store.mediaLibrary.previewResetID, previewReset, "Relocking also discards an in-flight exit")
        XCTAssertTrue(store.clipboard.entries.isEmpty)
        XCTAssertTrue(store.clipboard.visible(in: store).isEmpty)
    }

    @MainActor
    func testClipboardImagesAreCheckedLocallyAndDragCopiesAreRemoved() async throws {
        let image = NSImage(size: NSSize(width: 1000, height: 160))
        image.lockFocus()
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1000, height: 160).fill()
        ("4111 1111 1111 1111" as NSString).draw(
            at: NSPoint(x: 30, y: 55),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 44, weight: .medium), .foregroundColor: NSColor.black,
            ])
        image.unlockFocus()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let detected = await Task.detached { ClipboardHistory.imageLooksPersonal(bytes) }.value
        XCTAssertEqual(detected, true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: board, profile: { nil })
        board.setData(bytes, forType: .png); history.capture()
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertTrue(entry.isTemporary)
        let exported = try XCTUnwrap(history.exportClipboardImage(MediaItem(clipboard: entry)))
        XCTAssertEqual(try Data(contentsOf: exported), bytes)
        history.remove(entry.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: exported.path))
        history.clear()
    }

    @MainActor
    func testTemporaryClipboardExpiryDoesNotReadmitUnchangedClipboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var date = Date(timeIntervalSince1970: 1000)
        let history = ClipboardHistory(pasteboard: board, now: { date }, profile: { nil })
        board.setString("4111 1111 1111 1111", forType: .string)
        history.capture()
        let personal = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(personal.expiresAt, date.addingTimeInterval(120))
        XCTAssertEqual(MediaItem(clipboard: personal).title, "Temporary text")
        board.clearContents(); board.setString("An ordinary copied paragraph.", forType: .string)
        history.capture()
        XCTAssertEqual(history.entries.count, 2)
        date.addTimeInterval(120)
        history.capture()
        XCTAssertEqual(history.entries.map(\.text), ["An ordinary copied paragraph."])
        history.clear(); history.capture()
        XCTAssertTrue(history.entries.isEmpty)
        board.clearContents(); board.setString("4111 1111 1111 1111", forType: .string)
        history.capture()
        date.addTimeInterval(120)
        history.capture(); history.capture()
        XCTAssertTrue(history.entries.isEmpty)
    }

    @MainActor
    func testConfidentialPauseDeduplicationAndBoundedHistory() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: board, profile: { nil })
        let secret = NSPasteboardItem()
        secret.setString("never retain this", forType: .string)
        secret.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.writeObjects([secret]); history.capture()
        XCTAssertTrue(history.entries.isEmpty)
        history.paused = true
        board.clearContents(); board.setString("Paused clipboard text", forType: .string); history.capture()
        history.paused = false; history.capture()
        XCTAssertTrue(history.entries.isEmpty)
        for index in 0..<55 {
            board.clearContents(); board.setString("Clipboard fixture paragraph number \(index).", forType: .string)
            history.capture()
        }
        XCTAssertEqual(history.entries.count, 50)
        let first = history.entries[0].text!
        board.clearContents(); board.setString(first, forType: .string); history.capture()
        XCTAssertEqual(history.entries.count, 50)
    }

    func testFolderScanRejectsSymlinksPackagesAndReplacedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Hidden.app"), withIntermediateDirectories: true)
        let image = root.appendingPathComponent("photo.png")
        try Data("owned fixture".utf8).write(to: image)
        try Data().write(to: root.appendingPathComponent("notes.txt"))
        try Data().write(to: root.appendingPathComponent("Hidden.app/inside.png"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("alias.png"), withDestinationURL: image)
        let result = MediaScan.scan([root, root])
        XCTAssertEqual(result.items.map(\.title), ["photo.png"])
        let item = try XCTUnwrap(result.items.first)
        XCTAssertEqual(item.fileURL?.resolvingSymlinksInPath(), image.resolvingSymlinksInPath())
        try FileManager.default.moveItem(at: image, to: root.appendingPathComponent("original.png"))
        try Data("replacement".utf8).write(to: image)
        XCTAssertNil(item.fileURL)
    }

    @MainActor
    func testScanShowsBothFolderFailureAndRetentionLimitThenRecovers() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let photos = parent.appendingPathComponent("Photos")
        let missing = parent.appendingPathComponent("Missing")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let library = MediaLibrary(roots: [photos, missing])
        await library.refresh()
        XCTAssertTrue(library.files.isEmpty)
        XCTAssertTrue(library.scanStatus.contains("Missing"))
        // The second root now exists but cannot be enumerated as a folder.
        try Data([0]).write(to: missing)
        for index in 0...2000 {
            try Data([0]).write(to: photos.appendingPathComponent("\(index).png"))
        }
        await library.refresh()
        XCTAssertEqual(library.files.count, 2000)
        XCTAssertTrue(library.scanStatus.contains("Missing"))
        XCTAssertTrue(library.scanStatus.contains("2,000"))
        XCTAssertFalse(library.scanStatus.contains("50,000"))
        try FileManager.default.removeItem(at: missing)
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: false)
        try FileManager.default.removeItem(at: photos.appendingPathComponent("0.png"))
        await library.refresh()
        XCTAssertEqual(library.files.count, 2000)
        XCTAssertNil(library.notice)
        XCTAssertTrue(library.scanStatus.isEmpty)
    }

    @MainActor
    func testMediaKeepsLivePageAndPasteRejectsChangedTargets() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: TestEngine(), stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let child = store.makeRegularWindowStore()
        defer { child.shutdown() }
        XCTAssertFalse(child.mediaLibrary === store.mediaLibrary, "Media previews belong to their own window")
        XCTAssertTrue(child.clipboard === store.clipboard, "Regular windows share session clipboard history")
        store.navigate("https://example.test/input")
        let page = try XCTUnwrap(store.selectedPage as? TestPage)
        store.performCommand(.media)
        XCTAssertEqual(store.librarySection, .media)
        XCTAssertTrue(page.visible)
        let inserted = await store.pasteMediaText("copied text")
        XCTAssertTrue(inserted)
        XCTAssertEqual(page.insertedMediaText, ["copied text"])
        let pending = Task { await store.pasteMediaText("stale text") }
        await Task.yield()
        store.navigate("https://example.test/other")
        let stale = await pending.value
        XCTAssertFalse(stale)
        XCTAssertEqual(page.insertedMediaText, ["copied text"])
        store.performCommand(.media)
        XCTAssertNil(store.librarySection)
        XCTAssertEqual(BrowserCommand.media.defaults, [.init("M")])
    }
}
