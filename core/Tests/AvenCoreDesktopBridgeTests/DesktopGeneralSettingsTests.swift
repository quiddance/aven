import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopGeneralSettingsTests: XCTestCase {
    private typealias General = DesktopGeneralSettings
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)

    private func facts(_ scope: Navigation.Scope, source id: UUID? = nil, warn: Bool = true) -> General.Facts {
        .macOS(
            scope: scope, source: id ?? source, revision: 7, restore: true, warn: warn,
            position: .left, fullURL: false, switcher: .init())
    }

    private func event(_ session: UUID, _ revision: UInt64, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(session.uuidString)|\(revision)|\(suffix)".utf8)
    }

    func testSetupPageBodyAndNavigationShareOneUseAndRevision() throws {
        typealias Setup = DesktopSetupBlocking
        typealias Page = DesktopSetupPage
        for style in [Setup.Style.mac, .windows] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: [source])
            let mac = style == .mac
            let cases: [(Page.Page, Setup.Page, String, Page.Proposal, Page.Observation?)] = [
                (
                    .blocking, mac ? .mac(.blocking) : .windows(.blocking, available: true),
                    "setupAds|0", .blocking(.ads(false)), nil
                ),
                (
                    .defaultBrowser, mac ? .mac(.defaultBrowser) : .windows(.defaultBrowser, available: true),
                    "setupDefault|open", .defaultBrowser(mac ? .macMakeDefault : .windowsOpenDefaultApps),
                    mac ? .mac(isDefault: false, available: true) : .windows(.http)
                ),
                (
                    .search, mac ? .mac(.search) : .windows(.search, available: true),
                    "setupSearch|2", .search(.bing), nil
                ),
            ]
            for (kind, step, action, expected, observation) in cases {
                let page = Page(scope: scope, page: kind)
                var live = Setup.Source(scope: scope, revision: 1, admitted: true, page: step, draft: .init())
                live.draft.blockAds = true
                let original = live
                XCTAssertNotEqual(page.bodySession, page.navigationSession)
                func issue() throws -> (Data, Data) {
                    let frames = try XCTUnwrap(page.present(live, observation: observation))
                    for (data, session) in [
                        (frames.body, page.bodySession), (frames.navigation, page.navigationSession),
                    ] {
                        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                        XCTAssertEqual(object["session"] as? String, session.uuidString)
                        XCTAssertEqual(object["revision"] as? UInt64, page.revision)
                    }
                    return (
                        event(page.bodySession, page.revision, action),
                        event(page.navigationSession, page.revision, "setupNavigation|back")
                    )
                }
                func resolve(_ input: Data) -> Page.Proposal? {
                    page.resolve(input, current: live, observation: observation)
                }
                let (body, back) = try issue()
                XCTAssertEqual(page.revision, 1)
                XCTAssertEqual(resolve(body), expected)
                XCTAssertNil(resolve(back))
                XCTAssertNil(resolve(body))
                let (fresh, newer) = try issue()
                XCTAssertNil(resolve(body))
                XCTAssertNil(resolve(back))
                XCTAssertNil(resolve(event(UUID(), page.revision, action)))
                XCTAssertEqual(resolve(newer), .navigation(.back))
                XCTAssertNil(resolve(fresh))
                let (_, sibling) = try issue()
                XCTAssertNil(resolve(event(page.bodySession, page.revision, "unknown")))
                XCTAssertNil(resolve(sibling))
                let (old, _) = try issue()
                XCTAssertNil(resolve(event(page.navigationSession, page.revision, "unknown")))
                XCTAssertNil(resolve(old))
                XCTAssertEqual(live, original)
                let (retired, _) = try issue()
                page.retire()
                XCTAssertNil(resolve(retired))
                XCTAssertNil(page.present(live, observation: observation))
            }
        }
    }

    func testSetupPageRejectsStalePeersAndReissuesOnlyTheCurrentWindowsReport() throws {
        typealias Page = DesktopSetupPage
        let scope = DesktopSetupBlocking.Scope(window: window, opening: UUID(), style: .windows, profiles: [source])
        let page = Page(scope: scope, page: .defaultBrowser)
        let live = DesktopSetupBlocking.Source(
            scope: scope, revision: 1, admitted: true, page: .windows(.defaultBrowser, available: true), draft: .init())
        let status = Page.Observation.windows(.http)
        func body() -> Data { event(page.bodySession, page.revision, "setupDefault|open") }
        func next() -> Data { event(page.navigationSession, page.revision, "setupNavigation|next") }
        func report(_ revision: UInt64) -> Page.Frames? {
            page.report(
                .launchFailed, session: page.bodySession, revision: revision, current: live, observation: status)
        }
        var changed = live
        changed.draft.blockTrackers.toggle()
        var disabled = live
        disabled.page = .windows(.defaultBrowser, available: false)
        var newer = live
        newer.revision += 1
        var denied = live
        denied.admitted = false
        var replaced = live
        replaced.scope = .init(window: window, opening: UUID(), style: .windows, profiles: [source])
        var away = live
        away.page = .windows(.search, available: true)
        for stale in [changed, disabled, newer, denied, replaced, away] {
            XCTAssertNotNil(page.present(live, observation: status))
            XCTAssertNil(page.resolve(next(), current: stale, observation: status))
            XCTAssertNil(page.resolve(body(), current: live, observation: status))
            XCTAssertNotNil(page.present(live, observation: status))
            XCTAssertNil(page.resolve(body(), current: stale, observation: status))
            XCTAssertNil(page.resolve(next(), current: live, observation: status))
        }
        XCTAssertNotNil(page.present(live, observation: status))
        XCTAssertNil(page.resolve(body(), current: live, observation: .windows(.https)))
        XCTAssertNil(page.resolve(next(), current: live, observation: status))
        XCTAssertNil(page.present(away))
        XCTAssertNil(page.present(live))
        XCTAssertNotNil(page.present(live, observation: status))
        let previous = page.revision
        let oldNext = next()
        XCTAssertNil(report(previous))
        XCTAssertEqual(
            page.resolve(body(), current: live, observation: status), .defaultBrowser(.windowsOpenDefaultApps))
        XCTAssertNil(page.resolve(oldNext, current: live, observation: status))
        let frames = try XCTUnwrap(report(previous))
        for data in [frames.body, frames.navigation] {
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(frame["revision"] as? UInt64, previous + 1)
        }
        XCTAssertNil(report(previous))
        XCTAssertNil(page.resolve(oldNext, current: live, observation: status))
        XCTAssertEqual(
            page.resolve(body(), current: live, observation: status), .defaultBrowser(.windowsOpenDefaultApps))
        let retry = page.revision
        XCTAssertNotNil(page.present(live, observation: status))
        XCTAssertNil(report(retry))
        XCTAssertEqual(page.resolve(next(), current: live, observation: status), .navigation(.next))
        XCTAssertNil(report(page.revision))
    }

    func testSetupNavigationOnlyProposesTheDisplayedPageActions() throws {
        typealias Setup = DesktopSetupBlocking
        typealias Bar = DesktopSetupNavigation
        for style in [Setup.Style.mac, .windows] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: [source])
            let mac = style == .mac
            let blocking: Setup.Page = mac ? .mac(.blocking) : .windows(.blocking, available: false)
            let browser: Setup.Page = mac ? .mac(.defaultBrowser) : .windows(.defaultBrowser, available: true)
            let search: Setup.Page = mac ? .mac(.search) : .windows(.search, available: true)
            let active: Bar.Observation = mac ? .mac(isDefault: true, available: true) : .windows(.both)
            let inactive: Bar.Observation = mac ? .mac(isDefault: false, available: false) : .windows(.http)
            let pages: [(Setup.Page, String, Bar.Observation?, Bool)] = [
                (blocking, "blocking", nil, false), (browser, "defaultBrowser", active, true),
                (browser, "defaultBrowser", inactive, false), (search, "search", nil, false),
            ]
            for (page, name, observation, isDefault) in pages {
                let bar = Bar(scope: scope)
                let live = Setup.Source(scope: scope, revision: 1, admitted: true, page: page, draft: .init())
                let primary: Bar.Proposal = page == search ? .save : .next
                for proposal in [Bar.Proposal.back, .skip, primary] {
                    let bytes = try XCTUnwrap(bar.present(live, observation: observation))
                    let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
                    XCTAssertEqual(
                        frame,
                        [
                            "version": 1, "window": window.uuidString, "session": bar.session.uuidString,
                            "revision": bar.revision, "style": style.rawValue, "page": name, "isDefault": isDefault,
                        ] as NSDictionary)
                    let action = event(bar.session, bar.revision, "setupNavigation|\(proposal.rawValue)")
                    XCTAssertEqual(bar.resolve(action, current: live, observation: observation), proposal)
                    XCTAssertNil(bar.resolve(action, current: live, observation: observation))
                }
                for invalid in [
                    page == search ? "setupNavigation|next" : "setupNavigation|save",
                    "setupNavigation|back|", "setupDefault|open", "setupSearch|2",
                ] {
                    XCTAssertNotNil(bar.present(live, observation: observation))
                    let bad = event(bar.session, bar.revision, invalid)
                    XCTAssertNil(bar.resolve(bad, current: live, observation: observation))
                    let retry = event(bar.session, bar.revision, "setupNavigation|back")
                    XCTAssertNil(bar.resolve(retry, current: live, observation: observation))
                }
                XCTAssertNil(bar.present(live, observation: observation == nil ? active : nil))
            }
        }
    }

    func testSetupNavigationRejectsChangedEvidenceEvenWithTheSameVisibleTitle() {
        typealias Setup = DesktopSetupBlocking
        typealias Bar = DesktopSetupNavigation
        let scope = Setup.Scope(window: window, opening: UUID(), style: .windows, profiles: [source])
        let bar = Bar(scope: scope)
        let live = Setup.Source(
            scope: scope, revision: 1, admitted: true, page: .windows(.defaultBrowser, available: true), draft: .init())
        let observed = Bar.Observation.windows(.http)
        func issue() -> Data {
            XCTAssertNotNil(bar.present(live, observation: observed))
            return event(bar.session, bar.revision, "setupNavigation|next")
        }
        var availability = live
        availability.page = .windows(.defaultBrowser, available: false)
        var changed = live
        changed.draft.searchEngine = .bing
        var newer = live
        newer.revision += 1
        var denied = live
        denied.admitted = false
        var replaced = live
        replaced.scope = .init(window: window, opening: UUID(), style: .windows, profiles: [source])
        var away = live
        away.page = .windows(.saving, available: true)
        for stale in [availability, changed, newer, denied, replaced, away] {
            let action = issue()
            XCTAssertNil(bar.resolve(action, current: stale, observation: observed))
            XCTAssertNil(bar.resolve(action, current: live, observation: observed))
        }
        let stale = issue()
        XCTAssertNil(bar.resolve(stale, current: live, observation: .windows(.https)))
        XCTAssertNil(bar.resolve(stale, current: live, observation: observed))
        let previous = issue()
        let current = issue()
        XCTAssertNil(bar.resolve(previous, current: live, observation: observed))
        XCTAssertEqual(bar.resolve(current, current: live, observation: observed), .next)
        let retired = issue()
        bar.retire()
        XCTAssertNil(bar.resolve(retired, current: live, observation: observed))
        XCTAssertNil(bar.present(live, observation: .mac(isDefault: false, available: true)))
        XCTAssertNil(bar.present(away))
    }

    func testSetupSearchUsesTheCurrentDraftAndCatalogOnly() throws {
        typealias Setup = DesktopSetupBlocking
        for style in [Setup.Style.mac, .windows] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: [source])
            let pane = DesktopSetupSearch(scope: scope)
            let live = Setup.Source(
                scope: scope, revision: 1, admitted: true,
                page: style == .mac ? .mac(.search) : .windows(.search, available: true), draft: .init())
            func action(_ suffix: String = "setupSearch|2") -> Data {
                event(pane.session, pane.revision, suffix)
            }
            let catalog = SearchEngine.allCases.map { ["name": $0.displayName, "keyword": $0.keyword] }
            for (index, engine) in SearchEngine.allCases.enumerated() {
                let bytes = try XCTUnwrap(pane.present(live))
                let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
                XCTAssertEqual(
                    frame,
                    [
                        "version": 1, "window": window.uuidString, "session": pane.session.uuidString,
                        "revision": pane.revision, "style": style.rawValue, "engines": catalog, "selected": 0,
                    ] as NSDictionary)
                let selection = action("setupSearch|\(index)")
                XCTAssertEqual(pane.resolve(selection, current: live), engine == .duckDuckGo ? nil : engine)
                XCTAssertNil(pane.resolve(action(), current: live))
            }
            XCTAssertEqual(live.draft, BrowserMigrationOptions())
            for invalid in [
                "setupSearch|-1", "setupSearch|02", "setupSearch|\(catalog.count)", "setupSearch|2|", "default|open",
            ] {
                XCTAssertNotNil(pane.present(live))
                XCTAssertNil(pane.resolve(action(invalid), current: live))
                XCTAssertNil(pane.resolve(action(), current: live))
            }
            var changed = live
            changed.draft.blockTrackers.toggle()
            var selected = live
            selected.draft.searchEngine = .google
            var denied = live
            denied.admitted = false
            var newer = live
            newer.revision += 1
            var replaced = live
            replaced.scope = .init(window: window, opening: UUID(), style: style, profiles: [source])
            var away = live
            away.page = style == .mac ? .mac(.blocking) : .windows(.search, available: false)
            for stale in [changed, selected, denied, newer, replaced, away] {
                XCTAssertNotNil(pane.present(live))
                XCTAssertNil(pane.resolve(action(), current: stale))
                XCTAssertNil(pane.resolve(action(), current: live))
            }
            XCTAssertNil(pane.present(away))
            XCTAssertNil(pane.present(denied))
            XCTAssertNil(pane.present(replaced))
            XCTAssertNotNil(pane.present(live))
            let previous = action()
            XCTAssertNotNil(pane.present(selected))
            XCTAssertNil(pane.resolve(previous, current: selected))
            XCTAssertEqual(pane.resolve(action(), current: selected), .bing)
            XCTAssertNotNil(pane.present(live))
            pane.retire()
            XCTAssertNil(pane.resolve(action(), current: live))
        }
    }

    func testSetupDefaultReportsBelongOnlyToTheAcceptedWindowsAction() throws {
        typealias Setup = DesktopSetupBlocking
        let scope = Setup.Scope(window: window, opening: UUID(), style: .windows, profiles: [source])
        let pane = DesktopSetupDefault(scope: scope)
        let live = Setup.Source(
            scope: scope, revision: 1, admitted: true, page: .windows(.defaultBrowser, available: true), draft: .init())
        let initial = DesktopSetupDefault.Observation.windows(.neither)
        func open() -> UInt64 {
            let revision = pane.revision
            let input = event(pane.session, revision, "setupDefault|open")
            XCTAssertEqual(pane.resolve(input, current: live, observation: initial), .windowsOpenDefaultApps)
            return revision
        }
        func report(_ revision: UInt64, _ state: Setup.Source) -> Data? {
            pane.report(.nightly, session: pane.session, revision: revision, current: state, observation: initial)
        }
        XCTAssertNotNil(pane.present(live, observation: initial))
        XCTAssertNil(report(pane.revision, live))
        for result in DesktopSetupDefault.Report.allCases {
            let issued = open()
            XCTAssertNil(pane.report(result, session: UUID(), revision: issued, current: live, observation: initial))
            XCTAssertNil(report(issued - 1, live))
            let bytes = try XCTUnwrap(
                pane.report(result, session: pane.session, revision: issued, current: live, observation: initial))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertEqual(frame["report"] as? String, result.rawValue)
            XCTAssertEqual(frame["canOpen"] as? Bool, true)
            XCTAssertEqual(pane.revision, issued + 1)
            XCTAssertNil(report(issued, live))
        }
        let previous = open()
        XCTAssertNotNil(pane.present(live, observation: initial))
        let retry = open()
        XCTAssertNil(report(previous, live))
        var changed = live
        changed.revision += 1
        XCTAssertNil(report(retry, changed))
        XCTAssertNil(report(retry, live))
        XCTAssertNotNil(pane.present(live, observation: initial))
        let request = open()
        XCTAssertNil(
            pane.report(
                .launchFailed, session: pane.session, revision: request, current: live, observation: .windows(.both)))
        XCTAssertNil(report(request, live))
        XCTAssertNotNil(pane.present(live, observation: initial))
        let retired = open()
        pane.retire()
        XCTAssertNil(report(retired, live))
    }

    func testSetupDefaultRequiresTheSamePageDraftStatusAndCapability() throws {
        typealias Setup = DesktopSetupBlocking
        typealias Observation = DesktopSetupDefault.Observation
        for style in [Setup.Style.mac, .windows] {
            let scope = Setup.Scope(window: window, opening: UUID(), style: style, profiles: [source])
            let pane = DesktopSetupDefault(scope: scope)
            let live = Setup.Source(
                scope: scope, revision: 1, admitted: true,
                page: style == .mac ? .mac(.defaultBrowser) : .windows(.defaultBrowser, available: true), draft: .init()
            )
            let initial: Observation = style == .mac ? .mac(isDefault: false, available: true) : .windows(.http)
            let active: Observation = style == .mac ? .mac(isDefault: true, available: true) : .windows(.both)
            let expected: General.Effect = style == .mac ? .macMakeDefault : .windowsOpenDefaultApps
            func action() -> Data { event(pane.session, pane.revision, "setupDefault|open") }
            let bytes = try XCTUnwrap(pane.present(live, observation: initial))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            XCTAssertEqual(
                frame,
                [
                    "version": 1, "window": window.uuidString, "session": pane.session.uuidString, "revision": 1,
                    "style": style.rawValue, "status": style == .mac ? "neither" : "http", "canOpen": true,
                ] as NSDictionary)
            let stale = action()
            XCTAssertNotNil(pane.present(live, observation: initial))
            XCTAssertNil(pane.resolve(stale, current: live, observation: initial))
            XCTAssertEqual(pane.resolve(action(), current: live, observation: initial), expected)
            XCTAssertNil(pane.resolve(action(), current: live, observation: initial))

            var changed = live
            changed.draft.blockAds.toggle()
            var away = live
            away.page = style == .mac ? .mac(.search) : .windows(.search, available: true)
            var replaced = live
            replaced.scope = .init(window: window, opening: UUID(), style: style, profiles: [source])
            var newer = live
            newer.revision += 1
            var denied = live
            denied.admitted = false
            var disabled = live
            if style == .windows { disabled.page = .windows(.defaultBrowser, available: false) }
            let unavailable: Observation = style == .mac ? .mac(isDefault: false, available: false) : initial
            for (current, observation) in [
                (changed, initial), (away, initial), (replaced, initial), (newer, initial), (denied, initial),
                (live, active), (disabled, unavailable),
            ] {
                XCTAssertNotNil(pane.present(live, observation: initial))
                XCTAssertNil(pane.resolve(action(), current: current, observation: observation))
                XCTAssertNil(pane.resolve(action(), current: live, observation: initial))
            }
            for (state, observation) in [(live, active), (disabled, unavailable)] {
                let bytes = try XCTUnwrap(pane.present(state, observation: observation))
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                XCTAssertEqual(object["canOpen"] as? Bool, false)
                XCTAssertNil(pane.resolve(action(), current: state, observation: observation))
            }
            XCTAssertNil(pane.present(away, observation: initial))
            XCTAssertNil(pane.present(denied, observation: initial))
            XCTAssertNotNil(pane.present(live, observation: initial))
            XCTAssertNil(
                pane.resolve(event(pane.session, pane.revision, "default|open"), current: live, observation: initial))
            XCTAssertNil(pane.resolve(action(), current: live, observation: initial))
            XCTAssertNotNil(pane.present(live, observation: initial))
            pane.retire()
            XCTAssertNil(pane.resolve(action(), current: live, observation: initial))
        }
    }

    private func check(_ frame: General.Frame, _ group: General, revision: UInt64) throws {
        let sessions = [group.startupSession, group.sidebarSession, group.switcherSession]
        XCTAssertEqual(Set(sessions).count, 3)
        XCTAssertEqual(group.revision, revision)
        XCTAssertEqual(group.activeRevision, revision)
        XCTAssertEqual(frame.revision, revision)
        for (data, session) in zip([frame.startup, frame.sidebar, frame.switcher], sessions) {
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(fields["window"] as? String, window.uuidString)
            XCTAssertEqual(fields["version"] as? Int, 1)
            XCTAssertEqual(fields["session"] as? String, session.uuidString)
            XCTAssertEqual(fields["revision"] as? UInt64, revision)
        }
    }

    func testMacEffectsConsumeTheWholePresentationAndStaleMessagesDoNot() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        var next = TabSwitcherPreferences()
        next.layout = .gallery
        let actions: [(UUID, String, General.Effect)] = [
            (group.startupSession, "warn|0", .startup(.macWarn(false))),
            (group.sidebarSession, "position|right", .sidebar(.position(.right))),
            (group.switcherSession, "layout|gallery", .macSwitcher(next)),
        ]
        for (index, action) in actions.enumerated() {
            let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
            try check(frame, group, revision: UInt64(index + 1))
            func send(_ id: UUID, _ revision: UInt64, _ suffix: String) throws -> General.Effect? {
                try group.resolve(event(id, revision, suffix), current: mac, admitted: true, facts: current)
            }
            XCTAssertNil(try send(UUID(), frame.revision, action.1))
            XCTAssertNil(try send(action.0, frame.revision - 1, action.1))
            XCTAssertEqual(group.activeRevision, frame.revision)
            XCTAssertEqual(try send(action.0, frame.revision, action.1), action.2)
            XCTAssertNil(group.activeRevision)
            for (id, suffix, _) in actions {
                XCTAssertNil(try send(id, frame.revision, suffix))
            }
        }
    }

    func testMacRejectsChangedEvidenceMalformedAndRetiredRequests() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        XCTAssertNil(group.present(from: scope, current: mac, admitted: true, facts: facts(scope, source: UUID())))
        XCTAssertNil(group.present(from: scope, current: mac, admitted: false, facts: current))
        let changes = [
            ("fullURL|1", facts(scope, warn: false), true),
            ("fullURL|1", current, false), ("fullURL|1|", current, true),
            (String(repeating: "x", count: 129), current, true),
        ]
        for (index, change) in changes.enumerated() {
            let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
            try check(frame, group, revision: UInt64(index + 3))
            XCTAssertNil(
                try group.resolve(
                    event(group.sidebarSession, frame.revision, change.0),
                    current: mac, admitted: change.2, facts: change.1))
            XCTAssertNil(group.activeRevision)
            XCTAssertNil(
                try group.resolve(
                    event(group.startupSession, frame.revision, "restore|0"),
                    current: mac, admitted: true, facts: current))
        }
        for refresh in [false, true] {
            let frame = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
            if refresh { navigation.refresh(window: window, host: mac) } else { group.retire() }
            XCTAssertNil(
                try group.resolve(
                    event(group.startupSession, frame.revision, "warn|0"),
                    current: mac, admitted: true, facts: current))
        }
    }

    func testWindowsRecoversFromMissingSidebarAndOnlySwitcherWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = Navigation(window: window, host: windows)
        let group = General(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        let before = owner.revision
        func available(_ position: Bool, _ url: Bool) -> General.Facts {
            .windows(canRestore: false, canWarn: true, canPosition: position, canFullURL: url)
        }
        let current = available(false, true)
        XCTAssertNil(group.present(from: scope, current: windows, admitted: true, facts: available(false, false)))
        let frame = try XCTUnwrap(group.present(from: scope, current: windows, admitted: true, facts: current))
        try check(frame, group, revision: 2)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame.sidebar) as? [String: Any])
        XCTAssertNil(fields["position"])
        XCTAssertEqual(fields["fullURL"] as? Bool, false)
        let change = event(group.switcherSession, frame.revision, "count|7")
        XCTAssertNil(try group.resolve(change, current: windows, admitted: true, facts: available(true, true)))
        XCTAssertNil(try group.resolve(change, current: windows, admitted: true, facts: current))
        XCTAssertEqual(before, owner.revision)
        let fresh = try XCTUnwrap(group.present(from: scope, current: windows, admitted: true, facts: current))
        XCTAssertEqual(
            try group.resolve(
                event(group.switcherSession, fresh.revision, "count|7"),
                current: windows, admitted: true, facts: current), .windowsSwitcherApplied)
        XCTAssertNil(
            try group.resolve(
                event(group.sidebarSession, fresh.revision, "fullURL|1"),
                current: windows, admitted: true, facts: current))
        XCTAssertEqual(
            try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace.preferences?.tabSwitcher.count, .seven)
    }
}

