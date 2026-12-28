import AvenCore
import AvenCoreDesktopBridge
import XCTest

final class DesktopDebuggingTests: XCTestCase {
    func testStaleAddressWhenDisabledOrPolicyChanges() {
        for (enabled, allowed) in [(true, false), (false, true), (false, false)] {
            let presentation = RemoteDebuggingPresentation(
                enabled: enabled, allowed: allowed, address: "127.0.0.1:12345", timedOut: true)
            XCTAssertFalse(presentation.enabled)
            guard case .off = presentation.status else { return XCTFail("Stale endpoint") }
            XCTAssertEqual(desktopDebuggingPhase(enabled ? 1 : 0, allowed ? 1 : 0, 1, 5000), allowed ? 1 : 0)
        }
    }

    func testStartupRetryAndLateEndpoint() {
        XCTAssertEqual(desktopDebuggingPhase(1, 1, 0, 4999), 2)
        XCTAssertEqual(desktopDebuggingPhase(1, 1, 0, 5000), 3)
        XCTAssertEqual(desktopDebuggingPhase(1, 1, 1, 6000), 4)
        XCTAssertEqual(desktopDebuggingPhase(1, 1, 0, 0), 2)
        XCTAssertEqual(desktopDebuggingPhase(1, 1, 1, -1), 0)
        XCTAssertEqual(desktopDebuggingPhase(1, 2, 1, 0), 0)
    }
}
