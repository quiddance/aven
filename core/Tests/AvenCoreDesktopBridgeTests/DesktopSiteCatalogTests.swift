import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSiteCatalogTests: XCTestCase {
    private typealias Catalog = DesktopSiteCatalog
    private typealias Navigation = DesktopSettingsNavigation

    private struct Frame: Decodable {
        struct Row: Decodable {
            let id: UUID
            let host, badge: String
        }
        let version, count: Int
        let session: UUID
        let revision: UInt64
        let platform: String
        let current: Bool
        let selected: UUID?
        let rows: [Row]

        func action(_ suffix: String) -> Data {
            Data("1|\(session.uuidString)|\(revision)|\(suffix)".utf8)
        }
    }

    private func fixture(windows: Bool = false) throws -> (Navigation, Catalog, Catalog.Live) {
        let host: Navigation.Host =
            windows
            ? .windows(siteTransparency: true)
            : .macOS(account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
        let navigation = Navigation(window: UUID(), host: host)
        XCTAssertTrue(
            navigation.perform(.openSiteTransparency, from: navigation.snapshot.scope, current: host, admitted: true))
        let path = try XCTUnwrap(SiteElementPath("body>aside:nth-child(2):nth-last-child(1)"))
        var css = SiteTransparencyRule(host: "a.invalid", css: "private-style")
        css.hiddenElements = [path]
        var hidden = SiteTransparencyRule(host: "b.invalid", enabled: false)
        hidden.hiddenElements = [path]
        var prefs = BrowserPreferences()
        prefs.transparentWebContent = true
        prefs.siteTransparencyRules = [
            hidden, css, SiteTransparencyRule(host: "c.invalid"),
            SiteTransparencyRule(host: "d.invalid", enabled: false),
        ]
        let live = Catalog.Live(
            scope: navigation.snapshot.scope, current: host, admitted: true,
            source: UUID(), revision: 1, generation: 0, query: "",
            page: URL(string: "https://www.current.invalid/private-path"), preferences: prefs,
            catalog: SiteStyleCatalog(styles: ["a.invalid": "private-bundle"], cleanup: ["e.invalid": []]))
        return (navigation, Catalog(navigation: navigation, source: live.source), live)
    }

    private func show(_ catalog: Catalog, _ live: Catalog.Live) throws -> Frame {
        guard case .frame(let data) = catalog.refresh(live) else {
            XCTFail("Expected a catalog frame")
            throw WorkspaceStatus.invalid
        }
        let body = String(decoding: data, as: UTF8.self)
        for secret in ["private", "current.invalid", "nth-child", live.source.uuidString, live.scope.window.uuidString]
        {
            XCTAssertFalse(body.contains(secret))
        }
        let frame = try JSONDecoder().decode(Frame.self, from: data)
        XCTAssertEqual(frame.session, catalog.session)
        XCTAssertEqual(frame.revision, catalog.revision)
        XCTAssertEqual(frame.version, 1)
        XCTAssertEqual(frame.count, 2)
        return frame
    }

    func testMacBadgePriorityAndScopedRequests() throws {
        let (_, catalog, initial) = try fixture()
        var live = initial
        let frame = try show(catalog, live)
        XCTAssertEqual(frame.platform, "mac")
        XCTAssertTrue(frame.current)
        XCTAssertNil(frame.selected)
        XCTAssertEqual(frame.rows.map(\.host), ["a.invalid", "b.invalid", "c.invalid", "d.invalid", "e.invalid"])
        XCTAssertEqual(frame.rows.map(\.badge), ["css", "hidden", "custom", "off", "none"])
        let row = try XCTUnwrap(frame.rows.first)
        let edit = frame.action("edit|\(row.id.uuidString)")
        XCTAssertEqual(catalog.resolve(edit, live: live), .edit(row.host))
        XCTAssertNil(catalog.resolve(edit, live: live))
        let select = try show(catalog, live).action("select|\(row.id.uuidString)")
        XCTAssertNil(catalog.resolve(select, live: live))
        XCTAssertEqual(
            catalog.resolve(try show(catalog, live).action("current"), live: live), .current("current.invalid"))
        live.revision += 1
        live.page = URL(string: "file:///tmp/test")
        let unavailable = try show(catalog, live)
        XCTAssertFalse(unavailable.current)
        XCTAssertNil(catalog.resolve(unavailable.action("current"), live: live))
        live.generation = 1
        live.query = "No match"
        let empty = try show(catalog, live)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertEqual(catalog.resolve(empty.action("add"), live: live), .add)
    }

    func testWindowsSelectionSurvivesFilteringOnlyWhileVisible() throws {
        let (_, catalog, initial) = try fixture(windows: true)
        var live = initial
        let frame = try show(catalog, live)
        XCTAssertEqual(frame.platform, "windows")
        XCTAssertEqual(frame.rows.map(\.badge), ["custom", "off", "custom", "off", "none"])
        let row = try XCTUnwrap(frame.rows.first)
        let id = row.id.uuidString
        XCTAssertNil(catalog.resolve(frame.action("edit|\(id)"), live: live))
        XCTAssertEqual(catalog.resolve(try show(catalog, live).action("select|\(id)"), live: live), .select(row.host))
        live.query = "A.INV"
        live.generation = 1
        let filtered = try show(catalog, live)
        XCTAssertEqual(filtered.rows.map(\.id), [row.id])
        XCTAssertEqual(filtered.selected, row.id)
        XCTAssertEqual(catalog.refresh(initial), .ignored)
        XCTAssertNil(catalog.resolve(frame.action("add"), live: initial))
        XCTAssertEqual(catalog.resolve(filtered.action("edit|\(id)"), live: live), .edit(row.host))
        live.generation = 2
        live.query = "b."
        let other = try show(catalog, live)
        XCTAssertNil(other.selected)
        XCTAssertNil(catalog.resolve(other.action("select|\(id)"), live: live))
        live.generation = 3
        live.query = ""
        let restored = try show(catalog, live)
        XCTAssertNil(restored.selected)
        XCTAssertEqual(restored.rows.first?.id, row.id)
    }

    func testFreshFactsAndDetailAdmission() throws {
        let changes: [(inout Catalog.Live) -> Void] = [
            { $0.source = UUID() }, { $0.revision += 1 }, { $0.generation += 1 }, { $0.query = "invalid" },
            { $0.page = URL(string: "https://www.current.invalid/different") }, { $0.admitted = false },
            { $0.preferences.transparentWebContent.toggle() },
            { $0.preferences.siteTransparencyRules[1].css = "other" },
            { $0.catalog = SiteStyleCatalog(styles: ["a.invalid": "other"], cleanup: ["e.invalid": []]) },
            { $0.current = .windows(siteTransparency: false) }, { $0.scope = .init(window: $0.scope.window) },
        ]
        for change in changes {
            let (_, catalog, initial) = try fixture(windows: true)
            let bytes = try show(catalog, initial).action("add")
            var stale = initial
            change(&stale)
            XCTAssertNil(catalog.resolve(bytes, live: stale))
            XCTAssertNil(catalog.resolve(bytes, live: initial))
        }
        let (navigation, catalog, live) = try fixture()
        let bytes = try show(catalog, live).action("current")
        XCTAssertTrue(navigation.perform(.backToGeneral, from: live.scope, current: live.current, admitted: true))
        XCTAssertNil(catalog.resolve(bytes, live: live))
        XCTAssertEqual(catalog.refresh(live), .denied)
    }

    func testOlderInvalidFactsCannotMutateNavigationOrRevokeRows() throws {
        let (navigation, catalog, initial) = try fixture(windows: true)
        var live = initial
        live.generation += 1
        live.revision += 1
        live.query = "a."
        _ = try show(catalog, initial)
        let frame = try show(catalog, live)
        for olderGeneration in [true, false] {
            var stale = live
            if olderGeneration { stale.generation -= 1 } else { stale.revision -= 1 }
            stale.admitted = false
            stale.current = .windows(siteTransparency: false)
            stale.query = "\0"
            XCTAssertEqual(catalog.refresh(stale), .ignored)
            XCTAssertEqual(navigation.snapshot.scope, live.scope)
            XCTAssertEqual(navigation.snapshot.pane, .siteTransparency)
            XCTAssertEqual(catalog.revision, frame.revision)
        }
        let row = try XCTUnwrap(frame.rows.first)
        XCTAssertEqual(catalog.resolve(frame.action("select|\(row.id.uuidString)"), live: live), .select(row.host))
    }

    func testBoundSourceAndConflictingSourceRevision() throws {
        let (_, catalog, initial) = try fixture()
        var foreign = initial
        foreign.source = UUID()
        XCTAssertEqual(catalog.refresh(foreign), .denied)
        XCTAssertEqual(catalog.revision, 0)
        let changes: [(inout Catalog.Live) -> Void] = [
            { $0.page = nil }, { $0.preferences.siteTransparencyRules[1].css = "changed" },
            { $0.catalog = SiteStyleCatalog(styles: ["a.invalid": "changed"], cleanup: ["e.invalid": []]) },
        ]
        for change in changes {
            let (_, owner, live) = try fixture()
            let action = try show(owner, live).action("add")
            var conflict = live
            conflict.generation += 1
            change(&conflict)
            XCTAssertEqual(owner.refresh(conflict), .denied)
            XCTAssertNil(owner.resolve(action, live: live))
        }
    }

    func testRepeatedWWWRetainsTheStoredHost() throws {
        let (_, catalog, initial) = try fixture()
        var live = initial
        let host = try XCTUnwrap(SiteTransparencyRule.normalizedHost("https://www.www.example.invalid/path"))
        XCTAssertEqual(host, "www.example.invalid")
        live.preferences.siteTransparencyRules.append(SiteTransparencyRule(host: host))
        let frame = try show(catalog, live)
        let row = try XCTUnwrap(frame.rows.first { $0.host == host })
        XCTAssertEqual(catalog.resolve(frame.action("edit|\(row.id.uuidString)"), live: live), .edit(host))
    }

    func testFirstFrameRequiresEmptyGenerationZero() throws {
        for (generation, query) in [(UInt64(0), "a"), (1, "")] {
            let (_, catalog, initial) = try fixture(windows: true)
            var live = initial
            live.generation = generation
            live.query = query
            XCTAssertEqual(catalog.refresh(live), .denied)
            XCTAssertEqual(catalog.revision, 0)
            XCTAssertEqual(catalog.refresh(initial), .denied)
        }
    }

    func testOversizedCurrentActionConsumesBeforeAdmissionAndLengthChecks() throws {
        for admitted in [true, false] {
            let (_, catalog, live) = try fixture(windows: true)
            let frame = try show(catalog, live)
            let row = try XCTUnwrap(frame.rows.first)
            let valid = frame.action("select|\(row.id.uuidString)")
            var changed = live
            changed.admitted = admitted
            XCTAssertNil(catalog.resolve(valid + Data("x".utf8), live: changed))
            XCTAssertNil(catalog.resolve(valid, live: live))
            if !admitted { XCTAssertEqual(catalog.refresh(live), .denied) }
        }
    }

    func testExactBytesAndRetirement() throws {
        let (_, catalog, live) = try fixture()
        let (_, peer, other) = try fixture()
        let foreign = try show(peer, other).action("add")
        let frame = try show(catalog, live)
        XCTAssertNil(catalog.resolve(foreign, live: live))
        XCTAssertNil(catalog.resolve(frame.action("add") + Data([0]), live: live))
        let edit = try show(catalog, live).action("edit|a.invalid")
        XCTAssertNil(catalog.resolve(edit, live: live))
        var changed = live
        changed.query = "a"
        XCTAssertEqual(catalog.refresh(changed), .denied)
        XCTAssertEqual(catalog.refresh(live), .denied)
        peer.retire()
        XCTAssertNil(peer.resolve(foreign, live: other))
        XCTAssertEqual(peer.refresh(other), .denied)
    }
}
