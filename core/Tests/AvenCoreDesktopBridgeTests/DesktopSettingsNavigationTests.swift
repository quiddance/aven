import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSettingsNavigationTests: XCTestCase {
    private typealias Navigation = DesktopSettingsNavigation
    private let windows = Navigation.Host.windows(siteTransparency: true)

    private func mac(
        _ status: ManagedServiceStatus = .excluded, title: String? = nil,
        accessible: Bool = true, source: Bool = true
    ) -> Navigation.Host {
        .macOS(account: status, accountTitle: title, profileAccessible: accessible, browserSource: source)
    }

    func testNativeOrderGroupsTitlesAndPlatformOnlyAccount() {
        let expected: [SettingsSection] = [
            .general, .privacy, .profiles, .autofill, .links, .liveFolders, .essentials, .shortcuts, .icon, .advanced,
        ]
        let win = Navigation(window: UUID(), host: .windows(siteTransparency: false)).snapshot
        XCTAssertEqual(win.rows.map(\.section), expected)
        XCTAssertEqual(
            win.rows.map(\.group),
            [
                nil, .browsing, .browsing, .browsing, .browsing, .browsing, .browsing, .app, .app, .app,
            ])
        XCTAssertEqual(
            win.rows.map(\.title),
            [
                "General", "Privacy", "Profiles", "Passwords & Autofill", "Links", "Live Folders",
                "Dynamic Essentials", "Shortcuts", "App Icon", "Advanced",
            ])
        let standalone = Navigation(window: UUID(), host: mac(title: "Excluded")).snapshot
        XCTAssertEqual(standalone.rows.map(\.section), expected)
        XCTAssertEqual(standalone.rows.map(\.title), expected.map(\.rawValue))
        for status in [
            ManagedServiceStatus.unavailable, .inactive, .needsIdentity, .needsSubscription, .disabled, .entitled,
        ] {
            let configured = Navigation(window: UUID(), host: mac(status, title: "Provider")).snapshot
            XCTAssertEqual(configured.rows.map(\.section), [.general, .account] + expected.dropFirst())
            XCTAssertEqual(configured.rows[1].title, "Provider")
            XCTAssertNil(configured.rows[1].group)
            XCTAssertEqual(Set(configured.rows.map(\.section)), Set(SettingsSection.allCases))
        }
    }

    func testProviderRemovalRetiresSelectionAndRegrantDoesNotReviveIt() {
        let host = mac(.unavailable)
        let nav = Navigation(window: UUID(), host: host)
        XCTAssertEqual(nav.snapshot.rows[1].title, "Account")
        XCTAssertTrue(nav.perform(.select(.account), from: nav.snapshot.scope, current: host, admitted: true))
        let previous = nav.snapshot
        XCTAssertEqual(previous.pane, .section(.account))
        XCTAssertFalse(nav.perform(.select(.account), from: previous.scope, current: mac(), admitted: true))
        XCTAssertEqual(nav.snapshot.pane, .section(.general))
        XCTAssertFalse(nav.perform(.select(.account), from: nav.snapshot.scope, current: mac(), admitted: true))
        XCTAssertTrue(nav.refresh(window: previous.scope.window, host: host))
        XCTAssertFalse(nav.perform(.select(.account), from: previous.scope, current: host, admitted: true))
        XCTAssertEqual(nav.snapshot.selected, .general)
    }

    func testOnlyCurrentAdmittedOwnerCanNavigate() {
        let first = Navigation(window: UUID(), host: windows)
        let other = Navigation(window: UUID(), host: windows)
        let previous = first.snapshot.scope
        XCTAssertFalse(other.refresh(window: previous.window, host: windows))
        XCTAssertFalse(first.refresh(window: previous.window, host: mac()))
        XCTAssertFalse(other.perform(.select(.advanced), from: previous, current: windows, admitted: true))
        XCTAssertFalse(first.perform(.select(.advanced), from: previous, current: windows, admitted: false))
        XCTAssertFalse(first.perform(.select(.account), from: previous, current: windows, admitted: true))
        XCTAssertTrue(first.perform(.select(.profiles), from: previous, current: windows, admitted: true))
        XCTAssertFalse(first.perform(.select(.links), from: previous, current: windows, admitted: true))
        let current = first.snapshot.scope
        XCTAssertTrue(first.refresh(window: current.window, host: windows))
        XCTAssertFalse(first.perform(.select(.links), from: current, current: windows, admitted: true))
        XCTAssertEqual(first.snapshot.pane, .section(.profiles))
        XCTAssertEqual(other.snapshot.pane, .section(.general))
    }

    func testDetailBackAndSectionSwitch() {
        for (host, label) in [(windows, "Back"), (mac(), "Back to General")] {
            let nav = Navigation(window: UUID(), host: host)
            func perform(_ action: Navigation.Action) -> Bool {
                nav.perform(action, from: nav.snapshot.scope, current: host, admitted: true)
            }
            XCTAssertTrue(nav.snapshot.canOpenSiteTransparency)
            XCTAssertFalse(perform(.backToGeneral))
            XCTAssertTrue(perform(.openSiteTransparency))
            XCTAssertFalse(perform(.openSiteTransparency))
            XCTAssertEqual(nav.snapshot.selected, .general)
            XCTAssertEqual(nav.snapshot.pane, .siteTransparency)
            XCTAssertEqual(nav.snapshot.detailBackLabel, label)
            XCTAssertTrue(perform(.backToGeneral))
            XCTAssertEqual(nav.snapshot.pane, .section(.general))
            XCTAssertNil(nav.snapshot.detailBackLabel)
            XCTAssertTrue(perform(.openSiteTransparency))
            XCTAssertTrue(perform(.select(.general)))
            XCTAssertNil(nav.snapshot.detailBackLabel)
            XCTAssertTrue(perform(.openSiteTransparency))
            XCTAssertTrue(perform(.select(.privacy)))
            XCTAssertFalse(perform(.backToGeneral))
            XCTAssertFalse(perform(.openSiteTransparency))
            XCTAssertEqual(nav.snapshot.pane, .section(.privacy))
        }
    }

    func testCapabilityLossAndLockedOrMissingSourcePanes() {
        let nav = Navigation(window: UUID(), host: windows)
        XCTAssertTrue(nav.perform(.openSiteTransparency, from: nav.snapshot.scope, current: windows, admitted: true))
        let unavailable = Navigation.Host.windows(siteTransparency: false)
        XCTAssertTrue(nav.refresh(window: nav.snapshot.scope.window, host: unavailable))
        XCTAssertFalse(nav.snapshot.canOpenSiteTransparency)
        XCTAssertEqual(nav.snapshot.pane, .section(.general))
        XCTAssertFalse(
            nav.perform(.openSiteTransparency, from: nav.snapshot.scope, current: unavailable, admitted: true))
        let locked = mac(accessible: false)
        let local = Navigation(window: UUID(), host: locked)
        XCTAssertEqual(local.snapshot.pane, .lockedProfile)
        XCTAssertFalse(
            local.perform(.openSiteTransparency, from: local.snapshot.scope, current: locked, admitted: true))
        XCTAssertTrue(local.perform(.select(.essentials), from: local.snapshot.scope, current: locked, admitted: true))
        XCTAssertEqual(local.snapshot.pane, .lockedProfile)
        XCTAssertTrue(local.refresh(window: local.snapshot.scope.window, host: mac(source: false)))
        XCTAssertEqual(local.snapshot.pane, .missingBrowserSource)
        XCTAssertTrue(local.refresh(window: local.snapshot.scope.window, host: mac()))
        XCTAssertEqual(local.snapshot.pane, .section(.essentials))
    }
}
