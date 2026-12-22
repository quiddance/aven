import AvenBridge
import XCTest

@testable import AvenKit

final class DeviceCaptureTests: XCTestCase {
    @MainActor
    func testMeetingEndsButDevicesRemainVisibleUntilReleased() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://call.example.com/room")
        let meeting = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(store.selectedPage as? TestPage)
        page.meeting = true
        XCTAssertTrue(store.deviceCaptures.isEmpty)
        page.capturingCamera = true
        page.capturingMicrophone = true
        store.pageDidChange(page.identifier)
        let both = try XCTUnwrap(store.deviceCaptures.first)
        XCTAssertEqual(both.devices, "Camera and microphone")
        XCTAssertTrue(store.mediaTabs.isEmpty)
        page.meeting = false
        page.capturingMicrophone = false
        store.pageDidChange(page.identifier)
        let camera = try XCTUnwrap(store.deviceCaptures.first)
        XCTAssertEqual(camera.devices, "Camera")
        store.stopCapture(both)
        XCTAssertTrue(page.actions.isEmpty)

        store.addSpace(name: "Other", profileID: store.space.profileID)
        store.navigate("https://example.com/record")
        let other = try XCTUnwrap(store.selectedPage as? TestPage)
        other.capturingMicrophone = true
        XCTAssertEqual(store.deviceCaptures.map(\.devices), ["Camera", "Microphone"])
        store.stopCapture(camera)
        XCTAssertEqual(page.actions, [.stopDeviceCapture])
        XCTAssertTrue(other.actions.isEmpty)
        XCTAssertTrue(store.selectedPage === other)
        XCTAssertEqual(store.deviceCaptures.count, 2, "Wait for Chromium to report release")
        store.selectCapture(camera)
        XCTAssertEqual(store.selectedTab?.id, meeting.id)
        XCTAssertTrue(store.selectedPage === page)
        page.capturingCamera = false
        store.pageDidChange(page.identifier)
        XCTAssertEqual(store.deviceCaptures.map(\.devices), ["Microphone"])
    }

    @MainActor
    func testStaleRowsCannotStopLockedOrReplacedPages() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com")
        let page = try XCTUnwrap(store.selectedPage as? TestPage)
        page.capturingMicrophone = true
        page.mediaKind = .audio
        let source = try XCTUnwrap(store.deviceCaptures.first)
        store.dismissMediaControls(source.id)
        XCTAssertEqual(store.deviceCaptures.count, 1)
        page.accessLocked = true
        XCTAssertTrue(store.deviceCaptures.isEmpty)
        store.stopCapture(source)
        XCTAssertTrue(page.actions.isEmpty)
        let replacement = TestPage(page.identifier)
        replacement.url = page.url
        replacement.capturingMicrophone = true
        store.pages[source.id] = replacement
        store.stopCapture(source)
        XCTAssertTrue(replacement.actions.isEmpty)
    }
}
