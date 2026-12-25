#if AVEN_FOLIO_FILES
    import AvenKit
    import AvenCore
    import XCTest
    @testable import AvenUI

    final class FolioDocumentTests: XCTestCase {
        private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        private let source = "00000000-0000-4000-8000-000000000001.foliolink"

        override func setUpWithError() throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }

        override func tearDownWithError() throws {
            try FileManager.default.removeItem(at: directory)
        }

        @MainActor
        private func browser(_ name: String) -> AvenStore {
            AvenStore(engine: nil, stateURL: directory.appendingPathComponent(name), monitorDownloadFiles: false)
        }

        @MainActor
        func testFinderOpensIndependentPrivateCopiesWithoutNavigation() async throws {
            let owner = browser("owner.json")
            defer { owner.shutdown() }
            let library = try XCTUnwrap(owner.folios)
            let page = Data(
                #"""
                {"version":1,"drawing":{"version":1,"rectangles":[{"id":1,"origin":[0,0],"size":[368,76]}],"connectors":[]},
                 "notes":{},"media":{"1":{"kind":"page","source":"\#(source)","name":"Card","width":368,"height":76,
                 "crop":[0,0,1,1],"turns":0,"flipped":false}}}
                """#.utf8)
            let cache = FolioLinkCache(
                url: try XCTUnwrap(URL(string: "https://example.org/")), preview: nil,
                response: Data("private response".utf8), mime: "text/html", summary: "Saved card")
            let id = try await library.importCopy(
                title: "Field notes", drawing: page, media: [source: try PropertyListEncoder().encode(cache)])
            try library.persistIDs(id)
            let original = try XCTUnwrap(library.entry(id))
            let file = directory.appendingPathComponent("Notes 1.FOLIO")
            FolioDocuments.export(id, format: .folio, to: file, in: owner)
            await owner.folioFileTask?.value
            XCTAssertNil(owner.error)
            XCTAssertEqual(library.entry(id), original)
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(bytes.range(of: Data("private response".utf8)))
            let receiver = browser("receiver.json")
            defer { receiver.shutdown() }
            let copies = try XCTUnwrap(receiver.folios)
            let previous = receiver.selectedTab?.id
            XCTAssertFalse(
                FolioDocuments.accept(try XCTUnwrap(URL(string: "https://example.org/notes.folio")), in: receiver))
            XCTAssertFalse(FolioDocuments.accept(file.appendingPathExtension("pdf"), in: receiver))
            XCTAssertNil(receiver.folioFileTask)
            var startup = BrowserStartup()
            startup.presentOnboarding()
            XCTAssertTrue(startup.deferExternalOpen(.init(url: file, modifiers: 0)))
            for item in startup.finishOnboarding() {
                XCTAssertTrue(FolioDocuments.accept(item.url, in: receiver))
            }
            await receiver.folioFileTask?.value
            XCTAssertNil(receiver.error)
            XCTAssertEqual(receiver.librarySection, .folios)
            let first = try XCTUnwrap(receiver.selectedFolioID)
            XCTAssertNotEqual(first, id)
            let copy = try XCTUnwrap(copies.entry(first))
            XCTAssertNil(copy.objectIDs)
            XCTAssertEqual(copy.title, "Field notes")
            XCTAssertNotNil(FolioSession(copy.drawing))
            let imported = try XCTUnwrap(
                FolioLinkCache.read(copies.mediaDirectory(first).appendingPathComponent(source)))
            XCTAssertEqual(imported.summary, "Saved card")
            XCTAssertNil(imported.response)
            let corrupt = directory.appendingPathComponent("Broken.folio")
            try bytes.dropLast().write(to: corrupt)
            XCTAssertTrue(FolioDocuments.accept(corrupt, in: receiver))
            XCTAssertTrue(FolioDocuments.accept(file, in: receiver))
            await receiver.folioFileTask?.value
            XCTAssertTrue(receiver.error?.contains("Broken.folio") == true)
            XCTAssertEqual(copies.entries.count, 2)
            XCTAssertNotEqual(first, receiver.selectedFolioID)
            XCTAssertEqual(receiver.selectedTab?.id, previous)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            let reopened = browser("receiver.json")
            defer { reopened.shutdown() }
            reopened.folios?.load()
            XCTAssertEqual(reopened.folios?.entries.count, 2)
            XCTAssertNil(reopened.folios?.failure)
        }

        @MainActor
        func testCancelAndInvalidFilesLeaveLibraryIntact() async throws {
            let store = browser("state.json")
            defer { store.shutdown() }
            let file = directory.appendingPathComponent("Test.folio")
            let drawing = try XCTUnwrap(FolioSession()).drawing
            let (data, _) = try await FolioArchive.export(
                title: "Test", drawing: drawing, directory: directory, format: .folio)
            try data.write(to: file)
            XCTAssertTrue(FolioDocuments.accept(file, in: store))
            FolioDocuments.cancel(in: store)
            await store.folioFileTask?.value
            XCTAssertEqual(store.folios?.entries.count, 0)
            XCTAssertNil(store.error)
            let alias = directory.appendingPathComponent("Alias.folio")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
            XCTAssertTrue(FolioDocuments.accept(alias, in: store))
            await store.folioFileTask?.value
            XCTAssertNotNil(store.error)
            XCTAssertEqual(store.folios?.entries.count, 0)
            XCTAssertNil(store.selectedFolioID)
            XCTAssertNil(store.folioFileActivity)
        }

        @MainActor
        func testFinderOpenWhileCancellingImportOrExport() async throws {
            let store = browser("State.json")
            defer { store.shutdown() }
            let library = try XCTUnwrap(store.folios)
            let page = try XCTUnwrap(FolioSession()).drawing
            let file = directory.appendingPathComponent("Card.folio")
            let (bytes, _) = try await FolioArchive.export(
                title: "Card", drawing: page, directory: directory, format: .folio)
            try bytes.write(to: file)
            XCTAssertTrue(FolioDocuments.accept(file, in: store))
            FolioDocuments.cancel(in: store)
            XCTAssertTrue(FolioDocuments.accept(file, in: store))
            while let task = store.folioFileTask { await task.value }
            XCTAssertEqual(library.entries.count, 1)
            let id = try XCTUnwrap(store.selectedFolioID)
            let original = library.directory.appendingPathComponent(id.uuidString + ".folio")
            XCTAssertThrowsError(try FolioArchive.checkDestination(original, outside: library.directory))
            let destination = directory.appendingPathComponent("New.folio")
            FolioDocuments.export(id, format: .folio, to: destination, in: store)
            XCTAssertTrue(FolioDocuments.accept(file, in: store))
            FolioDocuments.cancel(in: store)
            while let task = store.folioFileTask { await task.value }
            XCTAssertEqual(library.entries.count, 2)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertNil(store.error)
        }

        @MainActor
        func testMixedBatchReportsOmissionsAndFailures() async throws {
            let store = browser("State.json")
            defer { store.shutdown() }
            let drawing = Data(
                #"""
                {"version":1,"drawing":{"version":1,"rectangles":[{"id":1,"origin":[0,0],"size":[368,76]}],"connectors":[]},
                 "notes":{},"media":{"1":{"kind":"page","source":"\#(source)","name":"Card","width":368,"height":76,
                 "crop":[0,0,1,1],"turns":0,"flipped":false}}}
                """#.utf8)
            let (data, missing) = try await FolioArchive.export(
                title: "Missing", drawing: drawing, directory: directory, format: .folio)
            XCTAssertEqual(missing, 1)
            let file = directory.appendingPathComponent("Missing.folio")
            try data.write(to: file)
            XCTAssertTrue(FolioDocuments.accept(file, in: store))
            XCTAssertTrue(FolioDocuments.accept(directory.appendingPathComponent("Broken.folio"), in: store))
            await store.folioFileTask?.value
            XCTAssertEqual(store.folios?.entries.count, 1)
            XCTAssertTrue(store.error?.contains("missing attachments (1)") == true)
            XCTAssertTrue(store.error?.contains("Broken.folio") == true)
        }

        @MainActor
        func testStaticExportsThroughNativeBridge() async throws {
            let page = Data(
                #"""
                {"version":1,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[10,20],"size":[160,100]}],"connectors":[]},"notes":{"7":"First note"}}
                """#.utf8)
            for (format, header) in [(FolioFileFormat.png, Data([137, 80, 78, 71])), (.pdf, Data("%PDF".utf8))] {
                let (data, missing) = try await FolioArchive.export(
                    title: "Offline", drawing: page, directory: directory, format: format)
                XCTAssertTrue(data.starts(with: header))
                XCTAssertEqual(missing, 0)
            }
        }
    }
#endif
