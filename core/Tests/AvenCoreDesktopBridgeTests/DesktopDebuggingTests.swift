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

    func testDisplaysOnlyCanonicalLocalEndpoints() throws {
        for (host, port) in [("127.0.0.1", 1), ("[::1]", 65535)] {
            let address = "\(host):\(port)"
            let presentation = RemoteDebuggingPresentation(
                enabled: true, allowed: true, address: address, timedOut: true)
            guard case .endpoint(let text) = presentation.status else { return XCTFail("Missing local endpoint") }
            let endpoint = try XCTUnwrap(URLComponents(string: text))
            XCTAssertEqual(endpoint.scheme, "ws")
            XCTAssertEqual(endpoint.host, host)
            XCTAssertEqual(endpoint.port, port)
            XCTAssertEqual(endpoint.path, "/devtools/browser")
            XCTAssertNil(endpoint.user)
            XCTAssertNil(endpoint.query)
            XCTAssertNil(endpoint.fragment)
        }
    }

    func testInvalidAddressFollowsMissingEndpointRetry() {
        for address in [
            "localhost:9000", "192.0.2.1:9000", "[::]:9000", "::1:9000", "127.0.0.1", "127.0.0.1:",
            "127.0.0.1:0", "[::1]:65536", "[::1]:+12", "127.0.0.1:012", "127.0.0.1:12/path",
            "127.0.0.1:12@example.test:80", "127.0.0.1:12?query", "[::1]:12#fragment", "127.0.0.1:12\n",
        ] {
            let startup = RemoteDebuggingPresentation(enabled: true, allowed: true, address: address, timedOut: false)
            let retry = RemoteDebuggingPresentation(enabled: true, allowed: true, address: address, timedOut: true)
            guard case .starting = startup.status, case .timedOut = retry.status else {
                return XCTFail("Unexpected endpoint for \(address)")
            }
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
