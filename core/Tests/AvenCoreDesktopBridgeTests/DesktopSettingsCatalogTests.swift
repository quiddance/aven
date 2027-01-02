import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSettingsCatalogTests: XCTestCase {
    private typealias Search = DesktopSettingsSearch
    private typealias Navigation = DesktopSettingsNavigation
    private let mac = Navigation.Host.macOS(
        account: .entitled, accountTitle: "Synthetic provider name", profileAccessible: true, browserSource: true)
    private lazy var owner = Navigation(window: UUID(), host: mac)
    private lazy var search = Search(owner)

    private func rows(_ query: String, _ features: Set<Search.Feature> = []) throws -> [Search.Suggestion] {
        let results = search.suggest(
            query, from: owner.snapshot.scope, current: mac, features: features, admitted: true)
        return try XCTUnwrap(results).rows
    }

    func testNativeHeadingsAndTokenOrder() throws {
        XCTAssertEqual(try rows("switcher GENERAL tab").map(\.label), ["Tab switcher  ·  General"])
        XCTAssertEqual(try rows("routing").map(\.label), ["Link routing  ·  Links"])
        XCTAssertEqual(try rows("downloads", [.macProfiles]).map(\.label), ["Tabs and downloads  ·  Profiles"])
        XCTAssertEqual(try rows("feedback").map(\.label), ["Feedback  ·  Advanced"])
        XCTAssertEqual(try rows("dock icon").map(\.label), ["Dock Icon"])
        XCTAssertEqual(try rows("account").map(\.label), ["Account"])
        XCTAssertEqual(try rows("essentials").map(\.label), ["Dynamic Essentials"])
        XCTAssertTrue(try rows("synthetic").isEmpty)
        XCTAssertTrue(try rows("app icon").isEmpty)
    }

    func testFeatureBoundHeadings() throws {
        let optional: Set<Search.Feature> = [.macMultipleProfiles, .macSavedDetails, .macStreaming]
        for title in ["Saved details", "Streaming playback", "Browsing data", "Command bar", "Form autofill"] {
            XCTAssertTrue(try rows(title, optional).isEmpty)
        }
        let accessible: Set<Search.Feature> = [.macProfiles, .macAutofill]
        XCTAssertEqual(try rows("autofill", accessible).compactMap(\.heading), ["Passwords", "Form autofill"])
        XCTAssertEqual(
            try rows("autofill", accessible.union(optional)).compactMap(\.heading),
            ["Profile", "Saved details", "Passwords", "Form autofill"])
        XCTAssertEqual(
            try rows("profiles", accessible.union(optional)).compactMap(\.heading),
            ["Search", "Command bar search providers", "Streaming playback", "Tabs and downloads", "Browsing data"])
        XCTAssertEqual(try rows("privacy").compactMap(\.heading), ["Space VPN"])
        XCTAssertEqual(
            try rows("privacy", [.blocking]).compactMap(\.heading),
            ["Space VPN", "Aven Armour", "Site exceptions"])
        XCTAssertEqual(
            try rows("privacy", [.macDiagnostics, .macSiteProtection]).compactMap(\.heading),
            ["Space VPN", "Diagnostics", "Aven Armour"])
        XCTAssertEqual(
            try rows("privacy", [.macSiteExceptions]).compactMap(\.heading), ["Space VPN", "Site exceptions"])
    }

    func testArmourAliasesRequireItsVisibleHeading() throws {
        for query in ["AVEN armour", "armor", "protection site", "content blocking"] {
            for flag in [Search.Feature.macSiteProtection, .blocking] {
                XCTAssertEqual(try rows(query, [flag]).map(\.label), ["Aven Armour  ·  Privacy"])
            }
            XCTAssertTrue(try rows(query).isEmpty)
            XCTAssertTrue(try rows(query, [.macSiteExceptions]).isEmpty)
        }
    }

    func testSpaceBoundGroups() throws {
        XCTAssertTrue(try rows("profile updates").isEmpty)
        XCTAssertEqual(try rows("profile updates", [.macLiveFolderUpdates]).map(\.section), [.liveFolders])
        XCTAssertTrue(try rows("services", [.macServices]).isEmpty)
        XCTAssertEqual(try rows("essentials", [.macPreviews]).compactMap(\.heading), ["Previews"])
        XCTAssertEqual(
            try rows("essentials", [.macPreviews, .macServices]).compactMap(\.heading), ["Previews", "Services"])
    }

    func testWindowAccessAndMissingSource() throws {
        let missing = Navigation.Host.macOS(
            account: .excluded, accountTitle: "Hidden", profileAccessible: true, browserSource: false)
        let locked = Navigation.Host.macOS(
            account: .entitled, accountTitle: nil, profileAccessible: false, browserSource: true)
        let pending = try XCTUnwrap(
            search.suggest("essentials", from: owner.snapshot.scope, current: mac, features: [], admitted: true))
        XCTAssertTrue(owner.refresh(window: owner.snapshot.scope.window, host: missing))
        XCTAssertNil(
            search.perform(
                .submit(pending, index: nil), from: owner.snapshot.scope,
                current: missing, features: [], admitted: true))
        for query in ["essentials", "account", "previews", "services"] {
            let absent = search.suggest(
                query, from: owner.snapshot.scope, current: missing, features: [.macPreviews, .macServices],
                admitted: true)
            XCTAssertEqual(absent?.rows, [])
        }
        XCTAssertTrue(owner.refresh(window: owner.snapshot.scope.window, host: locked))
        XCTAssertNil(
            search.suggest("general", from: owner.snapshot.scope, current: locked, features: [], admitted: true))
    }

    func testChoiceRequiresCurrentFeatureAndRevealsRealHeading() throws {
        let scope = owner.snapshot.scope
        let results = try XCTUnwrap(
            search.suggest("browsing data", from: scope, current: mac, features: [.macProfiles], admitted: true))
        XCTAssertNil(
            search.perform(.submit(results, index: nil), from: scope, current: mac, features: [], admitted: true))
        let fresh = try XCTUnwrap(
            search.suggest("browsing data", from: scope, current: mac, features: [.macProfiles], admitted: true))
        let effects = search.perform(
            .submit(fresh, index: nil), from: scope, current: mac, features: [.macProfiles], admitted: true)
        guard case .revealAfterLayout(let heading) = effects?.last else { return XCTFail("Missing reveal") }
        XCTAssertEqual(heading.section, .profiles)
        XCTAssertEqual(heading.title, "Browsing data")
        XCTAssertTrue(search.canReveal(heading, current: mac, features: [.macProfiles], admitted: true))
        XCTAssertFalse(search.canReveal(heading, current: mac, features: [], admitted: true))
    }

    func testWindowsOnlyTargetsStayWindowsOnly() throws {
        let windows = Navigation.Host.windows(siteTransparency: true)
        let navigation = Navigation(window: UUID(), host: windows)
        let local = Search(navigation)
        let flags: Set<Search.Feature> = [.hover, .traffic, .websites, .downloads, .macProfiles, .macAutofill]
        for title in ["Hover previews", "Traffic Control", "Website Profiles"] {
            XCTAssertTrue(try rows(title, flags).isEmpty)
        }
        func headings(_ query: String) throws -> [String] {
            let results = local.suggest(
                query, from: navigation.snapshot.scope, current: windows, features: flags, admitted: true)
            return try XCTUnwrap(results).rows.compactMap(\.heading)
        }
        XCTAssertEqual(try headings("links"), ["Hover previews", "Traffic Control", "Website Profiles"])
        XCTAssertEqual(try headings("downloads"), ["Downloads"])
        XCTAssertTrue(try headings("switcher").isEmpty)
    }
}