extension DesktopGeneralSettingsTests {
    private func checkBrowser(_ frame: General.Frame, _ group: General, status: String, enabled: Bool) throws {
        let object = try JSONSerialization.jsonObject(with: XCTUnwrap(frame.defaultBrowser))
        let expected: [String: Any] = [
            "version": 1, "window": window.uuidString, "session": group.defaultBrowserSession.uuidString,
            "revision": frame.revision, "canOpen": enabled, "status": status,
        ]
        XCTAssertEqual(
            try JSONSerialization.data(withJSONObject: object, options: .sortedKeys),
            try JSONSerialization.data(withJSONObject: expected, options: .sortedKeys))
        XCTAssertFalse(
            [group.startupSession, group.sidebarSession, group.switcherSession].contains(group.defaultBrowserSession))
    }

    func testOptionalDefaultBrowserMacScopeAndConsumption() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = facts(scope)
        func present(_ browser: General.DefaultBrowser?) -> General.Frame? {
            group.present(from: scope, current: mac, admitted: true, facts: values, defaultBrowser: browser)
        }
        func click(_ revision: UInt64, _ suffix: String = "default|open", admitted: Bool = true) throws -> General
            .Effect?
        {
            try group.resolve(
                event(group.defaultBrowserSession, revision, suffix), current: mac,
                admitted: admitted, facts: values, defaultBrowser: .macOS)
        }
        XCTAssertNil(try XCTUnwrap(present(nil)).defaultBrowser)
        XCTAssertNil(try click(1))
        XCTAssertEqual(group.activeRevision, 1)
        XCTAssertNil(present(.windows(canOpen: true, status: .both)))
        let frame = try XCTUnwrap(present(.macOS))
        try checkBrowser(frame, group, status: "macOS", enabled: true)
        XCTAssertNil(try click(frame.revision - 1))
        XCTAssertEqual(try click(frame.revision), .macMakeDefault)
        XCTAssertNil(try click(frame.revision))
        for suffix in ["default|open|", "default|open\0", "other|open", ""] {
            let revision = try XCTUnwrap(present(.macOS)).revision
            XCTAssertNil(try click(revision, suffix))
            XCTAssertNil(group.activeRevision)
        }
        let denied = try XCTUnwrap(present(.macOS)).revision
        XCTAssertNil(try click(denied, admitted: false))
        XCTAssertNil(try click(denied))
        let stale = try XCTUnwrap(present(.macOS)).revision
        XCTAssertNil(
            try group.resolve(
                event(group.defaultBrowserSession, stale, "default|open"),
                current: mac, admitted: true, facts: facts(scope, source: UUID()), defaultBrowser: .macOS))
        XCTAssertNil(group.activeRevision)
        let old = try XCTUnwrap(present(.macOS)).revision
        navigation.refresh(window: window, host: mac)
        XCTAssertNil(try click(old))
    }

    func testDefaultAppsAvailabilityStatusAndWorkspaceRevalidation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = Navigation(window: window, host: windows)
        let group = General(navigation: navigation, owner: owner)
        let values = General.Facts.windows(canRestore: true, canWarn: true, canPosition: true, canFullURL: false)
        func present(_ browser: General.DefaultBrowser) -> General.Frame? {
            group.present(
                from: navigation.snapshot.scope, current: windows, admitted: true, facts: values,
                defaultBrowser: browser)
        }
        func click(_ browser: General.DefaultBrowser?) throws -> General.Effect? {
            try group.resolve(
                event(group.defaultBrowserSession, group.revision, "default|open"), current: windows,
                admitted: true, facts: values, defaultBrowser: browser)
        }
        let before = owner.revision
        XCTAssertNil(present(.macOS))
        for status in General.DefaultBrowser.Status.allCases {
            for enabled in [false, true] {
                let browser = General.DefaultBrowser.windows(canOpen: enabled, status: status)
                try checkBrowser(XCTUnwrap(present(browser)), group, status: status.rawValue, enabled: enabled)
                XCTAssertEqual(try click(browser), enabled ? .windowsOpenDefaultApps : nil)
                XCTAssertNil(group.activeRevision)
            }
        }
        let browser = General.DefaultBrowser.windows(canOpen: true, status: .checking)
        XCTAssertNotNil(present(browser))
        XCTAssertNil(try click(nil))
        XCTAssertNil(try click(browser))
        XCTAssertNotNil(present(browser))
        XCTAssertNil(
            try group.resolve(
                event(group.switcherSession, group.revision, "count|7"), current: windows,
                admitted: true, facts: values, defaultBrowser: .windows(canOpen: true, status: .http)))
        XCTAssertNil(try click(browser))
        XCTAssertEqual(owner.revision, before)
        XCTAssertNotNil(present(browser))
        try owner.mutate { workspace in
            _ = workspace.updateBrowserPreferences { $0.tabSwitcher.count = .seven }
        }
        XCTAssertNil(try click(browser))
        XCTAssertNil(group.activeRevision)
    }
}

