import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProviderRemovalTests: XCTestCase {
    private typealias Pane = DesktopProfilePane
    private typealias Removal = DesktopProviderRemoval
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let workspace = Workspace()
    private let generation = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private var selected: Pane.Body.Selection { .init(profile: workspace.profiles[0].id, generation: generation) }
    private var target: Pane.Body.Target { .init(selection: selected, engineRevision: 7) }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func facts(
        _ scope: Navigation.Scope, _ rows: [SearchProvider], generation: UUID? = nil, engine: UInt64 = 7,
        revision: UInt64 = 1, store: UUID? = nil, accessible: Bool = true, grant: Bool = true, enabled: Bool = true
    ) -> Pane.Availability {
        let selection = Pane.Body.Selection(profile: selected.profile, generation: generation ?? selected.generation)
        var sample = workspace
        XCTAssertTrue(sample.updateProfilePreferences(selection.profile) { $0.searchProviders = rows })
        return .init(
            body: .macOS(
                .init(
                    scope: scope, source: store ?? source, revision: revision, workspace: sample,
                    profile: selection.profile, accessible: accessible),
                selection: selection,
                engine: .init(
                    selection: selection, revision: engine, ask: true, folder: nil,
                    pages: false, customProviders: enabled)),
            accessible: grant ? [selection.profile] : [])
    }

    private func stage(
        _ pane: Pane, _ scope: Navigation.Scope, _ host: Navigation.Host, _ state: Pane.Availability,
        _ provider: SearchProvider
    ) throws -> Removal {
        XCTAssertNotNil(pane.present(from: scope, current: host, admitted: true, availability: state))
        XCTAssertNil(pane.providerRemoval)
        let menu = Data("1|\(window.uuidString)|\(pane.session.uuidString)|\(pane.revision)|removeProvider|0".utf8)
        XCTAssertEqual(
            pane.resolve(menu, current: host, admitted: true, availability: state),
            .body(.confirmRemoveProvider(target, provider.id)))
        XCTAssertNil(pane.resolve(menu, current: host, admitted: true, availability: state))
        return try XCTUnwrap(pane.providerRemoval)
    }

    private func event(_ dialog: Removal, _ suffix: String) -> Data {
        Data("1|\(dialog.session.uuidString)|\(suffix)".utf8)
    }

    func testExactOneShotFrameAndResponses() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, macSource: source)
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/%s"))
        let other = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://other.test/%s"))
        let state = facts(scope, [provider, other])
        let actions: [(String, Removal.Effect?)] = [
            ("confirm", .remove(target, provider.id)), ("cancel", .cancel),
            ("confirm|1", nil), ("confirm\n", nil), ("confirm\0", nil), ("cancel|confirm", nil),
        ]
        for (suffix, expected) in actions {
            let dialog = try stage(pane, scope, mac, state, provider)
            let data = try XCTUnwrap(dialog.present(current: mac, admitted: true, availability: state))
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                [
                    "version": 1, "session": dialog.session.uuidString, "style": "mac", "name": "Docs",
                ])
            func resolve(_ bytes: Data) -> Removal.Effect? {
                dialog.resolve(bytes, current: mac, admitted: true, availability: state)
            }
            XCTAssertNil(resolve(Data("1|\(UUID().uuidString)|confirm".utf8)))
            XCTAssertEqual(resolve(event(dialog, suffix)), expected)
            XCTAssertNil(resolve(event(dialog, "confirm")))
            XCTAssertNil(resolve(event(dialog, "cancel")))
            XCTAssertNil(dialog.present(current: mac, admitted: true, availability: state))
        }
    }

    func testMenuIdentityAndExactTemplateSurviveNeitherReplacementNorReordering() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, macSource: source)
        let original = try XCTUnwrap(SearchProvider(name: "Café", queryURL: "https://one.test/%s"))
        let same = try XCTUnwrap(SearchProvider(name: original.name, queryURL: original.queryURL))
        let renamed = try XCTUnwrap(SearchProvider(id: original.id, name: "Cafe\u{301}", queryURL: original.queryURL))
        let edited = try XCTUnwrap(
            SearchProvider(id: original.id, name: original.name, queryURL: "https://two.test/%s"))
        let rows = [original, same]
        let state = facts(scope, rows)
        for stale in [
            facts(scope, [same, original]), facts(scope, [same]), facts(scope, [renamed, same]),
            facts(scope, [edited, same]), facts(scope, [original, original]), facts(scope, []),
            facts(scope, rows, generation: UUID()), facts(scope, rows, revision: 2), facts(scope, rows, engine: 8),
            facts(scope, rows, store: UUID()), facts(scope, rows, accessible: false),
            facts(scope, rows, grant: false), facts(scope, rows, enabled: false),
        ] {
            let pending = try stage(pane, scope, mac, state, original)
            XCTAssertNil(pending.present(current: mac, admitted: true, availability: stale))
            XCTAssertNil(pending.present(current: mac, admitted: true, availability: state))
            let shown = try stage(pane, scope, mac, state, original)
            XCTAssertNotNil(shown.present(current: mac, admitted: true, availability: state))
            let confirm = event(shown, "confirm")
            XCTAssertNil(shown.resolve(confirm, current: mac, admitted: true, availability: stale))
            XCTAssertNil(shown.resolve(confirm, current: mac, admitted: true, availability: state))
        }
    }

    func testDismissalRepublishAndLateDenialInvalidatePendingOrOpenRequest() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, macSource: source)
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/%s"))
        let state = facts(scope, [provider])
        for shown in [false, true] {
            for step in 0...2 {
                let dialog = try stage(pane, scope, mac, state, provider)
                if shown { XCTAssertNotNil(dialog.present(current: mac, admitted: true, availability: state)) }
                switch step {
                case 0: pane.retire()
                case 1: XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: state))
                default: XCTAssertFalse(pane.isCurrent(current: mac, admitted: false, availability: state))
                }
                XCTAssertNil(
                    dialog.resolve(event(dialog, "confirm"), current: mac, admitted: true, availability: state))
                XCTAssertNil(dialog.present(current: mac, admitted: true, availability: state))
            }
        }
    }

    func testWindowsChecksLiveGrantAndNeverWrites() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/%s"))
        var sample = workspace
        XCTAssertTrue(sample.updateProfilePreferences(selected.profile) { $0.searchProviders = [provider] })
        try JSONEncoder().encode(sample).write(to: file)
        let bytes = try Data(contentsOf: file)
        var owner: DesktopWorkspace? = try DesktopWorkspace(path: file.path)
        let navigation = navigation(windows)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, owner: try XCTUnwrap(owner))
        let state = Pane.Availability(
            body: .windows(
                selection: selected,
                engine: .init(
                    selection: selected, revision: 7, ask: nil, folder: nil, pages: false, customProviders: true)),
            accessible: [])
        func open() throws -> Removal {
            let dialog = try stage(pane, scope, windows, state, provider)
            let data = try XCTUnwrap(dialog.present(current: windows, admitted: true, availability: state))
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                [
                    "version": 1, "session": dialog.session.uuidString, "style": "windows", "name": "Docs",
                ])
            return dialog
        }
        func confirm(_ dialog: Removal) -> Removal.Effect? {
            dialog.resolve(event(dialog, "confirm"), current: windows, admitted: true, availability: state)
        }
        XCTAssertEqual(confirm(try open()), .remove(target, provider.id))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(owner?.rawSnapshot?.profiles[0].preferences?.searchProviders, [provider])
        let revoked = try open()
        owner?.protectedAccessChanged()
        XCTAssertNil(confirm(revoked))
        let closed = try open()
        owner = nil
        XCTAssertNil(confirm(closed))
    }
}
