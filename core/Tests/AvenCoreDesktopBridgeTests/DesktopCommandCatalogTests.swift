import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandCatalogTests: XCTestCase {
    private struct Row {
        var kind: Int32
        var id: String
        var hint: String
        var reason: String
        var enabled: Bool
    }

    private final class Rows {
        var rows: [Row] = []
    }

    private func read(_ bar: UnsafeMutableRawPointer, _ query: String) -> [Row] {
        query.withCString { setCommandBarQuery(bar, $0) }
        let results = Rows()
        visitCommandBar(bar, Unmanaged.passUnretained(results).toOpaque()) {
            context, kind, id, _, detail, hint, _, enabled in
            guard let context else { return }
            Unmanaged<Rows>.fromOpaque(context).takeUnretainedValue().rows.append(
                Row(
                    kind: kind, id: String(cString: id), hint: String(cString: hint),
                    reason: String(cString: detail), enabled: enabled != 0))
        }
        return results.rows
    }

    private func submit(_ bar: UnsafeMutableRawPointer, _ expected: Int32, index: Int64 = -1) -> String? {
        var kind: Int32 = -1
        let text = submitCommandBar(bar, index, 0, &kind)
        defer { disposeString(text) }
        XCTAssertEqual(kind, expected)
        return text.map { String(cString: $0) }
    }

    private func withWorkspace(_ test: (UnsafeMutableRawPointer, Workspace) throws -> Void) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        workspace.setShortcutOverrides(
            [
                "archive": ShortcutOverride(binding: .init("k", modifiers: ShortcutBinding.control)),
                "downloads": ShortcutOverride(binding: .init("j", modifiers: ShortcutBinding.control)),
            ], for: .windows)
        let current = AvenTab(url: try XCTUnwrap(URL(string: "https://original.test/")))
        var preferences = ProfilePreferences()
        preferences.searchProviders = [
            try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/?q={query}"))
        ]
        workspace.profiles[0].preferences = preferences
        workspace.spaces[0].tabs = [current]
        workspace.spaces[0].selectedTabID = current.id
        try JSONEncoder().encode(workspace).write(to: file)
        let handle = try XCTUnwrap(file.path.withCString { openWorkspace($0, nil, nil) })
        defer { closeWorkspace(handle) }
        let before = try Data(contentsOf: file)
        try test(handle, workspace)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testLocalOnlyQueriesAndEffectiveLibraryShortcut() throws {
        try withWorkspace { handle, workspace in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(read(bar, ">library").first?.kind, 1)
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.all.rawValue), 1)
            XCTAssertEqual(read(bar, "  >library").map(\.id), ["downloads", "media", "spaces", "archive"])
            XCTAssertEqual(commandBarIsLocal(bar), 1)
            XCTAssertEqual(submit(bar, 5), "downloads")
            XCTAssertEqual(read(bar, ">media drawer").first?.id, "media")
            XCTAssertEqual(submit(bar, 5), "media")
            XCTAssertEqual(read(bar, ">archived").first?.hint, "Ctrl+K")
            XCTAssertEqual(submit(bar, 5), "archive")
            let query = ">archived"
            let profile = workspace.spaces[0].profileID.uuidString
            XCTAssertEqual(setDesktopNativeSearch(bar, profile, query, nil, nil, 0, 0, 1, 1), 1)
            var owner: UnsafeMutablePointer<CChar>?
            var text: UnsafeMutablePointer<CChar>?
            XCTAssertNil(beginCommandBarHistory(bar, &owner, &text))
            XCTAssertNil(beginDesktopSuggestions(bar, &owner, &text))
            XCTAssertNil(owner)
            XCTAssertNil(text)
            XCTAssertTrue(read(bar, ">no such command exists").isEmpty)
            XCTAssertNil(submit(bar, 0))
        }
    }

    func testBrowseAndShowAllAreLocalAndNeverSplit() throws {
        try withWorkspace { handle, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.all.rawValue), 1)
            let browse = try XCTUnwrap(read(bar, "").firstIndex { $0.kind == 7 })
            XCTAssertEqual(submit(bar, 6, index: Int64(browse)), ">")
            XCTAssertFalse(read(bar, "s").contains { $0.kind >= 6 })
            let rows = read(bar, "settings")
            XCTAssertEqual(commandBarIsLocal(bar), 0)
            XCTAssertEqual(rows.first?.kind, 1)
            XCTAssertEqual(rows.filter { $0.kind == 6 }.count, 4)
            let more = try XCTUnwrap(rows.firstIndex { $0.kind == 7 })
            XCTAssertEqual(submit(bar, 6, index: Int64(more)), ">settings")
            XCTAssertGreaterThan(read(bar, ">settings").count, 4)
            var kind: Int32 = -1
            XCTAssertNil(submitSplitCommandBar(bar, -1, 0, &kind))
            XCTAssertEqual(kind, 0)
            XCTAssertEqual(read(bar, ">camera").first?.id, "chrome://settings/content/camera")
            XCTAssertEqual(submit(bar, 5), "chrome://settings/content/camera")
            "different".withCString { setCommandBarQuery(bar, $0) }
            XCTAssertNil(submit(bar, 0))
            let split = try XCTUnwrap(openSplitCommandBar(handle))
            defer { closeCommandBar(split) }
            XCTAssertEqual(configureWindowsCommandCatalog(split, 127), 0)
        }
    }

    func testProviderIsIsolatedAndRemovingMarkerRestoresOrdinaryDraft() throws {
        try withWorkspace { handle, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.all.rawValue), 1)
            let draft = read(bar, "settings")
            XCTAssertEqual(draft.first?.kind, 1)
            XCTAssertTrue(read(bar, ">settings").allSatisfy { $0.kind == 6 })
            XCTAssertEqual(read(bar, "settings").map(\.id), draft.map(\.id))
            XCTAssertEqual(read(bar, "docs").prefix(2).map(\.kind), [1, 0])
            var kind: Int32 = -1
            let name = submitCommandBar(bar, -1, 1, &kind)
            defer { disposeString(name) }
            XCTAssertEqual(kind, 1)
            XCTAssertEqual(read(bar, ">library").map(\.kind), [1])
            XCTAssertEqual(commandBarIsLocal(bar), 0)
        }
    }

    func testLibraryIntentsUseToggleAndDirectSemantics() throws {
        try withWorkspace { _, workspace in
            for command in [BrowserCommand.downloads, .media, .archive, .spaces] {
                let section = try XCTUnwrap(command.libraryDestination)
                let toggle = command == .downloads || command == .media
                for open in [nil, section] {
                    let context = BrowserCommandContext(selectedTab: workspace.spaces[0].selectedTabID, library: open)
                    XCTAssertEqual(
                        workspace.commandIntent(command, context: context, isPrivate: false),
                        .library(toggle && open == section ? nil : section))
                }
            }
        }
    }

    func testSplitMemberCanBeDuplicatedButNotPinnedAndPendingPaneCannotRotate() throws {
        try withWorkspace { _, seed in
            var workspace = seed
            let first = try XCTUnwrap(workspace.spaces[0].tabs.first)
            var second = AvenTab(url: try XCTUnwrap(URL(string: "https://other.test/")))
            second.pendingWebNavigation = true
            workspace.spaces[0].tabs.append(second)
            workspace.spaces[0].splits = [
                AvenSplit(tabIDs: [first.id, second.id], layout: .sideBySide, anchor: first.id)
            ]
            let actions = DesktopCommandCatalog.all.actions(
                in: workspace, space: workspace.spaces[0], isPrivate: false)
            let duplicate = try XCTUnwrap(actions.first { $0.target == .command(.duplicateTab) })
            XCTAssertNil(duplicate.unavailable)
            for command in [BrowserCommand.pinTab, .addSplit, .rotateSplits] {
                let row = try XCTUnwrap(actions.first { $0.target == .command(command) })
                XCTAssertNotNil(row.unavailable)
            }
        }
    }

    func testEmptyCatalogIsStillLocal() throws {
        try withWorkspace { handle, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, 0), 1)
            XCTAssertTrue(read(bar, ">secret").isEmpty)
            XCTAssertEqual(commandBarIsLocal(bar), 1)
        }
    }

    // Windows rejects plaintext protected fixtures and uses the encrypted storage suite.
    #if !os(Windows)
        func testLockedProfileHidesChromium() throws {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            var workspace = Workspace()
            workspace.version = 2
            workspace.spaces[0].protection = .init(method: .password)
            try JSONEncoder().encode(workspace).write(to: file)
            let owner = try DesktopWorkspace(path: file.path, supportsProtection: true)
            defer { withExtendedLifetime(owner) {} }
            let bar = try XCTUnwrap(openCommandBar(Unmanaged.passUnretained(owner).toOpaque(), 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.all.rawValue), 1)
            XCTAssertTrue(read(bar, ">camera").isEmpty)
            XCTAssertFalse(read(bar, ">settings cookies").contains { $0.id.hasPrefix("chrome:") })
        }

    #endif

    func testStandaloneWindowsExcludesAccountOnDiscoveryAndSubmission() throws {
        XCTAssertNil(DesktopCommandCatalog.identifier(.settings(.account)))
        try withWorkspace { handle, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.settings.rawValue), 1)
            XCTAssertFalse(read(bar, ">Your Aven").contains { $0.id == "settings/Account" })
            XCTAssertTrue(read(bar, ">account").isEmpty)
            XCTAssertNil(submit(bar, 0))
            XCTAssertEqual(read(bar, ">profiles").first?.id, "settings/Profiles")
            XCTAssertEqual(submit(bar, 5), "settings/Profiles")
        }
    }

    func testWindowsSettingsDeepLinksAndPrivateWindowExclusion() {
        let workspace = Workspace()
        func routes(isPrivate: Bool) -> [String] {
            DesktopCommandCatalog.settings.actions(
                in: workspace, space: workspace.spaces[0], isPrivate: isPrivate
            ).compactMap { DesktopCommandCatalog.identifier($0.target) }
                .filter { $0.hasPrefix("settings/") }.sorted()
        }
        let sections = [
            "General", "Privacy", "Profiles", "Passwords & Autofill", "Links", "Live Folders",
            "Dynamic Essentials", "Shortcuts", "App Icon", "Advanced",
        ]
        XCTAssertEqual(routes(isPrivate: false), sections.map { "settings/" + $0 }.sorted())
        XCTAssertTrue(routes(isPrivate: true).isEmpty)
    }

    func testSettingsCatalogDoesNotGrantGeneralInternalNavigation() throws {
        try withWorkspace { handle, workspace in
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            let source = workspace.spaces[0]
            let camera = "chrome://settings/content/camera"
            let bar = try XCTUnwrap(openCommandBar(handle, 1))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.all.rawValue), 1)
            XCTAssertEqual(read(bar, ">settings for this site").first?.id, "siteSettings")
            let site = try XCTUnwrap(submit(bar, 5))
            XCTAssertEqual(desktopCommandSettingsAllowed(site), 1)
            XCTAssertEqual(desktopCommandSettingsAllowed(camera), 1)
            XCTAssertEqual(desktopCommandSettingsAllowed("chrome://settings/?search=camera%20audio"), 1)
            for address in [
                "chrome://flags/", "chrome://settings/unlisted", "chrome://settings/content/camera?other=x",
                "chrome://settings/?search=x&y=z", "chrome://settings/content/siteDetails?site=file:///tmp",
                "chrome://settings.example.org/", "https://settings/",
            ] {
                XCTAssertEqual(desktopCommandSettingsAllowed(address), 0, address)
            }
            let unrelated = try XCTUnwrap(URL(string: "https://elsewhere.test/"))
            let wrongSite = try XCTUnwrap(PageActionPresentation.siteSettingsURL(for: unrelated))
            XCTAssertThrowsError(
                try owner.openProfileSettingsPage(
                    from: nil, expectedSpace: source.id, expectedTab: source.selectedTabID,
                    profile: source.profileID, page: .settings, commandURL: wrongSite))
        }
    }

    func testProfileCommandOpensAlongsideSourceAndRejectsStaleSubmission() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test/")))
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let space = workspace.spaces[0]
        try JSONEncoder().encode(workspace).write(to: file)
        let handle = try XCTUnwrap(file.path.withCString { openWorkspace($0, nil, nil) })
        defer { closeWorkspace(handle) }
        let camera = "chrome://settings/content/camera"
        func open(_ address: String) -> Bool {
            var status: Int32 = -1
            let result = openDesktopCommandSettings(
                handle, nil, space.id.uuidString, tab.id.uuidString, space.profileID.uuidString, address, &status, nil)
            defer { disposeString(result) }
            return result != nil && status == 0
        }
        XCTAssertFalse(open("chrome://settings/other"))
        XCTAssertTrue(open(camera))
        XCTAssertFalse(open(camera))
        let bar = try XCTUnwrap(openCommandBar(handle, 0))
        defer { closeCommandBar(bar) }
        XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.all.rawValue), 1)
        for id in ["addSplit", "duplicateTab", "pinTab"] {
            let row = try XCTUnwrap(read(bar, ">").first { $0.id == id })
            XCTAssertFalse(row.enabled)
            XCTAssertEqual(row.reason, "Open a website first")
        }
        let updated = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
        XCTAssertEqual(updated.spaces[0].tabs.map(\.url.absoluteString), [tab.url.absoluteString, camera])
        XCTAssertEqual(updated.spaces[0].selectedTabID, updated.spaces[0].tabs.last?.id)
    }

    func testPrivateDetachedDisabledAndUnsupportedCommands() throws {
        try withWorkspace { handle, workspace in
            let window = try XCTUnwrap(openDesktopPrivateWindow(handle, nil, nil, nil))
            defer { closeDesktopPrivateWindow(window) }
            let bar = try XCTUnwrap(openPrivateWindowCommandBar(window, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(configureWindowsCommandCatalog(bar, 127), 1)
            XCTAssertEqual(read(bar, ">library").map(\.id), ["downloads", "media"])
            XCTAssertEqual(read(bar, ">downloads").first?.hint, "Ctrl+J")
            XCTAssertTrue(read(bar, ">camera").isEmpty)
            let disabled = try XCTUnwrap(read(bar, ">reload").first)
            XCTAssertFalse(disabled.enabled)
            XCTAssertFalse(disabled.reason.isEmpty)
            XCTAssertNil(submit(bar, 0))
            XCTAssertEqual(configureWindowsCommandCatalog(bar, DesktopCommandCatalog.downloads.rawValue), 1)
            XCTAssertEqual(read(bar, ">library").map(\.id), ["downloads"])
            let basic = DesktopCommandCatalog.shortcuts.actions(
                in: workspace, space: workspace.spaces[0], isPrivate: false)
            XCTAssertFalse(
                basic.contains {
                    [.command(.addSplit), .command(.pinTab), .command(.duplicateTab)].contains($0.target)
                })
            let detached = DesktopCommandCatalog.all.union(.detached).actions(
                in: workspace, space: workspace.spaces[0], isPrivate: false)
            XCTAssertFalse(detached.contains { $0.target == .command(.spaces) })
        }
    }
}
