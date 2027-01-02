import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSettingsSearchTests: XCTestCase {
    private typealias Search = DesktopSettingsSearch
    private typealias Navigation = DesktopSettingsNavigation
    private let host = Navigation.Host.windows(siteTransparency: true)
    private lazy var owner = Navigation(window: UUID(), host: host)
    private lazy var search = Search(owner)
    private var features: Set<Search.Feature> = [.blocking, .search, .providers, .websites, .downloads]

    private func suggestions(_ query: String) throws -> Search.Results {
        try XCTUnwrap(
            search.suggest(query, from: owner.snapshot.scope, current: host, features: features, admitted: true))
    }

    @discardableResult
    private func perform(_ action: Search.Action, admitted: Bool = true) -> [Search.Effect]? {
        search.perform(action, from: owner.snapshot.scope, current: host, features: features, admitted: admitted)
    }

    func testPinnedGeneralSearchMatchesOnlyMountedLabelsAndAliases() throws {
        features = []
        XCTAssertTrue(try suggestions("sidebar").rows.isEmpty)
        XCTAssertTrue(try suggestions("address bar").rows.isEmpty)

        features = [.sidebarPosition]
        XCTAssertEqual(try suggestions("sidebar position").rows.compactMap(\.heading), ["Sidebar"])
        XCTAssertTrue(try suggestions("full URL").rows.isEmpty)
        let stale = try suggestions("position")
        features = [.fullURL]
        XCTAssertNil(perform(.submit(stale, index: nil)))
        XCTAssertTrue(try suggestions("sidebar position").rows.isEmpty)
        let choice = try suggestions("URL full")
        XCTAssertEqual(choice.rows.map(\.label), ["Address bar  ·  General"])
        guard case .revealAfterLayout(let heading) = perform(.submit(choice, index: nil))?.last else {
            return XCTFail("Missing child window heading")
        }
        XCTAssertEqual(heading.title, "Address bar")
        features.insert(.sidebarPosition)
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertEqual(try suggestions("position URL").rows.compactMap(\.heading), ["Sidebar and address bar"])
    }

    func testTabSwitcherRequiresItsOwnWindowsCapabilityThroughoutNavigation() throws {
        XCTAssertNotNil(perform(.visit(.links)))
        features = [.general, .defaultApps, .sidebarPosition, .fullURL, .updates]
        let disabled = try suggestions("tab switcher")
        XCTAssertTrue(disabled.rows.isEmpty)
        XCTAssertNil(perform(.submit(disabled, index: nil)))
        features.insert(.tabSwitcher)
        XCTAssertEqual(
            try suggestions("general").rows.compactMap(\.heading),
            ["Startup", "Default browser", "Sidebar and address bar", "Tab switcher", "Web transparency", "Updates"])
        XCTAssertTrue(try suggestions("gallery").rows.isEmpty)
        let stale = try suggestions("switcher GENERAL tab")
        XCTAssertEqual(stale.rows.map(\.label), ["Tab switcher  ·  General"])
        features.remove(.tabSwitcher)
        XCTAssertNil(perform(.submit(stale, index: 0)))
        XCTAssertEqual(owner.snapshot.selected, .links)

        features.insert(.tabSwitcher)
        let choice = try suggestions("tab switcher")
        let effects = try XCTUnwrap(perform(.submit(choice, index: nil)))
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail("Missing switcher heading") }
        XCTAssertEqual(heading.section, .general)
        XCTAssertEqual(heading.title, "Tab switcher")
        XCTAssertTrue(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: false))
        features.remove(.tabSwitcher)
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertTrue(owner.refresh(window: owner.snapshot.scope.window, host: host))
        features.insert(.tabSwitcher)
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: true))
    }

    func testStaticMatchesTokenOrderLabelsAndPrefixes() throws {
        XCTAssertNil(
            search.suggest(" \t ", from: owner.snapshot.scope, current: host, features: features, admitted: true))
        XCTAssertEqual(
            try suggestions("\t TRACkers   PrIvAcY ").rows.map(\.label),
            [
                "Aven Armour  ·  Privacy", "Site exceptions  ·  Privacy",
            ])
        XCTAssertEqual(try suggestions("search").rows.map(\.heading), ["Search", "Command bar search providers"])
        XCTAssertEqual(
            try suggestions("profiles").rows.map(\.label),
            [
                "Profiles", "Search  ·  Profiles", "Command bar search providers  ·  Profiles",
                "Downloads  ·  Profiles", "Website Profiles  ·  Links",
            ])
        XCTAssertEqual(try suggestions("App Icon").rows.map(\.section), [.icon])
        XCTAssertEqual(try suggestions("css").rows.map(\.heading), ["Web transparency"])
        features = [.updates, .downloads]
        XCTAssertEqual(try suggestions("download").rows.map(\.heading), ["Downloads", "Updates"])
        XCTAssertTrue(try suggestions("download\n").rows.isEmpty)
        features = [.browserImport, .workspaceExport]
        XCTAssertEqual(try suggestions("recovery").rows.map(\.heading), ["Workspace data"])
    }

    func testArmourAliasesRevealOnlyTheAvailablePrivacyHeading() throws {
        for query in ["Aven Armour", "armor", "content blocking", "site protection", "block ads"] {
            features = [.blocking]
            let results = try suggestions(query)
            XCTAssertEqual(results.rows.map(\.label), ["Aven Armour  ·  Privacy"])
            features = []
            XCTAssertNil(perform(.submit(results, index: nil)))
            XCTAssertTrue(try suggestions(query).rows.isEmpty)
        }
    }

    func testEmptyResultsAndEscape() throws {
        let empty = try suggestions("zzz")
        XCTAssertEqual(empty.emptyLabel, "No matching settings")
        XCTAssertNil(perform(.submit(empty, index: nil)))
        XCTAssertEqual(owner.snapshot.selected, .general)
        XCTAssertNil(owner.backTarget)
        XCTAssertNil(perform(.dismiss(listOpen: false, focused: false, hasText: true)))
        XCTAssertNil(perform(.dismiss(listOpen: false, focused: true, hasText: false)))
        XCTAssertEqual(perform(.dismiss(listOpen: true, focused: false, hasText: false)), [.clearSearch])
        let choices = try suggestions("profiles")
        XCTAssertEqual(perform(.dismiss(listOpen: false, focused: true, hasText: true)), [.clearSearch])
        XCTAssertNil(perform(.submit(choices, index: nil)))
    }

    func testEnterAndChosenHeadingRevalidateLayout() throws {
        let choices = try suggestions("trackers")
        XCTAssertNil(perform(.submit(choices, index: -1)))
        XCTAssertNil(perform(.submit(choices, index: choices.rows.count)))
        let effects = try XCTUnwrap(perform(.submit(choices, index: 1)))
        XCTAssertEqual(Array(effects.prefix(3)), [.clearSearch, .focusSection(.privacy), .scrollToTop])
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail() }
        XCTAssertEqual(heading.title, "Site exceptions")
        XCTAssertTrue(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertFalse(search.canReveal(heading, current: host, features: [], admitted: true))
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: false))
        let first = try suggestions("download")
        _ = perform(.submit(first, index: nil))
        XCTAssertEqual(owner.snapshot.selected, .profiles)
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertNil(perform(.submit(first, index: nil)))
    }

    func testStaleAndDeniedChoices() throws {
        let original = try suggestions("trackers")
        let replacement = try suggestions("trackers")
        XCTAssertNil(perform(.submit(original, index: nil)))
        XCTAssertNil(perform(.submit(replacement, index: nil), admitted: false))
        XCTAssertNil(perform(.submit(replacement, index: nil)))
        let updated = try suggestions("trackers")
        features.remove(.blocking)
        XCTAssertNil(perform(.submit(updated, index: nil)))
        features.insert(.blocking)
        XCTAssertNil(perform(.submit(updated, index: nil)))
        let last = try suggestions("trackers")
        XCTAssertTrue(owner.refresh(window: owner.snapshot.scope.window, host: host))
        XCTAssertNil(perform(.submit(last, index: nil)))
        let peer = Navigation(window: owner.snapshot.scope.window, host: host)
        let peerList = try XCTUnwrap(
            Search(peer).suggest(
                "trackers", from: peer.snapshot.scope, current: host, features: features, admitted: true))
        XCTAssertNil(perform(.submit(peerList, index: nil)))
        XCTAssertEqual(owner.snapshot.selected, .general)
    }

    func testDetailBackBeforeHistoryAndSameSectionVisits() throws {
        XCTAssertNil(perform(.back))
        perform(.visit(.privacy))
        perform(.visit(.general))
        perform(.visit(.general))
        XCTAssertTrue(owner.perform(.openSiteTransparency, from: owner.snapshot.scope, current: host, admitted: true))
        XCTAssertEqual(owner.backTarget, .siteTransparencyLauncher)
        XCTAssertNil(perform(.back, admitted: false))
        XCTAssertEqual(perform(.back), [.clearSearch, .scrollToTop, .focusSiteTransparencyLauncher])
        XCTAssertEqual(owner.backTarget, .section(.privacy))
        XCTAssertEqual(perform(.back), [.clearSearch, .focusSection(.privacy), .scrollToTop])
        XCTAssertEqual(perform(.back), [.clearSearch, .focusSection(.general), .scrollToTop])
        XCTAssertNil(owner.backTarget)
        XCTAssertTrue(owner.perform(.openSiteTransparency, from: owner.snapshot.scope, current: host, admitted: true))
        let web = try suggestions("css")
        let effects = try XCTUnwrap(perform(.submit(web, index: nil)))
        XCTAssertEqual(
            Array(effects.prefix(5)),
            [.clearSearch, .scrollToTop, .focusSiteTransparencyLauncher, .focusSection(.general), .scrollToTop])
        XCTAssertEqual(owner.snapshot.pane, .section(.general))
        XCTAssertNil(owner.backTarget)
    }

    func testSidebarHistoryIsBoundedAndNeverPushesOnReturn() {
        for i in 0..<66 {
            XCTAssertTrue(
                owner.perform(
                    .select(i.isMultiple(of: 2) ? .links : .advanced), from: owner.snapshot.scope, current: host,
                    admitted: true))
        }
        for i in 0..<64 {
            XCTAssertNotNil(perform(.back))
            XCTAssertEqual(owner.snapshot.selected, i.isMultiple(of: 2) ? .links : .advanced)
        }
        XCTAssertNil(perform(.back))
        XCTAssertNil(owner.backTarget)
    }

    func testOpaqueAccountNameAndUnavailableHistory() throws {
        let mac = Navigation.Host.macOS(
            account: .entitled, accountTitle: "Synthetic provider", profileAccessible: true, browserSource: true)
        let nav = Navigation(window: UUID(), host: mac)
        let local = Search(nav)
        let results = try XCTUnwrap(
            local.suggest("synthetic", from: nav.snapshot.scope, current: mac, features: [], admitted: true))
        XCTAssertTrue(results.rows.isEmpty)
        let account = try XCTUnwrap(
            local.suggest("account", from: nav.snapshot.scope, current: mac, features: [], admitted: true))
        XCTAssertEqual(account.rows.map(\.label), ["Account"])
        XCTAssertNotNil(
            local.perform(
                .submit(account, index: nil), from: nav.snapshot.scope, current: mac, features: [], admitted: true))
        XCTAssertTrue(nav.perform(.select(.general), from: nav.snapshot.scope, current: mac, admitted: true))
        XCTAssertTrue(nav.perform(.select(.links), from: nav.snapshot.scope, current: mac, admitted: true))
        let missing = Navigation.Host.macOS(
            account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
        XCTAssertTrue(nav.refresh(window: nav.snapshot.scope.window, host: missing))
        XCTAssertEqual(nav.backTarget, .section(.general))
        XCTAssertTrue(nav.perform(.back, from: nav.snapshot.scope, current: missing, admitted: true))
        XCTAssertEqual(nav.snapshot.selected, .general)
        XCTAssertNil(nav.backTarget)
    }

    func testWindowsWhitespaceAndUnexpandedCase() throws {
        XCTAssertEqual(try suggestions("  linKs\t").rows.first?.section, .links)
        XCTAssertTrue(try suggestions("linKs").rows.isEmpty)
        XCTAssertTrue(try suggestions("links\u{00a0}").rows.isEmpty)
        XCTAssertEqual(try suggestions("exceptions\t\tallow").rows.map(\.heading), ["Site exceptions"])
    }

    func testRefreshDropsRemovedDetailAndPendingHeading() throws {
        perform(.visit(.links))
        perform(.visit(.general))
        let web = try suggestions("css")
        guard case .revealAfterLayout(let heading) = perform(.submit(web, index: nil))?.last else { return XCTFail() }
        XCTAssertTrue(owner.refresh(window: owner.snapshot.scope.window, host: host))
        XCTAssertFalse(search.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertTrue(owner.perform(.openSiteTransparency, from: owner.snapshot.scope, current: host, admitted: true))
        let missing = Navigation.Host.windows(siteTransparency: false)
        XCTAssertNil(
            search.perform(.back, from: owner.snapshot.scope, current: missing, features: features, admitted: true))
        XCTAssertEqual(owner.snapshot.pane, .section(.general))
        XCTAssertEqual(owner.backTarget, .section(.links))
        XCTAssertTrue(owner.perform(.back, from: owner.snapshot.scope, current: missing, admitted: true))
        XCTAssertEqual(owner.snapshot.selected, .links)
        XCTAssertTrue(
            try XCTUnwrap(
                search.suggest("css", from: owner.snapshot.scope, current: missing, features: features, admitted: true)
            ).rows.isEmpty)
    }
}
