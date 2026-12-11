import AppKit
import XCTest
@testable import AvenKit

@MainActor
final class WindowRoutingPerformanceTests: XCTestCase {
    func testVisibilityRoutingWithManyTabsKeepsWindowAndProtectionBoundaries() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let primary = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { primary.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let group = RegularWindows(primary: primary)
        let tabs = (0..<250).map { AvenTab(url: URL(string: "https://example.test/\($0)")!, title: "Tab \($0)") }
        primary.workspace.spaces[0].tabs = tabs
        primary.workspace.spaces[0].selectedTabID = tabs[0].id
        let child = primary.makeRegularWindowStore()
        child.configureTabWindow([tabs[1].id], spaceID: primary.space.id)
        group.add(child)
        defer { group.remove(child); child.shutdown() }
        child.selectTab(tabs[1].id)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<2500 {
            XCTAssertEqual(primary.visibleTabIDs, [tabs[0].id])
            XCTAssertEqual(child.visibleTabIDs, [tabs[1].id])
        }
        print(
            "AVEN_DRAG_MEASURE visibility_queries=5000 tabs=250 ms=\((ProcessInfo.processInfo.systemUptime-start)*1000)"
        )
        primary.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertTrue(primary.visibleTabIDs.isEmpty)
        XCTAssertTrue(child.visibleTabIDs.isEmpty)
    }
}
