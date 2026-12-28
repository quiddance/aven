import AvenKit
import XCTest
@testable import AvenUI

final class CommandActionTests: XCTestCase {
    private var state: BrowserMenuState {
        var state = BrowserMenuState()
        state.browserIsKey = true
        state.hasKeyWindow = true
        return state
    }

    func testEveryMacActionIsDiscoverableWithoutAShortcut() throws {
        let actions = BrowserCommand.allCases.compactMap {
            CommandAction.browser($0, state: state, bindings: [])
        }
        let expected = BrowserCommand.allCases.filter {
            $0.isAvailableOnMac && !BrowserCommand.legacySpaceEditorCommands.contains($0)
        }
        XCTAssertEqual(actions.map(\.target), expected.map(CommandAction.Target.command))
        XCTAssertTrue(actions.allSatisfy { $0.shortcut == nil })
        let split = try XCTUnwrap(CommandAction.matches(actions, query: "split").first)
        XCTAssertEqual(split.target, .command(.addSplit))
        XCTAssertNotNil(split.unavailable)
        var available = state
        available.canAddSplit = true
        let enabled = try XCTUnwrap(CommandAction.browser(.addSplit, state: available, bindings: []))
        XCTAssertNil(enabled.unavailable)
        let rebound = try XCTUnwrap(
            CommandAction.browser(.addSplit, state: available, bindings: [ShortcutBinding("k")]))
        XCTAssertEqual(rebound.shortcut, "⌘K")
        XCTAssertEqual(rebound.target, enabled.target)
        XCTAssertEqual(CommandAction.matches(actions, query: "close").first?.target, .command(.closeTab))
        for query in ["copy link", "copy clean link", "copy current url"] {
            XCTAssertEqual(CommandAction.matches(actions, query: query).first?.target, .command(.copyURL))
        }
        XCTAssertEqual(CommandAction.matches(actions, query: "copy exact url").first?.target, .command(.copyExactURL))
    }

