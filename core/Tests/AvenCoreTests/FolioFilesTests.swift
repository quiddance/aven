import Foundation
import XCTest

@testable import AvenCore

final class FolioFilesTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fm = FileManager.default

    override func tearDownWithError() throws {
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
    }

    @MainActor private func store() -> FolioFiles {
        FolioFiles(directory: root, accepts: { _ in true })
    }

    private func page(_ source: String? = nil) -> Data {
        guard let source else { return Data(#"{"version":1}"#.utf8) }
        return Data(#"{"version":1,"media":{"7":{"kind":"image","source":"\#(source)"}}}"#.utf8)
    }

    private func primary(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString + ".folio")
    }

    func testDropAcceptsOneWebDestinationWithoutCredentials() {
        let address = "https://example.test/page?utm_source=original#position"
        XCTAssertEqual(FolioLinkCache.droppedURL("\n " + address + "  ")?.absoluteString, address)
        XCTAssertEqual(FolioLinkCache.droppedURL("www.example.test")?.absoluteString, "https://www.example.test")
        XCTAssertEqual(FolioLinkCache.droppedURL("youtu.be/example")?.absoluteString, "https://youtu.be/example")
        for value in [
            "", "text " + address, address + "\n" + address, "file:///private/local", "data:text/plain,Hello",
            "https://name:pass@example.test", "https://name@example.test", "https:///page",
            address + String(repeating: "a", count: 4096),
        ] {
            XCTAssertNil(FolioLinkCache.droppedURL(value))
        }
    }

    func testProviderDropPreservesMediaAndValidatesCanonicalPageBeforeOpening() throws {
        let dropped = "https://youtu.be/abcdefghijk?tracking=1"
        let canonical = "https://www.youtube.com/watch?v=abcdefghijk"
        let embed = "https://www.youtube.com/embed/abcdefghijk"
        let descriptor = Data(
            """
            {"kind":"youtube","source":"\(canonical)","url":"\(embed)","name":"YouTube",
             "label":"Video","width":432,"height":275,"bar":32}
            """.utf8)
        var requests = [(String, String)]()
        let resolve: FolioMediaItem.Provider.Resolver = { input, size, token, count, output, capacity in
            guard let output, capacity >= descriptor.count else { return 0 }
            let source = String(decoding: UnsafeBufferPointer(start: input, count: size), as: UTF8.self)
            let kind = String(decoding: UnsafeBufferPointer(start: token, count: count), as: UTF8.self)
            requests.append((source, kind))
            descriptor.copyBytes(to: output, count: descriptor.count)
            return descriptor.count
        }
        let item = try XCTUnwrap(FolioMediaItem.link(" \(dropped)\n", using: resolve))
        XCTAssertEqual(requests.last?.0, dropped)
        XCTAssertEqual(requests.last?.1, "")
        XCTAssertEqual(item.kind, .youtube)
        XCTAssertEqual(item.source, canonical)
        XCTAssertEqual(item.name, "Video")
        XCTAssertEqual([item.width, item.height], [432, 275])
        let saved = try JSONDecoder().decode(FolioMediaItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(saved.provider(using: resolve)?.url.absoluteString, embed)
        let card = try XCTUnwrap(saved.linkCard(in: root, using: resolve))
        XCTAssertEqual(requests.last?.0, canonical)
        XCTAssertEqual(requests.last?.1, "youtube")
        XCTAssertEqual(card.url.absoluteString, canonical)
        XCTAssertNil(card.preview)
        XCTAssertNil(card.response)
        XCTAssertFalse(fm.fileExists(atPath: root.path))
        // The adapter must reject a mismatch even if the resolver returns a descriptor.
        let wrongKind = FolioMediaItem(kind: .spotify, source: canonical, name: "", width: 1, height: 1)
        let wrongSource = FolioMediaItem(kind: .youtube, source: dropped, name: "", width: 1, height: 1)
        XCTAssertNil(wrongKind.linkCard(in: root, using: resolve))
        XCTAssertNil(wrongSource.linkCard(in: root, using: resolve))
        XCTAssertNil(saved.linkCard(in: root) { _, _, _, _, _, _ in 0 })
    }

    @MainActor
    func testDroppedCardKeepsLocalPreviewAndDestinationAcrossUndoAndCopy() async throws {
        let workspace = root.resolvingSymlinksInPath().appendingPathComponent("Workspace.json")
        let library = LocalFolioLibrary(workspace: workspace) { _ in true }
        let id = try library.create(drawing: page())
        let directory = library.mediaDirectory(id)
        let address = try XCTUnwrap(FolioLinkCache.droppedURL("https://example.test/page?key=value#anchor"))
        let link = FolioLinkCache(url: address, preview: Data([1, 2]), response: nil, mime: nil)
        var record = Data()
        XCTAssertTrue(
            try library.insertLocalLink(id, link: link, title: "Field notes") {
                record = $0
                return true
            })
        let card = try JSONDecoder().decode(FolioMediaItem.self, from: record)
        XCTAssertEqual(card.kind, .page)
        XCTAssertEqual(card.name, "Field notes")
        XCTAssertEqual([card.width, card.height], [368, 282])
        XCTAssertTrue(FolioFiles.assetName(card.source))
        XCTAssertNil(card.imageData(in: directory, limit: 4096))
        let drawing = Data(#"{"version":1,"media":{"7":\#(String(decoding: record, as: UTF8.self))}}"#.utf8)
        library.update(id, drawing: drawing)
        library.update(id, drawing: page())
        XCTAssertEqual(card.page(in: directory)?.url, address)
        library.update(id, drawing: drawing)
        let copy = try library.duplicate(id)
        let reopened = LocalFolioLibrary(workspace: workspace) { _ in true }
        reopened.load()
        XCTAssertEqual(reopened.entry(copy)?.drawing, drawing)
        let cached = try XCTUnwrap(card.page(in: reopened.mediaDirectory(copy)))
        XCTAssertEqual(cached.url, address)
        XCTAssertEqual(cached.preview, link.preview)
        XCTAssertNil(cached.response)
    }

    @MainActor
    func testDroppedCardRefusesUnsafeOrRejectedAssetsAndKeepsOtherCards() async throws {
        let workspace = root.resolvingSymlinksInPath().appendingPathComponent("Workspace.json")
        let library = LocalFolioLibrary(workspace: workspace) { _ in true }
        let id = try library.create(drawing: page())
        let directory = library.mediaDirectory(id)
        let address = try XCTUnwrap(FolioLinkCache.droppedURL("http://example.test/"))
        let link = FolioLinkCache(url: address, preview: nil, response: nil, mime: nil)
        let first = try link.store(title: "", in: directory)
        XCTAssertEqual(first.name, "example.test")
        XCTAssertEqual(first.height, 76)
        XCTAssertFalse(try library.insertLocalLink(id, link: link, title: "Rejected") { _ in false })
        let invalid = FolioLinkCache(url: workspace, preview: nil, response: nil, mime: nil)
        XCTAssertThrowsError(try library.insertLocalLink(id, link: invalid, title: "File") { _ in true })
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path), [first.source])
        let file = try XCTUnwrap(first.file(in: directory))
        try PropertyListEncoder().encode(invalid).write(to: file)
        XCTAssertNil(first.page(in: directory))
        try fm.removeItem(at: file)
        let other = directory.appendingPathComponent("Other.foliolink")
        try PropertyListEncoder().encode(link).write(to: other)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertNil(first.page(in: directory))
    }

    func testSharedImageUsesContentAndPreservesOpaqueSource() throws {
        let image = FolioMediaItem(kind: .image, source: "local.tiff", name: "Photo", width: 64, height: 48)
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let tiff = Data([73, 73, 42, 0])
        for input in [tiff, Data([77, 77, 0, 42]), Data([0, 0, 0, 24]) + Data("ftypheic".utf8)] {
            XCTAssertEqual(try image.sharedBytes(input) { _ in png }, png)
        }
        for input in [png, Data([255, 216, 255]), Data([0, 0, 0, 24]) + Data("ftypavif".utf8)] {
            XCTAssertEqual(try image.sharedBytes(input) { _ in throw CocoaError(.fileReadCorruptFile) }, input)
        }
        let video = FolioMediaItem(kind: .video, source: "a.mov", name: "Clip", width: 64, height: 48)
        XCTAssertEqual(try video.sharedBytes(tiff) { _ in png }, tiff)
        XCTAssertThrowsError(try image.sharedBytes(tiff) { _ in throw CocoaError(.fileReadCorruptFile) })
    }

    @MainActor
    func testLocalImageSurvivesSaveRetryUndoAndDuplication() async throws {
        let workspace = root.resolvingSymlinksInPath().appendingPathComponent("Workspace.json")
        let library = LocalFolioLibrary(workspace: workspace) { _ in true }
        let id = try library.create(drawing: page())
        let directory = library.mediaDirectory(id)
        let data = Data([1, 2, 3])
        var record = Data()
        XCTAssertTrue(
            try library.insertLocalImage(id, bytes: data, ext: "png", width: 1920, height: 1080) {
                record = $0
                return true
            })
        let image = try JSONDecoder().decode(FolioMediaItem.self, from: record)
        XCTAssertEqual(image.kind, .image)
        XCTAssertEqual(image.name, "Image")
        XCTAssertEqual([image.width, image.height], [480, 270])
        XCTAssertEqual(image.crop, [0, 0, 1, 1])
        XCTAssertEqual(image.turns, 0)
        XCTAssertFalse(image.flipped)
        XCTAssertTrue(FolioFiles.assetName(image.source))
        XCTAssertNil(image.imageData(in: directory, limit: 2))
        XCTAssertEqual(image.imageData(in: directory, limit: 3), data)
        let file = library.directory.appendingPathComponent(id.uuidString + ".folio")
        let clean = try Data(contentsOf: file)
        try Data("external".utf8).write(to: file)
        library.update(id, drawing: page(image.source))
        XCTAssertTrue(library.unsaved.contains(id))
        try clean.write(to: file)
        XCTAssertTrue(library.retry(id))
        library.update(id, drawing: page())
        XCTAssertEqual(image.imageData(in: directory, limit: 3), data)
        library.update(id, drawing: page(image.source))
        let copy = try library.duplicate(id)
        let reopened = LocalFolioLibrary(workspace: workspace) { _ in true }
        reopened.load()
        XCTAssertEqual(reopened.entry(copy)?.drawing, page(image.source))
        XCTAssertEqual(image.imageData(in: reopened.mediaDirectory(copy), limit: 3), data)
    }

    @MainActor
    func testLocalImageRejectionDiscardsOnlyNewBytes() async throws {
        let workspace = root.resolvingSymlinksInPath().appendingPathComponent("Workspace.json")
        let library = LocalFolioLibrary(workspace: workspace) { _ in true }
        let id = try library.create(drawing: page())
        let directory = library.mediaDirectory(id)
        let data = Data([4, 5])
        let first = try FolioMediaItem.storeImage(data, ext: "jpg", width: 800, height: 1600, in: directory)
        XCTAssertEqual([first.width, first.height], [170, 340])
        XCTAssertFalse(try library.insertLocalImage(id, bytes: data, ext: "jpg", width: 3, height: 4) { _ in false })
        XCTAssertThrowsError(try FolioMediaItem.write(data, ext: "x/../../other", in: directory))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path), [first.source])
        let link = UUID().uuidString + ".png"
        try fm.createSymbolicLink(
            at: directory.appendingPathComponent(link),
            withDestinationURL: directory.appendingPathComponent(first.source))
        let image = FolioMediaItem(kind: .image, source: link, name: "Image", width: 3, height: 4)
        XCTAssertNil(image.imageData(in: directory, limit: 4))
        XCTAssertEqual(first.imageData(in: directory, limit: 4), data)
    }

    @MainActor
    func testImportRejectsExtraAssetsAndRollsBackFailedCommit() async throws {
        let name = UUID().uuidString + ".png"
        let files = FolioFiles(directory: root, accepts: { _ in true }) { bytes, url in
            if url.pathExtension == "folio" { throw CocoaError(.fileWriteNoPermission) }
            try bytes.write(to: url, options: .atomic)
        }
        for drawing in [page(), page(name)] {
            do {
                _ = try await files.importCopy(title: "", drawing: drawing, media: [name: Data([1])])
                XCTFail("Unexpected import")
            } catch {}
        }
        do {
            _ = try await store().importCopy(title: "", drawing: page(name), media: [name: Data([1])]) { false }
            XCTFail("Import committed after access was revoked")
        } catch CocoaError.fileWriteNoPermission {}
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    private func backup(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString + ".recovery")
    }

    @MainActor
    func testDuplicateOwnsOnlyCurrentAssetsAndNoPublicationIDs() async throws {
        let files = store()
        let name = UUID().uuidString + ".png"
        var item = FolioFile(drawing: page(name), title: "Sketch")
        item.objectIDs = FolioObjectIDs(keys: ["7": UUID().uuidString])
        let media = files.mediaDirectory(item.id)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        let original = media.appendingPathComponent(name)
        try Data([1, 2]).write(to: original)
        try Data([3]).write(to: media.appendingPathComponent(UUID().uuidString + ".png"))
        try files.save(item)
        let copy = try files.duplicate(item)
        XCTAssertNotEqual(copy.id, item.id)
        XCTAssertNil(copy.objectIDs)
        XCTAssertEqual(copy.name, "Sketch (Copy)")
        let target = files.mediaDirectory(copy.id)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.path), [name])
        try Data([4]).write(to: original)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(name)), Data([1, 2]))
        try fm.removeItem(at: original)
        XCTAssertThrowsError(try files.duplicate(item))
        XCTAssertEqual(try store().load().entries.count, 2)
    }

    @MainActor
    func testTrashSurvivesRestartWithoutOfferingBackupAndDeletesOnlyItsOwnFiles() async throws {
        let files = store()
        let name = UUID().uuidString + ".png"
        var item = FolioFile(drawing: page(name))
        let media = files.mediaDirectory(item.id)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try Data([6]).write(to: media.appendingPathComponent(name))
        try files.save(item)
        item.title = "Current"
        try files.save(item)
        let copy = try files.duplicate(item)
        try files.moveToTrash(item.id)
        XCTAssertThrowsError(try files.save(item))
        let reopened = store()
        let result = try reopened.load()
        XCTAssertFalse(result.unreadable)
        XCTAssertEqual(result.entries, [copy])
        XCTAssertEqual(result.trash, [item])
        XCTAssertTrue(result.recoveries.isEmpty)
        XCTAssertTrue(try reopened.restore(item.id))
        XCTAssertTrue(try store().load().entries.contains(item))
        try reopened.moveToTrash(item.id)
        let foreign = media.appendingPathComponent("unrelated")
        try Data([9]).write(to: foreign)
        XCTAssertThrowsError(try reopened.deletePermanently(item.id))
        XCTAssertEqual(try Data(contentsOf: foreign), Data([9]))
        try fm.removeItem(at: foreign)
        XCTAssertTrue(try reopened.deletePermanently(item.id))
        XCTAssertFalse(fm.fileExists(atPath: media.path))
        XCTAssertFalse(fm.fileExists(atPath: backup(item.id).path))
        XCTAssertEqual(try store().load().entries, [copy])
        XCTAssertEqual(try Data(contentsOf: files.mediaDirectory(copy.id).appendingPathComponent(name)), Data([6]))
    }

    @MainActor
    func testLocalOnlyBuildPreservesPotentialOwnerRecords() async throws {
        let files = store()
        var item = FolioFile(drawing: page())
        item.objectIDs = FolioObjectIDs()
        try files.save(item)
        XCTAssertFalse(try files.needsSharingClient(item))
        let journal = root.appendingPathComponent(FolioFiles.sharingJournal)
        try Data([1]).write(to: journal)
        XCTAssertTrue(try files.needsSharingClient(item))
        XCTAssertFalse(try files.needsSharingClient(files.duplicate(item)))
        XCTAssertEqual(try Data(contentsOf: journal), Data([1]))
    }

    @MainActor
    func testReplacedTrashEntryCannotBeRestoredOrDeletedByStaleConfirmation() async throws {
        let files = store()
        var item = FolioFile(drawing: page())
        try files.save(item)
        try files.moveToTrash(item.id)
        let url = root.appendingPathComponent(item.id.uuidString + ".trashed")
        item.title = "External change"
        let bytes = try JSONEncoder().encode(item)
        try bytes.write(to: url, options: .atomic)
        XCTAssertThrowsError(try files.restore(item.id))
        XCTAssertThrowsError(try files.deletePermanently(item.id))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    @MainActor
    func testLateFilePreventsFolderRemoval() async throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
        let late = root.appendingPathComponent("late")
        try Data([7]).write(to: late)
        XCTAssertThrowsError(try FolioFiles.removeSingleItem(root, directory: true))
        XCTAssertThrowsError(try FolioFiles.removeSingleItem(root))
        XCTAssertEqual(try Data(contentsOf: late), Data([7]))
    }

    @MainActor
    func testInterruptedPermanentDeletionAndRestoreConflict() async throws {
        let files = store()
        var item = FolioFile(drawing: page())
        try files.save(item)
        item.title = "Updated"
        try files.save(item)
        try files.moveToTrash(item.id)
        try Data([1]).write(to: primary(item.id))
        XCTAssertThrowsError(try files.restore(item.id))
        XCTAssertThrowsError(try files.deletePermanently(item.id))
        XCTAssertEqual(try Data(contentsOf: primary(item.id)), Data([1]))
        try fm.removeItem(at: primary(item.id))
        try fm.moveItem(
            at: root.appendingPathComponent(item.id.uuidString + ".trashed"),
            to: root.appendingPathComponent(item.id.uuidString + ".purging"))
        let result = try store().load()
        XCTAssertTrue(result.trash.isEmpty && result.entries.isEmpty && result.recoveries.isEmpty)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @MainActor
    func testDiskFullAtEachWriteBoundaryAndRetry() async throws {
        var fail: String?
        let files = FolioFiles(directory: root, accepts: { _ in true }) { data, url in
            if url.lastPathComponent == fail { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .atomic)
        }
        var entry = FolioFile(drawing: page(), title: "First")
        try files.save(entry)
        entry.title = "Second"
        try files.save(entry)
        let primary = primary(entry.id)
        let previous = backup(entry.id).appendingPathComponent("previous.json")
        let first = try Data(contentsOf: previous)
        let second = try Data(contentsOf: primary)
        entry.title = "Third"
        fail = previous.lastPathComponent
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: previous), first)
        XCTAssertEqual(try Data(contentsOf: primary), second)
        fail = primary.lastPathComponent
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: previous), second)
        XCTAssertEqual(try Data(contentsOf: primary), second)
        XCTAssertEqual(try store().load().entries.first?.title, "Second")
        fail = nil
        try files.save(entry)
        XCTAssertEqual(try store().load().entries, [entry])
        XCTAssertEqual(try Data(contentsOf: previous), second)
    }

    @MainActor
    func testRotationProtectsOnlyReferencedMediaAndDoesNotTouchUndoFiles() async throws {
        let files = store()
        let names = (0..<3).map { _ in UUID().uuidString + ".png" }
        var entry = FolioFile(drawing: page(names[0]))
        let media = files.mediaDirectory(entry.id)
        let recovery = backup(entry.id)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        for name in names { try Data(name.utf8).write(to: media.appendingPathComponent(name)) }
        try files.save(entry)
        entry.drawing = page(names[1])
        try files.save(entry)
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: recovery.path).sorted(), [names[0], "previous.json"].sorted())
        entry.drawing = page()
        try files.save(entry)
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: recovery.path).sorted(), [names[1], "previous.json"].sorted())
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: media.path).sorted(), names.sorted())
        try Data([1]).write(to: recovery.appendingPathComponent(".copying"))
        try Data([2]).write(to: recovery.appendingPathComponent(names[2]))
        try Data([3]).write(to: recovery.appendingPathComponent("keep.txt"))
        try fm.removeItem(at: primary(entry.id))
        try fm.removeItem(at: media)
        let reopened = store()
        let offer = try XCTUnwrap(reopened.load().recoveries.first)
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: recovery.path).sorted(),
            [names[1], "keep.txt", "previous.json"].sorted())
        let copy = try reopened.recover(offer)
        let recovered = reopened.mediaDirectory(copy.id).appendingPathComponent(names[1])
        XCTAssertEqual(try Data(contentsOf: recovered), Data(names[1].utf8))
        XCTAssertFalse(fm.fileExists(atPath: primary(entry.id).path))
        let next = try store().load()
        XCTAssertEqual(next.entries, [copy])
        XCTAssertTrue(next.recoveries.isEmpty)
    }

    @MainActor
    func testOriginalReplacedDuringBackupIsPreserved() async throws {
        let entry = FolioFile(drawing: page())
        let url = primary(entry.id)
        let replacement = Data("replaced".utf8)
        let files = FolioFiles(directory: root, accepts: { _ in true }) { data, target in
            try data.write(to: target, options: .atomic)
            if target.lastPathComponent == "previous.json" { try replacement.write(to: url, options: .atomic) }
        }
        try files.save(entry)
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: url), replacement)
        XCTAssertEqual(try store().load().recoveries.first?.entry, entry)
    }

    @MainActor
    func testExternalReplacementAndInvalidBackupArePreserved() async throws {
        let files = store()
        var entry = FolioFile(drawing: page())
        try files.save(entry)
        entry.title = "New"
        try files.save(entry)
        let partial = Data("{".utf8)
        let previous = backup(entry.id).appendingPathComponent("previous.json")
        try partial.write(to: primary(entry.id))
        XCTAssertThrowsError(try files.save(entry))
        XCTAssertEqual(try Data(contentsOf: primary(entry.id)), partial)
        let reopened = store()
        let offer = try XCTUnwrap(reopened.load().recoveries.first)
        try partial.write(to: previous)
        XCTAssertThrowsError(try reopened.recover(offer))
        let result = try store().load()
        XCTAssertTrue(result.unreadable)
        XCTAssertTrue(result.entries.isEmpty && result.recoveries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: previous), partial)
    }

    @MainActor
    func testInterruptedRecoveryCleansOnlyStagedFilesBeforeCommit() async throws {
        let files = store()
        let source = UUID().uuidString + ".png"
        let entry = FolioFile(drawing: page())
        try files.save(entry)
        let pending = files.mediaDirectory(UUID())
        let committed = files.mediaDirectory(entry.id)
        for directory in [pending, committed] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            try Data([0]).write(to: directory.appendingPathComponent(source))
            try Data([1]).write(to: directory.appendingPathComponent("keep.txt"))
            try JSONEncoder().encode([source]).write(to: directory.appendingPathComponent(".recovering"))
        }
        XCTAssertEqual(try store().load().entries, [entry])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: pending.path), ["keep.txt"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: committed.path).sorted(), [source, "keep.txt"].sorted())
    }

    @MainActor
    func testMissingMediaCanBeRecoveredAndFailedCopyLeavesNoPublicationOrPartialFolder() async throws {
        let files = store()
        let name = UUID().uuidString + ".png"
        var entry = FolioFile(drawing: page(name))
        let media = files.mediaDirectory(entry.id)
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try Data([8, 9]).write(to: media.appendingPathComponent(name))
        try files.save(entry)
        entry.title = "Second"
        try files.save(entry)
        try fm.removeItem(at: media)
        let reopened = FolioFiles(directory: root, accepts: { _ in true }) { data, file in
            if file.pathExtension == "folio" { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: file, options: .atomic)
        }
        let snapshot = try reopened.load()
        XCTAssertEqual(snapshot.entries, [entry])
        let offer = try XCTUnwrap(snapshot.recoveries.first)
        let contents = try fm.contentsOfDirectory(atPath: root.path).sorted()
        XCTAssertThrowsError(try reopened.recover(offer))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).sorted(), contents)
        let next = store()
        let copy = try next.recover(XCTUnwrap(next.load().recoveries.first))
        XCTAssertEqual(try Data(contentsOf: next.mediaDirectory(copy.id).appendingPathComponent(name)), Data([8, 9]))
        XCTAssertEqual(try store().load().entries.count, 2)
        try next.moveToTrash(entry.id)
        XCTAssertFalse(try next.restore(entry.id))
        XCTAssertNil(next.recovery(entry.id, excluding: [copy]))
        try next.moveToTrash(copy.id)
        let again = try store().load()
        XCTAssertTrue(again.recoveries.isEmpty)
        XCTAssertNil(next.recovery(entry.id, excluding: again.entries + again.trash))
    }

    #if os(macOS)
        @MainActor
        func testSymlinkCannotBecomeBackupStorage() async throws {
            let files = store()
            let entry = FolioFile(drawing: page())
            try files.save(entry)
            let other = root.appendingPathComponent("other")
            try fm.createDirectory(at: other, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: backup(entry.id), withDestinationURL: other)
            XCTAssertThrowsError(try files.save(entry))
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: other.path).isEmpty)
            XCTAssertEqual(try store().load().entries, [entry])
        }
    #endif

    @MainActor
    func testInaccessibleDirectoryCanBeRetried() async throws {
        try Data([0]).write(to: root)
        let files = store()
        XCTAssertThrowsError(try files.load())
        let entry = FolioFile(drawing: page())
        XCTAssertThrowsError(try files.save(entry))
        try fm.removeItem(at: root)
        try files.save(entry)
        XCTAssertEqual(try store().load().entries, [entry])
    }
}