extension DesktopGeneralSettingsTests {
    private func checkTransparency(_ frame: General.Frame, _ group: General, enabled: Bool, readable: Bool) throws {
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(frame.transparency)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["version", "session", "window", "revision", "enabled", "readable"])
        XCTAssertEqual(fields["version"] as? Int, 1)
        XCTAssertEqual(fields["window"] as? String, window.uuidString)
        XCTAssertEqual(fields["session"] as? String, group.transparencySession.uuidString)
        XCTAssertEqual(fields["revision"] as? UInt64, frame.revision)
        XCTAssertEqual(fields["enabled"] as? Bool, enabled)
        XCTAssertEqual(fields["readable"] as? Bool, readable)
    }

    func testMacTransparencyUsesTheSameObservationAndOpensScopedDetail() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = facts(scope)
        func show(_ value: General.Transparency?) -> General.Frame? {
            group.present(
                from: scope, current: mac, admitted: true, facts: values, defaultBrowser: .macOS, transparency: value)
        }
        func send(_ suffix: String, enabled: Bool = false, admitted: Bool = true) throws -> General.Effect? {
            try group.resolve(
                event(group.transparencySession, group.revision, suffix), current: mac, admitted: admitted,
                facts: values, defaultBrowser: .macOS, transparency: .macOS(enabled: enabled))
        }
        XCTAssertNil(try XCTUnwrap(show(nil)).transparency)
        XCTAssertNil(try send("sites|open"))
        XCTAssertNotNil(group.activeRevision)
        XCTAssertNil(show(.windows(readable: true)))
        let off = General.Transparency.macOS(enabled: false)
        for suffix in ["transparency|0", "transparency|01", "sites|open|"] {
            XCTAssertNotNil(show(off))
            XCTAssertNil(try send(suffix))
            XCTAssertNil(group.activeRevision)
        }
        let first = try XCTUnwrap(show(off))
        try checkTransparency(first, group, enabled: false, readable: true)
        XCTAssertNotNil(first.defaultBrowser)
        XCTAssertNil(try send("transparency|1", enabled: true))
        XCTAssertNotNil(show(off))
        XCTAssertNil(try send("sites|open", admitted: false))
        XCTAssertNotNil(show(off))
        XCTAssertEqual(try send("transparency|1"), .macTransparency(true))
        XCTAssertNil(try send("sites|open"))
        XCTAssertNotNil(show(.macOS(enabled: true)))
        XCTAssertEqual(try send("transparency|0", enabled: true), .macTransparency(false))
        XCTAssertNotNil(show(off))
        XCTAssertEqual(try send("sites|open"), .siteTransparencyOpened)
        XCTAssertEqual(navigation.snapshot.pane, .siteTransparency)
        XCTAssertEqual(navigation.backTarget, .siteTransparencyLauncher)
        XCTAssertNil(show(off))
    }

    func testWindowsTransparencyChecksServiceAndPersistsBeforeReportingSuccess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = Navigation(window: window, host: windows)
        let group = General(navigation: navigation, owner: owner)
        let values = General.Facts.windows(canRestore: true, canWarn: true, canPosition: true, canFullURL: true)
        func show(_ readable: Bool) throws -> General.Frame {
            try XCTUnwrap(
                group.present(
                    from: navigation.snapshot.scope, current: windows, admitted: true, facts: values,
                    transparency: .windows(readable: readable)))
        }
        func send(_ suffix: String, readable: Bool = true) throws -> General.Effect? {
            try group.resolve(
                event(group.transparencySession, group.revision, suffix), current: windows, admitted: true,
                facts: values, transparency: .windows(readable: readable))
        }
        let before = owner.revision
        for suffix in ["transparency|1", "sites|open"] {
            try checkTransparency(show(false), group, enabled: false, readable: false)
            XCTAssertNil(try send(suffix, readable: false))
            _ = try show(true)
            XCTAssertNil(try send(suffix, readable: false))
        }
        XCTAssertEqual(owner.revision, before)
        _ = try show(true)
        try owner.mutate { workspace in
            _ = workspace.updateBrowserPreferences { $0.tabSwitcher.count = .seven }
        }
        XCTAssertNil(try send("transparency|1"))
        for enabled in [true, false] {
            try checkTransparency(show(true), group, enabled: !enabled, readable: true)
            XCTAssertEqual(try send(enabled ? "transparency|1" : "transparency|0"), .windowsTransparencyApplied)
            XCTAssertNil(try send("sites|open"))
            let saved = try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace
            XCTAssertEqual(saved.preferences?.transparentWebContent, enabled)
            XCTAssertEqual(saved.preferences?.tabSwitcher.count, .seven)
        }
        _ = try show(true)
        XCTAssertEqual(try send("sites|open"), .siteTransparencyOpened)
        XCTAssertEqual(navigation.snapshot.pane, .siteTransparency)
        let unsupported = Navigation.Host.windows(siteTransparency: false)
        navigation.refresh(window: window, host: unsupported)
        XCTAssertNil(
            group.present(
                from: navigation.snapshot.scope, current: unsupported, admitted: true, facts: values,
                transparency: .windows(readable: true)))
    }
}

