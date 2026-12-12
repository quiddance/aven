import AppKit
import XCTest

@testable import AvenKit

final class DownloadFlightTests: XCTestCase {
    @MainActor
    func testStartBelongsToTheWindowDisplayingItsSourcePage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let primary = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { primary.shutdown() }
        primary.navigate("https://example.test/download")
        let page = try XCTUnwrap(primary.selectedTab?.id)
        let windows = RegularWindows(primary: primary)
        let child = primary.makeRegularWindowStore()
        defer { child.shutdown() }
        windows.add(child)
        child.selectTab(page)
        windows.activate(child)
        let origin = NSPoint(x: 200, y: 300)
        primary.downloadDidStart("fixture", page: page.uuidString, screenPoint: origin)
        let flight = try XCTUnwrap(primary.downloads.flight)
        XCTAssertEqual(flight.owner, ObjectIdentifier(child))
        XCTAssertEqual(flight.origin, origin)
        XCTAssertTrue(child.downloads === primary.downloads)
    }

    @MainActor
    func testHiddenSidebarDoesNotReplayADownloadFlight() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.toggleSidebar()
        store.downloadDidStart("fixture", page: UUID().uuidString, screenPoint: .zero)
        XCTAssertNil(store.downloads.flight)
    }
}
