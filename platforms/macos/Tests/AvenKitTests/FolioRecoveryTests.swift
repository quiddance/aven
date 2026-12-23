import Foundation
import XCTest

@testable import AvenKit

final class FolioRecoveryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    @MainActor
    func testInterruptedSharedFolioOpensAsAnIndependentPrivateCopy() async throws {
        let state = root.appendingPathComponent("state")
        let library = FolioLibrary(workspace: state)
        let legacy = testFolioPage("Legacy") + Data([0x20])
        let id = try library.create(drawing: legacy)
        library.update(id, title: "Sketches")
        try library.persistIDs(id)
        library.update(id, drawing: testFolioPage("Later"))
        let file = library.directory.appendingPathComponent(id.uuidString + ".folio")
        let damaged = try Data(contentsOf: file).prefix(21)
        try damaged.write(to: file)
        let reopened = FolioLibrary(workspace: state)
        reopened.load()
        XCTAssertNil(reopened.entry(id))
        let offer = try XCTUnwrap(reopened.recoveries.first)
        XCTAssertFalse(offer.incompatible)
        XCTAssertNotNil(offer.entry.objectIDs)
        let copyID = try reopened.recover(id)
        let copy = try XCTUnwrap(reopened.entry(copyID))
        XCTAssertNotEqual(copyID, id)
        XCTAssertEqual(copy.drawing, legacy)
        XCTAssertEqual(copy.name, "Sketches (Recovered)")
        XCTAssertNil(copy.objectIDs)
        XCTAssertThrowsError(try reopened.recover(id))
        reopened.update(copyID, title: "New name")
        let next = FolioLibrary(workspace: state)
        next.load()
        XCTAssertTrue(next.recoveries.isEmpty)
        XCTAssertEqual(next.entries.map(\.name), ["New name"])
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }

    @MainActor
    func testMissingAssetCanBeRemovedWithoutLosingLastCompleteBackup() async throws {
        let state = root.appendingPathComponent("state")
        let library = FolioLibrary(workspace: state)
        let initial = testFolioPage("First")
        let id = try library.create(drawing: initial)
        let media = library.mediaDirectory(id)
        let source = UUID().uuidString + ".png"
        let page = Data(
            #"""
            {"version":1,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[10,20],"size":[160,100]}],"connectors":[]},"notes":{},
            "media":{"7":{"kind":"image","source":"\#(source)","name":"Cover","width":160,"height":100,
            "crop":[0,0,1,1],"turns":0,"flipped":false}}}
            """#.utf8)
        let fm = FileManager.default
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        let asset = media.appendingPathComponent(source)
        try Data([1]).write(to: asset)
        library.update(id, drawing: page)
        XCTAssertTrue(library.unsaved.isEmpty)
        try fm.removeItem(at: asset)
        let reopened = FolioLibrary(workspace: state)
        reopened.load()
        XCTAssertEqual(reopened.recoveries.first?.entry.drawing, initial)
        let repair = testFolioPage("Repaired")
        reopened.update(id, drawing: repair)
        XCTAssertTrue(reopened.unsaved.isEmpty)
        XCTAssertTrue(reopened.recoveries.isEmpty)
        let next = FolioLibrary(workspace: state)
        next.load()
        XCTAssertEqual(next.entry(id)?.drawing, repair)

        // When the backup already has the missing image, renaming should leave the offer usable.
        try Data([2]).write(to: asset)
        next.update(id, drawing: page)
        next.update(id, title: "With image")
        try fm.removeItem(at: asset)
        let damaged = FolioLibrary(workspace: state)
        damaged.load()
        let offer = try XCTUnwrap(damaged.recoveries.first)
        damaged.update(id, title: "Renamed")
        XCTAssertTrue(damaged.unsaved.isEmpty)
        let copyID = try damaged.recover(offer.id)
        XCTAssertEqual(damaged.entry(copyID)?.drawing, page)
        XCTAssertEqual(try Data(contentsOf: damaged.mediaDirectory(copyID).appendingPathComponent(source)), Data([2]))
    }

    @MainActor
    func testUnknownPageAndEnvelopeVersionsNeverReplaceTheOriginal() async throws {
        let state = root.appendingPathComponent("state")
        let library = FolioLibrary(workspace: state)
        let id = try library.create(drawing: testFolioPage("Legacy"))
        let file = library.directory.appendingPathComponent(id.uuidString + ".folio")
        library.update(id, title: "Saved")
        let original = try XCTUnwrap(library.entry(id))
        for futurePage in [true, false] {
            var entry = original
            if futurePage {
                entry.drawing = Data(
                    #"{"version":4,"drawing":{"version":1,"rectangles":[],"connectors":[]},"notes":{}}"#.utf8)
            } else {
                entry.version = 2
            }
            let bytes = try JSONEncoder().encode(entry)
            try bytes.write(to: file)
            let next = FolioLibrary(workspace: state)
            next.load()
            XCTAssertTrue(next.entries.isEmpty)
            XCTAssertEqual(next.recoveries.first?.incompatible, true)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    #if canImport(CAvenFolio)
        @MainActor
        func testInvalidNestedDrawingUsesTheNativeReader() async throws {
            let state = root.appendingPathComponent("state")
            let library = FolioLibrary(workspace: state)
            let id = try library.create(drawing: testFolioPage("Good"))
            library.update(id, title: "Latest")
            let file = library.directory.appendingPathComponent(id.uuidString + ".folio")
            var broken = try XCTUnwrap(library.entry(id))
            broken.drawing = Data(
                #"{"version":1,"drawing":{"version":1,"rectangles":[],"connectors":[]},"notes":{"99":"Missing"}}"#.utf8)
            let bytes = try JSONEncoder().encode(broken)
            try bytes.write(to: file)
            let next = FolioLibrary(workspace: state)
            next.load()
            XCTAssertTrue(next.entries.isEmpty)
            XCTAssertEqual(next.recoveries.first?.entry.drawing, testFolioPage("Good"))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    #endif
}