extension DesktopGeneralSettingsTests {
    private typealias Updates = DesktopUpdateSettings

    private func verifyUpdates(
        _ frame: General.Frame, _ group: General, automatic: Bool, enabled: Bool, action: String, canPerform: Bool,
        status: String
    ) throws {
        let expected: [String: Any] = [
            "version": 1, "window": window.uuidString, "session": group.updatesSession.uuidString,
            "revision": frame.revision, "automatic": automatic, "canAutomatic": enabled, "action": action,
            "canPerform": canPerform, "status": status,
        ]
        let actual = try JSONSerialization.jsonObject(with: XCTUnwrap(frame.updates))
        XCTAssertEqual(
            try JSONSerialization.data(withJSONObject: actual, options: .sortedKeys),
            try JSONSerialization.data(withJSONObject: expected, options: .sortedKeys))
    }

    func testMacUpdatesShareGeneralLifetimeWithoutPerformingEffects() throws {
        let navigation = Navigation(window: window, host: mac)
        let group = General(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        let on = Updates.macOS(automatic: true)
        func show() throws -> General.Frame {
            try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current, updates: on))
        }
        func send(_ data: Data, _ updates: Updates?, admitted: Bool = true) throws -> General.Effect? {
            try group.resolve(data, current: mac, admitted: admitted, facts: current, updates: updates)
        }
        let absent = try XCTUnwrap(group.present(from: scope, current: mac, admitted: true, facts: current))
        XCTAssertNil(absent.updates)
        XCTAssertNil(try send(event(group.updatesSession, absent.revision, "automatic|0"), nil))
        XCTAssertEqual(group.activeRevision, absent.revision)
        let old = try show()
        let frame = try show()
        try verifyUpdates(frame, group, automatic: true, enabled: true, action: "none", canPerform: false, status: "")
        let edit = event(group.updatesSession, frame.revision, "automatic|0")
        XCTAssertNil(try send(event(group.updatesSession, old.revision, "automatic|0"), on))
        XCTAssertEqual(try send(edit, on), .updates(.automatic(false)))
        XCTAssertNil(try send(edit, on))
        XCTAssertNil(try send(event(group.sidebarSession, frame.revision, "position|right"), on))
        for suffix in ["automatic|1", "automatic|00", "updates|check", "updates|restart"] {
            let fresh = try show()
            XCTAssertNil(try send(event(group.updatesSession, fresh.revision, suffix), on))
            XCTAssertNil(group.activeRevision)
        }
        let denied = try show()
        XCTAssertNil(try send(event(group.updatesSession, denied.revision, "automatic|0"), on, admitted: false))
        let changed = try show()
        XCTAssertNil(try send(event(group.startupSession, changed.revision, "warn|0"), .macOS(automatic: false)))
        let retired = try show()
        navigation.refresh(window: window, host: mac)
        XCTAssertNil(try send(event(group.updatesSession, retired.revision, "automatic|0"), on))
    }

    func testWindowsUpdatesRevalidateStatusAndCapabilitiesWithoutWriting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = Navigation(window: window, host: windows)
        let group = General(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        let current = General.Facts.windows(canRestore: true, canWarn: true, canPosition: true, canFullURL: true)
        let before = owner.revision
        func input(_ status: String = "", readable: Bool = true, ready: Bool = false, allowed: Bool = true) -> Updates {
            .windows(
                readable: readable, automatic: true, canAutomatic: allowed, updateReady: ready,
                canCheck: allowed, canRestart: allowed, status: status)
        }
        func show(_ updates: Updates) -> General.Frame? {
            group.present(from: scope, current: windows, admitted: true, facts: current, updates: updates)
        }
        func send(_ suffix: String, _ updates: Updates?) throws -> General.Effect? {
            try group.resolve(
                event(group.updatesSession, group.revision, suffix), current: windows,
                admitted: true, facts: current, updates: updates)
        }
        for bad in [Updates.macOS(automatic: true), input("a\0b"), input(String(repeating: "é", count: 2049))] {
            XCTAssertNil(show(bad))
            XCTAssertNil(group.activeRevision)
        }
        // One byte can require six bytes on the wire. Preserve the complete status.
        let escaped = String(repeating: "\u{1}", count: 4096)
        let maximum = try XCTUnwrap(show(input(escaped)))
        let size = try XCTUnwrap(maximum.updates).count
        XCTAssertGreaterThan(size, 4096)
        XCTAssertLessThanOrEqual(size, 32 * 1024)
        try verifyUpdates(
            maximum, group, automatic: true, enabled: true, action: "check", canPerform: true, status: escaped)
        let waiting = input("ignored", readable: false, ready: true)
        try verifyUpdates(
            XCTUnwrap(show(waiting)), group, automatic: false, enabled: false, action: "check",
            canPerform: false, status: "Waiting for update status…")
        XCTAssertNil(try send("updates|check", waiting))
        try verifyUpdates(
            XCTUnwrap(show(input())), group, automatic: true, enabled: true, action: "check",
            canPerform: true, status: "Check for a new version of Aven.")
        XCTAssertEqual(try send("updates|check", input()), .updates(.check))
        let staged = input("Ready", ready: true)
        try verifyUpdates(
            XCTUnwrap(show(staged)), group, automatic: true, enabled: true, action: "restart",
            canPerform: true, status: "Ready")
        XCTAssertEqual(try send("updates|restart", staged), .updates(.restart))
        XCTAssertNil(try send("updates|restart", staged))
        XCTAssertNotNil(show(input()))
        XCTAssertEqual(try send("automatic|0", input()), .updates(.automatic(false)))
        for changed in [nil, input("e\u{301}"), input("é", ready: true), input("é", allowed: false)] {
            XCTAssertNotNil(show(input("é")))
            XCTAssertNil(try send("updates|check", changed))
            XCTAssertNil(group.activeRevision)
        }
        for (value, suffix) in [
            (staged, "updates|check"), (input(), "updates|restart"),
            (input(ready: true, allowed: false), "updates|restart"), (input(allowed: false), "automatic|0"),
        ] {
            XCTAssertNotNil(show(value))
            XCTAssertNil(try send(suffix, value))
            XCTAssertNil(group.activeRevision)
        }
        XCTAssertEqual(owner.revision, before)
    }
}
