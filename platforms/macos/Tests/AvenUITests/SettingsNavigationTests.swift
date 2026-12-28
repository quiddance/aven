import AvenCore
import XCTest

@testable import AvenUI

final class SettingsNavigationTests: XCTestCase {
    func testStandaloneDeclinesStaleAccountSelectionWithoutLeavingGeneral() {
        let navigation = SettingsNavigation(provider: StandaloneProvider())
        navigation.showsSiteTransparency = true
        XCTAssertFalse(navigation.select(.account))
        XCTAssertEqual(navigation.section, .general)
        XCTAssertTrue(navigation.showsSiteTransparency)
        XCTAssertTrue(navigation.select(.profiles))
        XCTAssertEqual(navigation.section, .profiles)
        XCTAssertFalse(navigation.showsSiteTransparency)
    }

    #if !AVEN_MODULES
        func testCatalogWithoutModulesNeverResolvesTheProvider() {
            func unexpected() -> any ManagedProvider {
                XCTFail("Standalone command discovery resolved the provider")
                return StandaloneProvider()
            }
            let status = SettingsNavigation.accountStatus(unexpected())
            XCTAssertEqual(status, .excluded)
            XCTAssertTrue(CommandAction.matches(CommandAction.settings(account: status), query: "account").isEmpty)
        }
    #endif
}
