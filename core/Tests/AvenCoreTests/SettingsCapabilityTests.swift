import AvenCore
import XCTest

final class SettingsCapabilityTests: XCTestCase {
    func testArmourSearchFindsPrivacy() {
        let actions = CommandAction.settings()
        for query in [
            "Aven Armour", "armor", "site protection", "content blocking", "ad blocker", "manage exceptions",
            "exceptions for individual sites",
        ] {
            XCTAssertEqual(CommandAction.matches(actions, query: query).first?.target, .settings(.privacy), query)
        }
    }

    func testStandaloneSettingsExcludeAccountWithoutHidingLocalProfiles() {
        let actions = CommandAction.settings()
        XCTAssertEqual(
            actions.map(\.target),
            SettingsSection.allCases.filter { $0 != .account }.map(CommandAction.Target.settings))
        XCTAssertTrue(CommandAction.matches(actions, query: "account").isEmpty)
        XCTAssertEqual(CommandAction.matches(actions, query: "profiles").first?.target, .settings(.profiles))
    }

    func testConfiguredAccountStaysDiscoverableOfflineAndStaleTargetIsRefused() throws {
        for status in [ManagedServiceStatus.inactive, .unavailable, .needsIdentity, .entitled] {
            let actions = CommandAction.settings(account: status)
            XCTAssertEqual(actions.map(\.target), SettingsSection.allCases.map(CommandAction.Target.settings))
            let action = try XCTUnwrap(CommandAction.matches(actions, query: "account").first)
            guard case .settings(let section) = action.target else { return XCTFail("Missing Account route") }
            XCTAssertEqual(section, .account)
            XCTAssertTrue(section.isAvailable(account: status))
            XCTAssertFalse(section.isAvailable(account: .excluded))
        }
    }

    func testUnrelatedRoutesDoNotReadProviderCapabilities() {
        func unexpected() -> ManagedServiceStatus {
            XCTFail("A local Settings route queried account capabilities")
            return .excluded
        }
        for section in SettingsSection.allCases where section != .account {
            XCTAssertTrue(section.isAvailable(account: unexpected()))
        }
    }
}