    @MainActor
    func testLibraryCommandsRankFirstAmongActionsAndKeepTheCurrentPage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/original")
        let original = store.space.tabs
        var menu = state
        menu.hasArchive = true
        let controller = store.shortcutController()
        let actions =
            BrowserCommand.allCases.compactMap {
                CommandAction.browser($0, state: menu, bindings: controller.bindings[$0] ?? [])
            } + CommandAction.settings() + CommandAction.chromium
        let sections: [(LibrarySection, BrowserCommand, ShortcutBinding)] = [
            (.downloads, .downloads, .init("j", [.command, .shift])),
            (.media, .media, .init("m", [.command, .shift])),
            (.spaces, .spaces, .init("s", [.command, .option])),
            (.archived, .archive, .init("a", [.command, .shift])),
        ]
        for (section, command, binding) in sections {
            let query = section.rawValue.lowercased()
            let rows = CommandRow.rows(query: query, enabled: true, actions: actions, destinations: [.navigation])
            XCTAssertEqual(rows.first, .destination(.navigation))
            guard case .action(let action) = rows.dropFirst().first, case .command(let target) = action.target else {
                return XCTFail("Missing Library command for \(query)")
            }
            XCTAssertEqual(target, command)
            XCTAssertNil(action.unavailable)
            XCTAssertEqual(action.category, "Library")
            XCTAssertEqual(action.shortcut, binding.display)
            XCTAssertEqual(controller.command(matching: binding), target)
            for text in [query, "library " + query, command.title] {
                let commands = CommandRow.rows(query: ">" + text, enabled: true, actions: actions, destinations: [])
                XCTAssertEqual(commands.first, .action(action), text)
            }
            store.showCommandBar(editCurrent: true)
            store.performCommand(target)
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(store.librarySection, section)
            XCTAssertEqual(store.space.tabs, original)
        }
        XCTAssertEqual(CommandAction.matches(actions, query: "media drawer").first?.target, .command(.media))
        XCTAssertEqual(CommandAction.matches(actions, query: "archived").first?.target, .command(.archive))
        XCTAssertFalse(actions.contains { $0.target == .chromium("chrome://settings/downloads") })
        XCTAssertEqual(
            CommandAction.matches(actions, query: "automatic downloads").first?.target,
            .chromium("chrome://settings/content/automaticDownloads"))
    }

    func testLibraryCommandsRespectPrivateWindowsAndCustomShortcuts() throws {
        var menu = state
        menu.isPrivate = true
        let controller = ShortcutController(platform: .macOS, scope: .privateWindow)
        XCTAssertNil(controller.command(matching: .init("s", [.command, .option])))
        XCTAssertNotNil(CommandAction.browser(.spaces, state: menu, bindings: [])?.unavailable)
        for command in [BrowserCommand.downloads, .media, .archive] {
            let action = try XCTUnwrap(CommandAction.browser(command, state: menu, bindings: []))
            XCTAssertNil(action.unavailable)
            XCTAssertNil(action.shortcut)
            XCTAssertEqual(CommandAction.matches([action], query: "library"), [action])
        }
        let custom = ShortcutBinding("k")
        let archive = try XCTUnwrap(CommandAction.browser(.archive, state: menu, bindings: [custom]))
        XCTAssertEqual(archive.shortcut, custom.display)
        XCTAssertEqual(CommandAction.matches([archive], query: custom.display), [archive])
    }

    func testMenuAndMoveTargetsHaveNoShortcutRequirement() {
        let id = UUID()
        let move = CommandAction(.move(id), "Move Tab to Café", category: "Space", keywords: "move to space")
        let menu = CommandAction(.menu("Manage Extensions…"), "Manage Extensions…")
        XCTAssertEqual(CommandAction.matches([menu, move], query: "move to space cafe"), [move])
        XCTAssertEqual(CommandAction.matches([menu, move], query: "extensions"), [menu])
        XCTAssertEqual(
            CommandRow.rows(query: "move", enabled: true, actions: [move], destinations: [.navigation]),
            [.destination(.navigation), .action(move)])
        XCTAssertEqual(
            CommandRow.rows(query: ">move", enabled: false, actions: [move], destinations: [.navigation]),
            [.destination(.navigation)])
    }

    func testCommandsOnlyNeverEvaluatesDestinationsAndShowsAllMatches() {
        func unexpected() -> [CommandBarResult] { XCTFail("Command-only lookup queried destinations"); return [] }
        let settings = CommandAction.settings(account: .inactive)
        XCTAssertEqual(settings.map(\.target), SettingsSection.allCases.map(CommandAction.Target.settings))
        XCTAssertEqual(
            CommandRow.rows(query: " >", enabled: true, actions: settings, destinations: unexpected()),
            settings.map(CommandRow.action))
        XCTAssertEqual(
            CommandRow.rows(query: ">unmatched input", enabled: true, actions: settings, destinations: unexpected()), []
        )
        let rows = CommandRow.rows(query: "settings", enabled: true, actions: settings, destinations: [.navigation])
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows.first, .destination(.navigation))
        XCTAssertEqual(rows.last, .browse("settings"))
        XCTAssertEqual(CommandAction.matches(settings, query: "passwords").first?.target, .settings(.autofill))
    }

    func testSettingsTargetAndChromiumSearchStayDistinctAndScoped() throws {
        let browser = try XCTUnwrap(CommandAction.browser(.settings, state: state, bindings: []))
        let actions = [browser] + CommandAction.settings() + CommandAction.chromium
        XCTAssertEqual(CommandAction.matches(actions, query: "settings").first?.target, browser.target)
        XCTAssertEqual(
            CommandAction.matches(actions, query: "chrome camera").first?.target,
            .chromium("chrome://settings/content/camera"))
        let text = "custom value?#&other=value"
        let input = ">settings " + text
        let rows = CommandRow.rows(query: input, enabled: true, actions: actions, destinations: [])
        guard case .action(let row) = rows.last, case .chromium(let address) = row.target else {
            return XCTFail("No settings search")
        }
        let components = try XCTUnwrap(URLComponents(string: address))
        XCTAssertEqual(components.host, "settings")
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "search", value: text)])
        XCTAssertTrue(CommandRow.rows(query: input, enabled: true, actions: [browser], destinations: []).isEmpty)
        XCTAssertEqual(Set(CommandAction.chromium.map(\.target)).count, CommandAction.chromium.count)
    }

    func testPreviousResultsStayInTheirWindowAndProfileAndCannotSupplyReturn() throws {
        var session = CommandBarSession()
        let profile = UUID()
        session.query = "one"
        let first = session.lookup(profileID: profile, addingSplit: false)
        let request = try XCTUnwrap(session.beginHistory(for: first))
        let old = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://one.test", "visited": 100.0]))
        session.finishHistory([old], request: request, current: first)
        let display = CommandDisplay(lookup: first, rows: [.destination(.history(old))], unavailable: false)
        session.query = "two"
        session.queryChanged()
        let next = session.lookup(profileID: profile, addingSplit: false)
        XCTAssertTrue(display.canRetain(for: next))
        XCTAssertFalse(display.canRetain(for: session.lookup(profileID: UUID(), addingSplit: false)))
        XCTAssertFalse(display.canRetain(for: session.lookup(profileID: profile, addingSplit: true)))
        XCTAssertFalse(display.canRetain(for: CommandBarSession().lookup(profileID: profile, addingSplit: false)))
        let results = session.results(
            tabs: [], providers: [], closed: [], excluding: [], suggestions: nil, history: next)
        XCTAssertEqual(session.selected(from: results), .navigation)
        guard case .navigate(let text, _) = session.submit(.navigation, canNavigate: true, addingSplit: false) else {
            return XCTFail("Return should use the new query")
        }
        XCTAssertEqual(text, "two")
    }

    func testHistoryFavorsRepeatedVisitsButAgesOldDestinationsBeforeTheFiveRowLimit() throws {
        let now = Date(timeIntervalSince1970: 100_000_000)
        func match(_ name: String, days: Double, visits: Int?) throws -> HistoryMatch {
            var snapshot: [String: Any] = [
                "url": "https://\(name).test", "visited": now.timeIntervalSince1970 - days * 86400,
            ]
            snapshot["visits"] = visits
            return try XCTUnwrap(HistoryMatch(snapshot: snapshot))
        }
        let fresh = try match("fresh", days: 0, visits: nil)
        let older = try match("older", days: 1, visits: 0)
        let stale = try match("stale", days: 365, visits: 5)
        let frequent = try match("frequent", days: 14, visits: 8)
        let singles = try (2...6).map { try match("single\($0)", days: Double($0), visits: 1) }
        let ranked = HistoryMatch.ranked([older, fresh, stale] + singles + [frequent], now: now)
        XCTAssertEqual(Array(ranked.prefix(3)), [frequent, fresh, older])
        XCTAssertEqual(ranked.last, stale)
        let rows = CommandBarResult.matches(tabs: [], history: ranked, closedTabs: [], suggestions: [], excluding: [])
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows.first, .history(frequent))
    }

    @MainActor
    func testChromiumSettingsOpenSeparatelyAndAreRefusedForPrivateOrWrongProfile() throws {
        for isPrivate in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(
                engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
                privateProfile: isPrivate ? AvenProfile(name: "Private") : nil)
            defer { store.shutdown() }
            store.navigate("https://example.test/original")
            let original = try XCTUnwrap(store.selectedTab)
            store.showCommandBar(editCurrent: true)
            let address = "chrome://settings/content/camera"
            store.openCommandSettings(address, profile: UUID())
            store.openCommandSettings("chrome://version", profile: store.commandProfileID)
            XCTAssertEqual(store.selectedTab?.id, original.id)
            store.openCommandSettings(address, profile: store.commandProfileID)
            XCTAssertEqual(store.space.tabs.count, isPrivate ? 1 : 2)
            XCTAssertEqual(store.selectedTab?.url.absoluteString, isPrivate ? original.url.absoluteString : address)
            XCTAssertEqual(store.tab(original.id)?.url, original.url)
        }
    }

    func testEmptyQueryRanksFiveDistinctDestinationsByCountThenLatestVisit() throws {
        var session = CommandBarSession()
        let profile = UUID()
        let key = session.lookup(profileID: profile, addingSplit: false)
        let request = try XCTUnwrap(session.beginHistory(for: key))
        var entries = try (1...7).map { number in
            try XCTUnwrap(
                HistoryMatch(snapshot: [
                    "url": "https://example.test/\(number)", "visited": Double(1000 - number), "visits": number,
                ]))
        }
        entries.append(
            try XCTUnwrap(
                HistoryMatch(snapshot: [
                    "url": "https://example.test/7?utm_source=mail", "visited": 1.0, "visits": 7,
                ])))
        entries.append(
            try XCTUnwrap(
                HistoryMatch(snapshot: [
                    "url": "https://example.test/old", "visited": 1.0, "visits": 6,
                ])))
        session.finishHistory(entries, request: request, current: key)
        let tiles = session.mostVisited(for: key, excluding: [])
        XCTAssertEqual(tiles.map { $0.url.lastPathComponent }, ["7", "6", "old", "5", "4"])
        XCTAssertEqual(session.mostVisited(for: key, excluding: [entries[6].url]).last?.url.lastPathComponent, "3")
        XCTAssertTrue(
            session.mostVisited(for: session.lookup(profileID: UUID(), addingSplit: false), excluding: []).isEmpty)
        session.query = "test"
        XCTAssertTrue(
            session.mostVisited(for: session.lookup(profileID: profile, addingSplit: false), excluding: []).isEmpty)
        session.queryChanged()
        XCTAssertTrue(session.mostVisited(for: key, excluding: []).isEmpty)
    }

    @MainActor
    func testEachTileHotkeyOpensTheExactPageAndDismissesImmediately() throws {
        for key in ["0", "6", "a", "11"] {
            XCTAssertNil(CommandBar.historyIndex(ShortcutBinding(key)))
        }
        for flags: NSEvent.ModifierFlags in [[], .option, [.command, .shift], [.command, .control]] {
            XCTAssertNil(CommandBar.historyIndex(ShortcutBinding("1", flags)))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        var workflow = CommandBarSession()
        for number in 1...5 {
            let index = try XCTUnwrap(CommandBar.historyIndex(ShortcutBinding(String(number))))
            XCTAssertEqual(index, number - 1)
            let entry = try XCTUnwrap(
                HistoryMatch(snapshot: [
                    "url": "https://example.test/\(index)?a=1#part", "visited": 456.0,
                ]))
            store.showCommandBar()
            XCTAssertNil(
                CommandBar.submit(
                    .history(entry), workflow: &workflow, store: store, canNavigate: true, addingSplit: false))
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(store.selectedTab?.url, entry.url)
        }
    }

    func testTabsPinsAndEssentialsPrecedeProvidersInputCommandsAndOtherMatches() throws {
        let address = try XCTUnwrap(URL(string: "https://example.test/target"))
        let tab = AvenTab(url: address, title: "Target tab")
        var pin = AvenTab(url: address, title: "Pinned target", pinned: true)
        pin.url = try XCTUnwrap(URL(string: "https://elsewhere.test/"))
        pin.title = "Away"
        var essential = pin
        essential.id = UUID()
        essential.essential = true
        essential.pinnedTitle = "Mail"
        let provider = try XCTUnwrap(SearchProvider(name: "Target", queryURL: "https://example.test/?q={query}"))
        var session = CommandBarSession()
        session.query = "target"
        var space = AvenSpace(name: "Test", profileID: UUID())
        space.tabs = [tab, pin, essential]
        let open = CommandBarResult.openTabs(matching: session.query, in: space, excluding: nil)
        XCTAssertEqual(open.map(\.id), space.tabs.map(\.id))
        let results = session.results(
            tabs: open, providers: [provider], closed: [], excluding: [], suggestions: nil,
            ordering: .adaptive(NavigationInput.resolve(session.query)))
        let action = CommandAction(.move(space.id), "Move Tab to Target")
        let rows = CommandRow.rows(query: session.query, enabled: true, actions: [action], destinations: results)
        XCTAssertEqual(
            rows,
            [
                .destination(.tab(tab)), .destination(.tab(pin)), .destination(.tab(essential)),
                .destination(.provider(provider)), .destination(.navigation), .action(action),
            ])
        XCTAssertEqual(session.selected(from: results), .tab(tab))
        XCTAssertEqual(
            CommandRow.rows(query: ">target", enabled: true, actions: [action], destinations: results),
            [.action(action)])
    }

    private func ranked(
        _ session: CommandBarSession, tabs: [AvenTab], providers: [SearchProvider] = [],
        lookup: CommandBarSession.Lookup? = nil
    ) -> [CommandBarResult] {
        session.results(
            tabs: tabs, providers: providers, closed: [], excluding: [], suggestions: nil, history: lookup,
            ordering: .adaptive(NavigationInput.resolve(session.query, applicationForURL: { _ in nil })))
    }

    func testPhrasesAndWeakMatchesRemainSearchesEvenWithFrequentHistory() throws {
        let url = try XCTUnwrap(URL(string: "https://news.example/articles/weather"))
        let previous = try XCTUnwrap(URL(string: "https://search.test/search?q=weather"))
        let history = try XCTUnwrap(
            HistoryMatch(snapshot: [
                "url": "https://weather.test/today", "visits": 10_000, "visited": Date().timeIntervalSince1970,
            ]))
        let tabs = [
            AvenTab(url: url, title: "How to check the weather", pinned: true),
            AvenTab(url: previous, title: "Weather – Search"),
        ]
        for query in ["how to check", "weather", "check", "site:example.com weather", "weather?", "погода завтра"] {
            var session = CommandBarSession()
            session.query = query
            let key = session.lookup(profileID: UUID(), addingSplit: false)
            let request = try XCTUnwrap(session.beginHistory(for: key))
            XCTAssertEqual(ranked(session, tabs: tabs, lookup: key).first, .navigation, query)
            session.finishHistory([history], request: request, current: key)
            let results = ranked(session, tabs: tabs, lookup: key)
            XCTAssertEqual(results.first, .navigation, query)
            XCTAssertEqual(results.last, .history(history))
            XCTAssertEqual(session.selected(from: results), .navigation)
        }
    }

    func testStrongPrefixBeatsIncidentalMatchesUntilDomainIsEntered() throws {
        let incidental = AvenTab(url: try XCTUnwrap(URL(string: "https://other.test/git")), title: "Notes about Git")
        var essential = AvenTab(
            url: try XCTUnwrap(URL(string: "https://www.github.com/org")), title: "Projects", pinned: true)
        essential.essential = true
        essential.url = try XCTUnwrap(URL(string: "https://other.test/project"))
        let tabs = [incidental, essential]
        var session = CommandBarSession()
        session.query = "GiT"
        XCTAssertEqual(ranked(session, tabs: tabs).first, .tab(essential))
        session.query = "github.com"
        session.queryChanged()
        let results = ranked(session, tabs: tabs)
        XCTAssertEqual(results.first, .navigation)
        session.moveSelection(by: 1, rowCount: results.count)
        XCTAssertEqual(session.selected(from: results), .tab(incidental))
    }

    @MainActor
    func testTypedAddressOpensExactlyEvenWithAMatchingDeepLinkAndProvider() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let provider = try XCTUnwrap(SearchProvider(name: "example.com", queryURL: "https://search.test/?q={query}"))
        for (query, expected) in [
            ("example.com", "https://example.com"),
            ("example.co.uk", "https://example.co.uk"),
            ("example.com:8443/docs?name=A%20B#part", "https://example.com:8443/docs?name=A%20B#part"),
            ("https://example.com/path?ref=test#section", "https://example.com/path?ref=test#section"),
            ("http://localhost:8080", "http://localhost:8080"),
        ] {
            store.navigate(expected + "/previous")
            let original = try XCTUnwrap(store.selectedTab)
            var session = CommandBarSession()
            store.showCommandBar()
            session.query = query
            let results = ranked(session, tabs: store.commandBarTabs(matching: query), providers: [provider])
            let selected = try XCTUnwrap(session.selected(from: results))
            XCTAssertEqual(selected, .navigation, query)
            XCTAssertNil(
                CommandBar.submit(selected, workflow: &session, store: store, canNavigate: true, addingSplit: false))
            XCTAssertEqual(store.selectedTab?.url.absoluteString, expected)
            XCTAssertNotEqual(store.selectedTab?.id, original.id)
            XCTAssertEqual(store.tab(original.id)?.url, original.url)
        }
    }

    func testProviderModeRequiresAnExplicitChoiceAndStillSearchesDomainText() throws {
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://search.test/?q={query}"))
        var session = CommandBarSession()
        session.query = "docs"
        let rows = ranked(session, tabs: [], providers: [provider]).map(CommandRow.destination)
        XCTAssertEqual(rows.first, .destination(.navigation))
        XCTAssertEqual(
            CommandRow.providerForTab(rows.first, rows: rows, input: NavigationInput.resolve(session.query)), provider)
        XCTAssertNil(CommandRow.providerForTab(rows.first, rows: rows, input: nil))
        XCTAssertEqual(CommandRow.providerForTab(rows.last, rows: rows, input: nil), provider)
        _ = session.submit(.provider(provider), canNavigate: true, addingSplit: false)
        session.query = "example.com"
        let results = ranked(session, tabs: [], providers: [provider])
        XCTAssertEqual(results, [.navigation])
        guard case .search(let text, let engine, _) = session.submit(.navigation, canNavigate: true, addingSplit: false)
        else { return XCTFail("An explicit provider should search the literal text") }
        XCTAssertEqual(engine, provider)
        XCTAssertEqual(text, "example.com")
    }

    @MainActor
    func testSearchReturnUsesTheSearchEngineWhileDomainReturnUsesTheLiteralHost() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://app.fastmail.com/mail/Inbox")
        let mail = try XCTUnwrap(store.selectedTab)
        store.navigate("https://example.test/")
        let query = "Fastmail pricing"
        let old = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/articles")), title: query)
        var session = CommandBarSession()
        store.showCommandBar()
        session.query = "fastmail"
        XCTAssertEqual(ranked(session, tabs: store.commandBarTabs(matching: session.query)).first, .tab(mail))
        session.query = query
        session.queryChanged()
        let rows = ranked(session, tabs: [old])
        let selected = try XCTUnwrap(session.selected(from: rows))
        XCTAssertNil(
            CommandBar.submit(selected, workflow: &session, store: store, canNavigate: true, addingSplit: false))
        let searchURL = try XCTUnwrap(store.selectedTab?.url)
        let search = try XCTUnwrap(URLComponents(url: searchURL, resolvingAgainstBaseURL: false))
        XCTAssertTrue(search.queryItems?.contains { $0.value == query } == true)
        store.showCommandBar(editCurrent: true)
        session.query = "fastmail.com"
        session.queryChanged()
        let destinations = ranked(session, tabs: store.commandBarTabs(matching: session.query))
        XCTAssertTrue(destinations.contains(.tab(mail)))
        let address = try XCTUnwrap(session.selected(from: destinations))
        let editing = store.selectedTab?.id
        XCTAssertNil(
            CommandBar.submit(address, workflow: &session, store: store, canNavigate: true, addingSplit: false))
        XCTAssertEqual(store.selectedTab?.id, editing)
        XCTAssertEqual(store.selectedTab?.url.absoluteString, "https://fastmail.com")
        XCTAssertEqual(store.tab(mail.id)?.url, mail.url)
    }
}
