import AvenCore
import XCTest

final class TabDeviceCaptureTests: XCTestCase {
    private let url = URL(string: "https://call.example.test/room")!

    func testOnlyCurrentDevicesAndDocumentMatch() throws {
        let tab = AvenTab(url: url)
        func source(_ page: Int, _ camera: Bool, _ microphone: Bool, _ document: URL? = nil) -> TabDeviceCapture<Int>? {
            TabDeviceCapture(
                tab: tab, page: page, documentURL: document ?? url, camera: camera, microphone: microphone)
        }
        XCTAssertNil(source(1, false, false))
        let both = try XCTUnwrap(source(1, true, true))
        XCTAssertEqual(both.devices, "Camera and microphone")
        XCTAssertEqual(both.host, "call.example.test")
        XCTAssertTrue(both.matches(both))
        XCTAssertFalse(both.matches(try XCTUnwrap(source(2, true, true))))
        XCTAssertFalse(both.matches(try XCTUnwrap(source(1, false, true))))
        XCTAssertFalse(both.matches(try XCTUnwrap(source(1, true, false))))
        XCTAssertFalse(both.matches(try XCTUnwrap(source(1, true, true, url.appendingPathComponent("other")))))
    }

    func testLockedAndUnownedSourcesAreNeverQueried() {
        var workspace = Workspace()
        let first = AvenTab(url: url)
        let second = AvenTab(url: url)
        workspace.spaces[0].tabs = [first, second]
        var locked = AvenSpace(name: "Locked", profileID: workspace.spaces[0].profileID)
        locked.tabs = [AvenTab(url: url)]
        workspace.spaces.append(locked)
        let sources = workspace.deviceCaptures(
            windowTabs: [second.id, locked.tabs[0].id], isLocked: { $0 == locked.id }
        ) { tab in
            XCTAssertEqual(tab.id, second.id)
            return TabDeviceCapture(tab: tab, page: 1, documentURL: url, camera: true, microphone: false)
        }
        XCTAssertEqual(sources.map(\.id), [second.id])
    }
}
