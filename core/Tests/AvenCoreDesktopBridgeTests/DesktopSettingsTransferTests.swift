import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSettingsTransferTests: XCTestCase {
    private typealias Navigation = DesktopSettingsNavigation
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .unavailable, accountTitle: "Identity 🗝", profileAccessible: true, browserSource: true)

    private func intent(_ transfer: DesktopSettingsTransfer, _ id: Int) -> Data {
        Data("1|\(transfer.window.uuidString)|\(transfer.session.uuidString)|\(transfer.revision)|\(id)".utf8)
    }

    func testSharedFramesAndActionsMatchBothHosts() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = repo.appendingPathComponent("platforms/desktop/settings-view/tests/fixtures/navigation-v1.json")
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [[String: Any]])
        XCTAssertEqual(cases.count, 2)
        for (host, fixture) in zip([mac, windows], cases) {
            var expected = try XCTUnwrap(fixture["frame"] as? [String: Any])
            let window = try XCTUnwrap(UUID(uuidString: try XCTUnwrap(expected["window"] as? String)))
            let session = try XCTUnwrap(expected["session"] as? String)
            for key in ["back", "selectIcon"] {
                let nav = Navigation(window: window, host: host)
                XCTAssertTrue(
                    nav.perform(.openSiteTransparency, from: nav.snapshot.scope, current: host, admitted: true))
                let transfer = DesktopSettingsTransfer(nav)
                let bytes = try XCTUnwrap(transfer.refresh(current: host, admitted: true))
                expected["session"] = transfer.session.uuidString
                let actual = try JSONSerialization.jsonObject(with: bytes)
                XCTAssertEqual(
                    try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
                    try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys]))
                let wire = try XCTUnwrap(fixture[key] as? String)
                    .replacingOccurrences(of: session, with: transfer.session.uuidString)
                XCTAssertTrue(transfer.perform(Data(wire.utf8), current: host, admitted: true))
                XCTAssertEqual(nav.snapshot.pane, .section(key == "back" ? .general : .icon))
                XCTAssertFalse(transfer.perform(Data(wire.utf8), current: host, admitted: true))
            }
        }
    }

    func testForeignStaleDisabledAndMalformedActionsCannotSelect() throws {
        let nav = Navigation(window: UUID(), host: windows)
        let transfer = DesktopSettingsTransfer(nav)
        let foreign = DesktopSettingsTransfer(Navigation(window: transfer.window, host: windows))
        XCTAssertNotNil(foreign.refresh(current: windows, admitted: true))
        XCTAssertNotNil(transfer.refresh(current: windows, admitted: true))
        let stale = intent(transfer, 3)
        XCTAssertNotNil(transfer.refresh(current: windows, admitted: true))
        let valid = intent(transfer, 3)
        for bad in [
            stale, intent(foreign, 3), intent(transfer, 0), intent(transfer, 2), intent(transfer, 12),
            valid + Data([0]), Data(valid.dropFirst()), Data(repeating: 1, count: 101),
        ] {
            XCTAssertFalse(transfer.perform(bad, current: windows, admitted: true))
        }
        XCTAssertFalse(transfer.perform(valid, current: windows, admitted: false))
        XCTAssertFalse(transfer.perform(valid, current: windows, admitted: true))
        let disabled = try XCTUnwrap(transfer.refresh(current: windows, admitted: false))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: disabled) as? [String: Any])
        XCTAssertEqual(frame["enabled"] as? Bool, false)
        XCTAssertFalse(transfer.perform(intent(transfer, 3), current: windows, admitted: true))
        XCTAssertNotNil(transfer.refresh(current: windows, admitted: true))
        XCTAssertTrue(nav.refresh(window: transfer.window, host: windows))
        XCTAssertFalse(transfer.perform(intent(transfer, 3), current: windows, admitted: true))
        XCTAssertEqual(nav.snapshot.pane, .section(.general))
    }

    func testRemovingWindowsDetailRejectsPendingBackAndRemovesTheControl() throws {
        let nav = Navigation(window: UUID(), host: windows)
        XCTAssertTrue(nav.perform(.openSiteTransparency, from: nav.snapshot.scope, current: windows, admitted: true))
        let transfer = DesktopSettingsTransfer(nav)
        XCTAssertNotNil(transfer.refresh(current: windows, admitted: true))
        let back = intent(transfer, 0)
        let unavailable = Navigation.Host.windows(siteTransparency: false)
        XCTAssertFalse(transfer.perform(back, current: unavailable, admitted: true))
        let bytes = try XCTUnwrap(transfer.refresh(current: unavailable, admitted: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertNil(frame["back"])
        XCTAssertFalse(transfer.perform(intent(transfer, 0), current: unavailable, admitted: true))
        XCTAssertEqual(nav.snapshot.pane, .section(.general))
    }

    func testCapabilityLossAndRejectedUpdatesRetireActions() {
        let nav = Navigation(window: UUID(), host: mac)
        let transfer = DesktopSettingsTransfer(nav)
        XCTAssertNotNil(transfer.refresh(current: mac, admitted: true))
        let excluded = Navigation.Host.macOS(
            account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
        XCTAssertFalse(transfer.perform(intent(transfer, 2), current: excluded, admitted: true))
        XCTAssertEqual(nav.snapshot.selected, .general)
        XCTAssertNotNil(transfer.refresh(current: mac, admitted: true))
        transfer.retire()
        XCTAssertFalse(transfer.perform(intent(transfer, 2), current: mac, admitted: true))
        XCTAssertNil(transfer.refresh(current: windows, admitted: true))
        let invalid = Navigation.Host.macOS(
            account: .inactive, accountTitle: "Bad\0", profileAccessible: true, browserSource: true)
        XCTAssertNil(transfer.refresh(current: invalid, admitted: true))
        XCTAssertFalse(transfer.perform(intent(transfer, 2), current: invalid, admitted: true))
    }
}
