import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class DeviceCaptureRowTests: XCTestCase {
    @MainActor
    func testSourcesFitNarrowSidebarWithoutPlaybackOrAWindow() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for index in 1...3 {
            store.navigate("https://call-\(index).example.test")
            let tab = try XCTUnwrap(store.selectedTab)
            let page = QuickViewTestPage(tab.id.uuidString)
            page.url = tab.url
            page.title = "Design review with the engineering team"
            page.capturingMicrophone = index != 3
            page.capturingCamera = index != 2
            store.pages[tab.id] = page
            store.pageDidChange(page.identifier)
            XCTAssertTrue(store.mediaTabs.isEmpty)
            XCTAssertEqual(store.deviceCaptures.count, index)
            for scheme in [ColorScheme.light, .dark] {
                let view = SidebarMediaControls(store: store, captures: store.deviceCaptures)
                    .frame(width: 184)
                    .environment(\.colorScheme, scheme)
                let size = NSHostingView(rootView: view).fittingSize
                XCTAssertEqual(size.width, 184, accuracy: 1)
                XCTAssertEqual(size.height, [44, 92, 100][index - 1], accuracy: 1)
            }
        }
    }
}
