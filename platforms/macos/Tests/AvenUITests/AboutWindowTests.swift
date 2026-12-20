import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class AboutWindowTests: XCTestCase {
    func testQuiddanceAcknowledgmentsMatchBuildAndBundledNotices() throws {
        let projects = QuiddanceProject.acknowledgments
        let byName = Dictionary(uniqueKeysWithValues: projects.map { ($0.name, $0) })
        XCTAssertEqual(byName["Custos"]?.notice, "CustosNotices.txt")
        XCTAssertEqual(byName["Aven VPN"]?.notice, "VPNNotices")
        XCTAssertEqual(byName["Aven Core"]?.url.path, "/quiddance/aven/tree/main/core")
        XCTAssertEqual(byName["Aven Updater"]?.url.path, "/quiddance/aven/tree/main/updater")
        for project in projects {
            XCTAssertEqual(project.url.scheme, "https")
            XCTAssertEqual(project.url.host, "github.com")
            XCTAssertTrue(project.url.path.hasPrefix("/quiddance/"))
        }
        XCTAssertEqual(Set(projects.map(\.repository)).count, projects.count)
    }

    @MainActor
    func testAboutWindowFitsPreviewContentAndCanReopenAfterClosing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let controller = AboutWindowController(store: store)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(window.title, "About Aven")
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertFalse(window.styleMask.contains(.resizable))
        XCTAssertFalse(window.isReleasedWhenClosed)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(content.fittingSize.width, content.bounds.width)
            XCTAssertLessThanOrEqual(content.fittingSize.height, content.bounds.height)
        }
        controller.showWindow(nil)
        XCTAssertTrue(window.isVisible)
        window.close()
        XCTAssertFalse(window.isVisible)
        controller.showWindow(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(controller.window === window)
    }
}
