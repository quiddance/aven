import AppKit
import XCTest

@testable import AvenUI

final class HeadlessSmokeTests: XCTestCase {
    @MainActor
    func testHeadlessRequiresAnExplicitSupportedFixtureAndResultDestination() {
        let base = ["--aven-smoke-headless", "--aven-smoke-result=/tmp/result.json"]
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-arc-import-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-history-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-pdf-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-full-page-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-cosmetic-only"]))
        XCTAssertFalse(
            EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-pdf-only", "--aven-smoke-history-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-vpn-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-folio-only"]))
        XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-glance-colors-only"]))
        XCTAssertFalse(
            EngineSmoke.headlessEnabled(
                arguments: base + ["--aven-smoke-history-only", "--aven-smoke-private-storage-interactive"]))
        let modules = base + ["--aven-smoke-module-settings-only"]
        #if AVEN_EXAMPLE_MODULES
            XCTAssertTrue(EngineSmoke.headlessEnabled(arguments: modules))
        #else
            XCTAssertFalse(EngineSmoke.headlessEnabled(arguments: modules))
        #endif
        XCTAssertFalse(EngineSmoke.headlessEnabled(arguments: modules + ["--aven-smoke-history-only"]))
        XCTAssertFalse(EngineSmoke.headlessEnabled(arguments: base))
        XCTAssertFalse(
            EngineSmoke.headlessEnabled(arguments: ["--aven-smoke-headless", "--aven-smoke-result=/tmp/result-only"]))
        XCTAssertFalse(EngineSmoke.headlessEnabled(arguments: ["--aven-smoke-headless", "--aven-smoke-history-only"]))
        XCTAssertFalse(EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-pip-only"]))
        XCTAssertFalse(
            EngineSmoke.headlessEnabled(arguments: base + ["--aven-smoke-history-only", "--aven-smoke-pip-only"]))
    }
}
