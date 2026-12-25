import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopShortcutSettingsTests: XCTestCase {
    private let control: UInt = 1 << 18
    private let shift: UInt = 1 << 17

    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    private struct Catalog: Decodable {
        struct Row: Decodable {
            struct Binding: Decodable { let key: String; let modifiers: UInt; let display: String }
            let id: String
            let title: String
            let category: String
            let available: Bool
            let customized: Bool
            let bindings: [Binding]
        }
        let token: String
        let customized: Bool
        let rows: [Row]
    }

    private func catalog(_ owner: DesktopWorkspace, query: String = "") throws -> Catalog {
        let pointer = query.withCString { desktopShortcutCatalog(Unmanaged.passUnretained(owner).toOpaque(), nil, $0) }
        defer { disposeString(pointer) }
        return try JSONDecoder().decode(Catalog.self, from: Data(String(cString: XCTUnwrap(pointer)).utf8))
    }

    private func edit(
        _ owner: DesktopWorkspace, token: String, action: Int32 = 0, command: BrowserCommand = .settings,
        key: String = "", modifiers: UInt = 0
    ) -> Int32 {
        token.withCString { token in
            (action == 3 ? "" : command.rawValue).withCString { command in
                key.withCString { key in
                    setDesktopShortcut(
                        Unmanaged.passUnretained(owner).toOpaque(), token, action, command, key, UInt64(modifiers), nil)
                }
            }
        }
    }

    func testCompleteCatalogCategoriesDynamicSpaceSearchAndNoNewDocumentDefault() throws {
        try withWorkspace { owner, _ in
            let rows = try catalog(owner).rows
            XCTAssertEqual(Set(rows.map(\.category)), Set(ShortcutCategory.allCases.map(\.rawValue)))
            XCTAssertEqual(
                Set(rows.map(\.id)),
                Set(
                    BrowserCommand.allCases.filter {
                        desktopWindowsShortcutImplemented($0)
                            && !BrowserCommand.legacySpaceEditorCommands.contains($0)
                            && (!BrowserCommand.numberedSpaces.contains($0) || $0 == .space1)
                    }.map(\.rawValue)))
            XCTAssertEqual(rows.first { $0.id == "space1" }?.title, "Go to “Personal”")
            XCTAssertTrue(rows.allSatisfy(\.available))
            for command in BrowserCommand.allCases where !desktopWindowsShortcutImplemented(command) {
                XCTAssertFalse(rows.contains { $0.id == command.rawValue })
                XCTAssertFalse(try catalog(owner, query: command.title).rows.contains { $0.id == command.rawValue })
            }
            XCTAssertNil(rows.first { $0.id == "newDocument" })
            XCTAssertTrue(try catalog(owner, query: "Ctrl+Shift+S").rows.contains { $0.id == "savePage" })
            XCTAssertTrue(try catalog(owner, query: "Editing & Clipboard").rows.contains { $0.id == "paste" })
            XCTAssertTrue(try catalog(owner, query: "not-an-action-or-category").rows.isEmpty)
        }
    }

    func testRemovedDocumentOverrideDoesNotClaimAWindowsChord() throws {
        let legacy = ["newDocument": ShortcutOverride(binding: .init("d", modifiers: control))]
        for scope in DesktopShortcutScope.allCases {
            XCTAssertEqual(desktopWindowsShortcuts(legacy, scope: scope)[.newDocument], [])
        }
        try withWorkspace { owner, _ in
            XCTAssertNotEqual(
                edit(
                    owner, token: try catalog(owner).token, command: .newDocument,
                    key: "d", modifiers: control), 0)
        }
    }

    func testWindowsDefaultsAndContextualCtrlWHaveOneScopeResolver() throws {
        let regular = desktopWindowsShortcuts(nil, scope: .regular)
        let recent = desktopWindowsShortcuts(nil, scope: .recentTabs)
        let privateWindow = desktopWindowsShortcuts(nil, scope: .privateWindow)
        let glance = desktopWindowsShortcuts(nil, scope: .glance)
        let close = ShortcutBinding("w", modifiers: control)
        XCTAssertEqual(regular[.closeTab], [close])
        XCTAssertEqual(regular[.closeRecentTab], [])
        XCTAssertEqual(recent[.closeRecentTab], [close])
        XCTAssertEqual(recent[.closeTab], [])
        XCTAssertEqual(privateWindow[.pinTab], [])
        XCTAssertEqual(privateWindow[.newDocument], [])
        XCTAssertEqual(glance[.reload], regular[.reload])
        XCTAssertEqual(regular[.copyURL], [.init("c", modifiers: control | shift)])
        XCTAssertEqual(privateWindow[.copyURL], regular[.copyURL])
        XCTAssertEqual(glance[.copyURL], [])
        XCTAssertEqual(regular[.sidebar], [.init("s", modifiers: control)])
        XCTAssertEqual(regular[.savePage], [.init("s", modifiers: control | shift)])
        for scope in DesktopShortcutScope.allCases {
            let all = desktopWindowsShortcuts(nil, scope: scope).values.flatMap { $0 }
            XCTAssertEqual(all.count, Set(all).count)
            try ShortcutCatalog.validate(
                nil,
                defaults: {
                    scope.accepts($0) ? desktopWindowsShortcutDefaults($0) : []
                })
        }
    }

    func testViewSourceMenuAndLegacyChordsShareOneOverride() throws {
        let legacy = ShortcutBinding("u", modifiers: control | (1 << 19))
        XCTAssertEqual(
            desktopWindowsShortcuts(nil, scope: .regular)[.viewSource], [.init("u", modifiers: control), legacy])
        XCTAssertEqual(BrowserCommand.viewSource.defaultBindings(on: .linux), [legacy])
        try withWorkspace { owner, _ in
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.org/source")))
            try owner.mutate {
                $0.spaces[0].tabs = [tab]
                $0.spaces[0].selectedTabID = tab.id
            }
            let plan = try XCTUnwrap(
                desktopShortcutIntent(
                    in: try XCTUnwrap(owner.snapshot), command: "viewSource", selected: tab.id.uuidString,
                    flags: 16, library: -1, isPrivate: false))
            defer { plan.deallocate() }
            let json = try JSONSerialization.jsonObject(with: Data(String(cString: plan).utf8)) as? [String: Any]
            XCTAssertEqual(json?["kind"] as? String, "pageAction")
            XCTAssertEqual(json?["command"] as? String, "viewSource")
            XCTAssertEqual(
                edit(owner, token: try catalog(owner).token, command: .viewSource, key: "k", modifiers: control), 0)
            let overrides = owner.rawSnapshot?.shortcutOverrides(for: .windows)
            XCTAssertEqual(
                desktopWindowsShortcuts(overrides, scope: .regular)[.viewSource], [.init("k", modifiers: control)])
        }
    }

    func testReaderTargetsOnlyTheLiveSelection() throws {
        try withWorkspace { owner, _ in
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "http://localhost:8080/editor")))
            try owner.mutate {
                $0.spaces[0].tabs = [tab]
                $0.spaces[0].selectedTabID = tab.id
            }
            let workspace = try XCTUnwrap(owner.snapshot)
            func intent(flags: Int32 = 16, library: Int32 = -1, privateWindow: Bool = false) throws -> [String: Any]? {
                guard
                    let text = desktopShortcutIntent(
                        in: workspace, command: "reader", selected: tab.id.uuidString, flags: flags,
                        library: library, isPrivate: privateWindow)
                else { return nil }
                defer { text.deallocate() }
                return try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
            }
            let plan = try XCTUnwrap(intent())
            XCTAssertEqual(plan["kind"] as? String, "reader")
            XCTAssertEqual(plan["id"] as? String, tab.id.uuidString)
            XCTAssertNil(try intent(flags: 0))
            XCTAssertNil(try intent(flags: 17))
            XCTAssertNil(try intent(library: 3))
            XCTAssertEqual(try intent(privateWindow: true)?["id"] as? String, tab.id.uuidString)
            XCTAssertEqual(desktopWindowsShortcuts(nil, scope: .regular)[.reader], [])
            XCTAssertEqual(
                edit(owner, token: try catalog(owner).token, command: .reader, key: "k", modifiers: control), 0)
            let overrides = owner.rawSnapshot?.shortcutOverrides(for: .windows)
            for scope in DesktopShortcutScope.allCases {
                XCTAssertEqual(
                    desktopWindowsShortcuts(overrides, scope: scope)[.reader],
                    scope == .regular || scope == .privateWindow ? [ShortcutBinding("k", modifiers: control)] : [])
            }
        }
    }

    func testDeveloperModeTargetsOnlyTheLiveRegularSelection() throws {
        try withWorkspace { owner, _ in
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "http://localhost:8080/editor")))
            try owner.mutate {
                $0.spaces[0].tabs = [tab]
                $0.spaces[0].selectedTabID = tab.id
            }
            let workspace = try XCTUnwrap(owner.snapshot)
            func intent(flags: Int32 = 16, library: Int32 = -1, privateWindow: Bool = false) throws -> [String: Any]? {
                guard
                    let text = desktopShortcutIntent(
                        in: workspace, command: "developerMode", selected: tab.id.uuidString, flags: flags,
                        library: library, isPrivate: privateWindow)
                else { return nil }
                defer { text.deallocate() }
                return try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
            }
            let plan = try XCTUnwrap(intent())
            XCTAssertEqual(plan["kind"] as? String, "developerMode")
            XCTAssertEqual(plan["id"] as? String, tab.id.uuidString)
            XCTAssertNil(try intent(flags: 0))
            XCTAssertNil(try intent(flags: 17))
            XCTAssertNil(try intent(library: 3))
            XCTAssertNil(try intent(privateWindow: true))
            XCTAssertEqual(
                desktopWindowsShortcuts(nil, scope: .regular)[.developerMode],
                [ShortcutBinding("d", modifiers: control | (1 << 19))])
            XCTAssertEqual(
                edit(owner, token: try catalog(owner).token, command: .developerMode, key: "k", modifiers: control), 0)
            let overrides = owner.rawSnapshot?.shortcutOverrides(for: .windows)
            for scope in DesktopShortcutScope.allCases {
                XCTAssertEqual(
                    desktopWindowsShortcuts(overrides, scope: scope)[.developerMode],
                    scope == .regular ? [ShortcutBinding("k", modifiers: control)] : [])
            }
        }
    }

    func testClearArchiveRequiresRegularOwnerAndDoesNotMutateOnRequest() throws {
        try withWorkspace { owner, _ in
            XCTAssertEqual(
                edit(owner, token: try catalog(owner).token, command: .clearArchive, key: "k", modifiers: control), 0)
            let overrides = owner.rawSnapshot?.shortcutOverrides(for: .windows)
            for scope in DesktopShortcutScope.allCases {
                XCTAssertEqual(desktopWindowsShortcuts(nil, scope: scope)[.clearArchive], [])
                XCTAssertEqual(
                    desktopWindowsShortcuts(overrides, scope: scope)[.clearArchive],
                    scope == .regular ? [ShortcutBinding("k", modifiers: control)] : [])
            }
            func intent(flags: Int32 = 0, library: Int32 = -1, isPrivate: Bool = false) throws -> String? {
                let workspace = try XCTUnwrap(owner.snapshot)
                guard
                    let text = desktopShortcutIntent(
                        in: workspace, command: "clearArchive",
                        selected: workspace.spaces[0].selectedTabID?.uuidString ?? "",
                        flags: flags, library: library, isPrivate: isPrivate)
                else { return nil }
                defer { text.deallocate() }
                let object = try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
                return object?["kind"] as? String
            }
            XCTAssertNil(try intent())
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://closed.test/")))
            try owner.mutate {
                $0.archivedTabs = [ArchivedTab(tab: tab, spaceID: $0.spaces[0].id, profileID: $0.profiles[0].id)]
            }
            let before = owner.rawSnapshot
            XCTAssertEqual(try intent(), "clearArchive")
            XCTAssertEqual(try intent(library: 3), "clearArchive")
            XCTAssertNil(try intent(library: 0))
            XCTAssertNil(try intent(flags: 1))
            XCTAssertNil(try intent(isPrivate: true))
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testClearArchiveCommitsAllProfilesOnlyAtExpectedRevision() throws {
        try withWorkspace { owner, path in
            let primary = try XCTUnwrap(owner.rawSnapshot?.profiles.first)
            let space = try XCTUnwrap(owner.rawSnapshot?.spaces.first?.id)
            let other = AvenProfile(name: "Other")
            let url = try XCTUnwrap(URL(string: "https://archive.example.test/"))
            let first = ArchivedTab(tab: AvenTab(url: url), spaceID: space, profileID: primary.id)
            let second = ArchivedTab(tab: AvenTab(url: url), spaceID: space, profileID: other.id)
            var pin = AvenTab(url: url)
            pin.pinned = true
            pin.pinnedURL = url
            let navigation = try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://archive.example.test/before", url.absoluteString], "selectedIndex": 1,
                ]))
            try owner.mutate {
                $0.profiles.append(other)
                $0.spaces[0].tabs = [pin]
                $0.spaces[0].selectedTabID = pin.id
                $0.archivedTabs = [first]
                $0.tabNavigation = [pin.id: navigation, first.tab.id: navigation]
            }
            func clear(_ revision: UInt64) throws {
                _ = try owner.applySpacesManager(
                    in: nil, revision: revision, rows: revision, operation: .clearArchive, space: space,
                    row: nil, target: nil, text: "")
            }
            XCTAssertEqual(DesktopSpacesManagerOperation.replaceWebsiteProfile.rawValue, 21)
            XCTAssertEqual(DesktopSpacesManagerOperation.clearArchive.rawValue, 22)
            let stale = owner.revision
            try owner.mutate { $0.archivedTabs?.append(second) }
            let before = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertThrowsError(try clear(stale))
            XCTAssertEqual(owner.rawSnapshot, before)
            try clear(owner.revision)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertTrue((saved.archivedTabs ?? []).isEmpty)
            XCTAssertEqual(saved.spaces, before.spaces)
            XCTAssertEqual(saved.profiles, before.profiles)
            XCTAssertEqual(saved.tabNavigation, [pin.id: navigation])
            XCTAssertThrowsError(try clear(owner.revision))
        }
    }

    func testTabActionsSupportCustomBindingsOnlyInEligibleWindows() throws {
        try withWorkspace { owner, _ in
            for (command, key) in [(BrowserCommand.muteTab, "k"), (.replacePin, "y"), (.resetSpacePins, "q")] {
                let binding = ShortcutBinding(key, modifiers: control | (1 << 19))
                XCTAssertEqual(
                    edit(
                        owner, token: try catalog(owner).token, command: command,
                        key: key, modifiers: binding.modifiers), 0)
                for scope in DesktopShortcutScope.allCases {
                    let allowed = scope == .regular || (scope == .privateWindow && command == .muteTab)
                    XCTAssertEqual(scope.accepts(command), allowed)
                    XCTAssertEqual(desktopWindowsShortcuts(nil, scope: scope)[command], [])
                    let overrides = owner.rawSnapshot?.shortcutOverrides(for: .windows)
                    XCTAssertEqual(desktopWindowsShortcuts(overrides, scope: scope)[command], allowed ? [binding] : [])
                }
                XCTAssertEqual(edit(owner, token: try catalog(owner).token, action: 1, command: command), 0)
                let disabled = owner.rawSnapshot?.shortcutOverrides(for: .windows)
                XCTAssertEqual(desktopWindowsShortcuts(disabled, scope: .regular)[command], [])
            }
        }
    }

    func testResetSpacePinsShortcutTargetsTheSelectedSpaceEvenWithOnlySleepingPins() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        var pin = AvenTab(url: url)
        func intent(selected: String = "", flags: Int32 = 0, isPrivate: Bool = false) throws -> String? {
            guard
                let text = desktopShortcutIntent(
                    in: workspace, command: "resetSpacePins", selected: selected,
                    flags: flags, library: -1, isPrivate: isPrivate)
            else { return nil }
            defer { text.deallocate() }
            let result = try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
            XCTAssertEqual(result?["kind"] as? String, "resetPins")
            return result?["id"] as? String
        }
        XCTAssertNil(try intent())
        pin.pinned = true
        pin.essential = true
        pin.pinnedURL = url
        workspace.spaces[0].tabs = [pin]
        XCTAssertEqual(try intent(), workspace.spaces[0].id.uuidString)
        XCTAssertNil(try intent(flags: 1))
        XCTAssertNil(try intent(isPrivate: true))
        let ordinary = AvenTab(url: url)
        workspace.spaces[0].tabs.append(ordinary)
        workspace.spaces[0].selectedTabID = ordinary.id
        XCTAssertNil(try intent(selected: pin.id.uuidString))
        XCTAssertEqual(try intent(selected: ordinary.id.uuidString, flags: 16), workspace.spaces[0].id.uuidString)
        workspace.spaces[0].tabs = [ordinary]
        XCTAssertNil(try intent(selected: ordinary.id.uuidString, flags: 16))
    }

    func testTabActionsRequireAnEligibleLiveSelection() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/current?q=1#part"))
        var tab = AvenTab(url: url, title: "Current")
        var workspace = Workspace()
        workspace.spaces[0].selectedTabID = tab.id
        func intent(
            _ command: BrowserCommand, flags: Int32 = 16, library: Int32 = -1,
            isPrivate: Bool = false, selected: UUID? = nil
        ) throws -> [String: Any]? {
            workspace.spaces[0].tabs = [tab]
            guard
                let text = desktopShortcutIntent(
                    in: workspace, command: command.rawValue, selected: (selected ?? tab.id).uuidString,
                    flags: flags, library: library, isPrivate: isPrivate)
            else { return nil }
            defer { text.deallocate() }
            return try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
        }
        XCTAssertNil(try intent(.replacePin))
        XCTAssertEqual(try intent(.muteTab, isPrivate: true)?["kind"] as? String, "tabAction")
        tab.pinned = true
        tab.pinnedURL = url
        XCTAssertNil(try intent(.replacePin))
        tab.pinnedURL = URL(string: "https://example.test/home")
        XCTAssertNil(try intent(.replacePin, isPrivate: true))
        for command in [BrowserCommand.muteTab, .replacePin] {
            XCTAssertEqual(try intent(command)?["id"] as? String, tab.id.uuidString)
            XCTAssertNil(try intent(command, flags: 0))
            XCTAssertNil(try intent(command, flags: 17))
            XCTAssertNil(try intent(command, library: 0))
            XCTAssertNil(try intent(command, selected: UUID()))
        }
        tab.essential = true
        XCTAssertEqual(try intent(.replacePin)?["address"] as? String, url.absoluteString)
        tab.pendingWebNavigation = true
        XCTAssertNil(try intent(.replacePin))
    }

    func testSharePageUsesTheSelectedLiveTabAndAssignedBinding() throws {
        let binding = ShortcutBinding("k", modifiers: control)
        try withWorkspace { owner, _ in
            XCTAssertEqual(
                edit(
                    owner, token: try catalog(owner).token, command: .sharePage,
                    key: binding.key, modifiers: binding.modifiers), 0)
            for scope in DesktopShortcutScope.allCases {
                let available = scope == .regular
                XCTAssertEqual(scope.accepts(.sharePage), available)
                XCTAssertEqual(desktopWindowsShortcuts(nil, scope: scope)[.sharePage], [])
                let shortcuts = desktopWindowsShortcuts(
                    owner.rawSnapshot?.shortcutOverrides(for: .windows), scope: scope)
                XCTAssertEqual(shortcuts[.sharePage], available ? [binding] : [])
            }
        }
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/post?x=1#part"))
        let tab = AvenTab(url: url, title: "Current page")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        for isPrivate in [false, true] {
            func intent(_ flags: Int32, library: Int32 = -1, selected: UUID = tab.id) throws -> [String: Any]? {
                guard
                    let text = desktopShortcutIntent(
                        in: workspace, command: "sharePage", selected: selected.uuidString,
                        flags: flags, library: library, isPrivate: isPrivate)
                else { return nil }
                defer { text.deallocate() }
                return try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
            }
            if isPrivate {
                XCTAssertNil(try intent(16))
                continue
            }
            let page = try XCTUnwrap(intent(16))
            XCTAssertEqual(page["kind"] as? String, "sharePage")
            XCTAssertEqual(page["address"] as? String, url.absoluteString)
            XCTAssertEqual(page["id"] as? String, tab.id.uuidString)
            XCTAssertNil(try intent(0))
            XCTAssertNil(try intent(17))
            XCTAssertNil(try intent(16, library: 0))
            XCTAssertNil(try intent(16, selected: UUID()))
        }
    }

    func testPasteAsTabResolutionUsesTheSelectedSearchEngine() {
        for engine in SearchEngine.allCases {
            XCTAssertEqual(
                desktopNavigation("  stable test phrase  ", searchEngine: engine),
                .search(engine.url("stable test phrase")))
            XCTAssertNil(desktopNavigation("   ", searchEngine: engine))
            XCTAssertNil(desktopNavigation("javascript:void(0)", searchEngine: engine))
            XCTAssertNil(desktopNavigation("mailto:test@example.test", searchEngine: engine))
        }
    }

    func testPasteAsTabUsesBrowserOwnersAndRespectsEditors() throws {
        let binding = ShortcutBinding("v", modifiers: control | (1 << 19))
        for scope in DesktopShortcutScope.allCases {
            let defaults = desktopWindowsShortcuts(nil, scope: scope)
            let supported = scope == .regular || scope == .privateWindow
            XCTAssertEqual(defaults[.pasteAsTab], supported ? [binding] : [])
            XCTAssertEqual(scope.accepts(.pasteAsTab), supported)
        }
        let workspace = Workspace()
        let selected = workspace.spaces[0].selectedTabID?.uuidString ?? ""
        for isPrivate in [false, true] {
            func paste(flags: Int32 = 0, library: Int32 = -1) throws -> String? {
                guard
                    let text = desktopShortcutIntent(
                        in: workspace, command: "pasteAsTab", selected: selected,
                        flags: flags, library: library, isPrivate: isPrivate)
                else { return nil }
                defer { text.deallocate() }
                let data = Data(String(cString: text).utf8)
                return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["kind"] as? String
            }
            XCTAssertEqual(try paste(), "pasteAsTab")
            XCTAssertNil(try paste(flags: 1))
            XCTAssertNil(try paste(library: 0))
        }
        try withWorkspace { owner, _ in
            XCTAssertEqual(edit(owner, token: try catalog(owner).token, action: 1, command: .pasteAsTab), 0)
            for scope in [DesktopShortcutScope.regular, .privateWindow] {
                let overrides = owner.rawSnapshot?.shortcutOverrides(for: .windows)
                XCTAssertEqual(desktopWindowsShortcuts(overrides, scope: scope)[.pasteAsTab], [])
            }
        }
    }

    func testFormattedLinkBindingsAndPrivateOverride() throws {
        let markdown = ShortcutBinding("c", modifiers: control | shift | (1 << 19))
        for scope in DesktopShortcutScope.allCases {
            let defaults = desktopWindowsShortcuts(nil, scope: scope)
            let supported = scope == .regular || scope == .privateWindow
            XCTAssertEqual(defaults[.copyMarkdown], supported ? [markdown] : [])
            XCTAssertEqual(defaults[.copyQuote], [])
            XCTAssertEqual(scope.accepts(.copyQuote), supported)
        }
        try withWorkspace { owner, _ in
            let binding = ShortcutBinding("k", modifiers: control)
            XCTAssertEqual(
                edit(
                    owner, token: try catalog(owner).token, command: .copyQuote,
                    key: binding.key, modifiers: binding.modifiers), 0)
            for scope in [DesktopShortcutScope.regular, .privateWindow] {
                let shortcuts = desktopWindowsShortcuts(
                    owner.rawSnapshot?.shortcutOverrides(for: .windows), scope: scope)
                XCTAssertEqual(shortcuts[.copyQuote], [binding])
                XCTAssertEqual(shortcuts[.copyMarkdown], [markdown])
                XCTAssertEqual(shortcuts[.copyURL], [.init("c", modifiers: control | shift)])
            }
        }
    }

    func testFormattedLinkUsesSelectedTitleAndLiveAddressOnly() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/path_(v2)?q=(x)#part"))
        var tab = AvenTab(url: url, title: "Original")
        tab.customTitle = #"A [B] \ C"#
        workspace.spaces[0].tabs = [AvenTab(url: url, title: "Other"), tab]
        workspace.spaces[0].selectedTabID = tab.id
        func intent(_ command: String, privateWindow: Bool, flags: Int32 = 16, library: Int32 = -1) throws -> [String:
            Any]?
        {
            guard
                let text = desktopShortcutIntent(
                    in: workspace, command: command, selected: tab.id.uuidString,
                    flags: flags, library: library, isPrivate: privateWindow)
            else { return nil }
            defer { text.deallocate() }
            return try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
        }
        for isPrivate in [false, true] {
            let markdown = try XCTUnwrap(intent("copyMarkdown", privateWindow: isPrivate))
            XCTAssertEqual(markdown["kind"] as? String, "copyFormattedLink")
            XCTAssertEqual(markdown["address"] as? String, url.absoluteString)
            XCTAssertEqual(
                markdown["value"] as? String, #"[A \[B\] \\ C](https://example.test/path_%28v2%29?q=%28x%29#part)"#)
            let quote = try XCTUnwrap(intent("copyQuote", privateWindow: isPrivate))
            XCTAssertEqual(quote["value"] as? String, "> \(tab.displayTitle)\n\(url.absoluteString)")
            XCTAssertNil(try intent("copyMarkdown", privateWindow: isPrivate, flags: 0))
            XCTAssertNil(try intent("copyQuote", privateWindow: isPrivate, flags: 17))
            XCTAssertNil(try intent("copyMarkdown", privateWindow: isPrivate, library: 0))
        }
    }

    func testWindowsScopeAndControlKeyLabels() {
        for command in [
            BrowserCommand.newWindow, .settings, .glance, .reopenTab, .clearTabs, .duplicateTab, .history,
            .archive,
        ] {
            XCTAssertTrue(DesktopShortcutScope.regular.accepts(command))
            XCTAssertFalse(DesktopShortcutScope.privateWindow.accepts(command))
        }
        for command in [BrowserCommand.newWindow, .privateWindow, .settings, .copyURL, .find, .addSplit] {
            XCTAssertFalse(DesktopShortcutScope.glance.accepts(command))
        }
        for (key, name) in [("\r", "Enter"), ("\u{8}", "Backspace"), ("\u{F72E}", "Print Screen")] {
            XCTAssertEqual(desktopShortcutDisplay(.init(key, modifiers: control)), "Ctrl+" + name)
        }
    }

    func testFindAndSplitHintsTrackReassignmentConflictDisableAndReset() throws {
        try withWorkspace { owner, path in
            let other = ["find": ShortcutOverride(binding: .init("b", modifiers: control))]
            try owner.mutate { workspace in
                workspace.setShortcutOverrides(other, for: .macOS)
                workspace.setShortcutOverrides(other, for: .linux)
            }
            func check(_ command: BrowserCommand, _ expected: String?) throws {
                let restart = path.deletingLastPathComponent().appendingPathComponent("restart.json")
                try Data(contentsOf: path).write(to: restart)
                let saved = try DesktopWorkspace(path: restart.path)
                let workspace = try XCTUnwrap(saved.snapshot)
                let overrides = workspace.shortcutOverrides(for: .windows)
                let row = try XCTUnwrap(catalog(saved).rows.first { $0.id == command.rawValue })
                XCTAssertEqual(row.bindings.map(\.display), [expected].compactMap { $0 })
                for scope in [DesktopShortcutScope.regular, .privateWindow] {
                    let effective = desktopWindowsShortcuts(overrides, scope: scope)
                    XCTAssertEqual(effective[command]?.map(desktopShortcutDisplay), [expected].compactMap { $0 })
                }
                let actions = DesktopCommandCatalog.all.actions(
                    in: workspace, space: workspace.spaces[0], isPrivate: false)
                let action = try XCTUnwrap(actions.first { $0.target == .command(command) })
                XCTAssertEqual(action.shortcut, expected)
                XCTAssertEqual(workspace.shortcutOverrides(for: .macOS), other)
                XCTAssertEqual(workspace.shortcutOverrides(for: .linux), other)
            }
            func change(_ command: BrowserCommand, _ key: String = "", action: Int32 = 0) throws -> Int32 {
                edit(
                    owner, token: try catalog(owner).token, action: action, command: command,
                    key: key, modifiers: action == 0 ? control : 0)
            }
            XCTAssertEqual(try change(.find, "k"), 0)
            XCTAssertNotEqual(try change(.addSplit, "k"), 0)
            try check(.find, "Ctrl+K")
            try check(.addSplit, "Ctrl+Shift+=")
            XCTAssertEqual(try change(.addSplit, "f"), 0)
            try check(.addSplit, "Ctrl+F")
            XCTAssertNotEqual(try change(.find, action: 2), 0)
            try check(.find, "Ctrl+K")
            XCTAssertEqual(try change(.addSplit, action: 1), 0)
            try check(.addSplit, nil)
            XCTAssertEqual(try change(.find, action: 2), 0)
            try check(.find, "Ctrl+F")
            XCTAssertEqual(try change(.addSplit, action: 3), 0)
            try check(.addSplit, "Ctrl+Shift+=")
        }
    }

    func testPrivateCopyUsesTheSharedOverrideDisableAndReset() throws {
        try withWorkspace { owner, _ in
            let binding = ShortcutBinding("k", modifiers: control)
            XCTAssertEqual(
                edit(
                    owner, token: try catalog(owner).token, command: .copyURL,
                    key: binding.key, modifiers: binding.modifiers), 0)
            for scope in [DesktopShortcutScope.regular, .privateWindow] {
                XCTAssertEqual(
                    desktopWindowsShortcuts(owner.rawSnapshot?.shortcutOverrides(for: .windows), scope: scope)[
                        .copyURL],
                    [binding])
            }
            XCTAssertEqual(edit(owner, token: try catalog(owner).token, action: 1, command: .copyURL), 0)
            XCTAssertEqual(
                desktopWindowsShortcuts(owner.rawSnapshot?.shortcutOverrides(for: .windows), scope: .privateWindow)[
                    .copyURL], [])
            XCTAssertEqual(edit(owner, token: try catalog(owner).token, action: 2, command: .copyURL), 0)
            XCTAssertEqual(
                desktopWindowsShortcuts(owner.rawSnapshot?.shortcutOverrides(for: .windows), scope: .privateWindow)[
                    .copyURL],
                [.init("c", modifiers: control | shift)])
        }
    }

    func testRecordingNormalizationDisableResetAndPersistenceUseExistingKeysAndBits() throws {
        try withWorkspace { owner, path in
            let original = owner.rawSnapshot?.spaces
            var value = try catalog(owner)
            XCTAssertEqual(edit(owner, token: value.token, key: "?", modifiers: control), 0)
            let binding = try XCTUnwrap(owner.rawSnapshot?.shortcutOverrides(for: .windows)?["settings"]?.binding)
            XCTAssertEqual(binding.key, "/")
            XCTAssertEqual(binding.modifiers, control | shift)
            XCTAssertEqual(desktopShortcutDisplay(binding), "Ctrl+Shift+/")
            value = try catalog(owner)
            XCTAssertTrue(value.customized)
            XCTAssertEqual(edit(owner, token: value.token, action: 1), 0)
            XCTAssertNotNil(owner.rawSnapshot?.shortcutOverrides(for: .windows)?["settings"])
            XCTAssertNil(owner.rawSnapshot?.shortcutOverrides(for: .windows)?["settings"]?.binding)
            value = try catalog(owner)
            XCTAssertEqual(edit(owner, token: value.token, action: 2), 0)
            XCTAssertTrue(owner.rawSnapshot?.shortcutOverrides(for: .windows)?.isEmpty != false)
            XCTAssertEqual(owner.rawSnapshot?.spaces, original)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertTrue(saved.shortcutOverrides(for: .windows)?.isEmpty != false)
        }
    }

    func testConflictAndConflictingResetKeepPreviousBindingsAndSavedBytes() throws {
        try withWorkspace { owner, path in
            var value = try catalog(owner)
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(edit(owner, token: value.token, key: "t", modifiers: control), 0)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(edit(owner, token: value.token, action: 1, command: .newTab), 0)
            value = try catalog(owner)
            XCTAssertEqual(edit(owner, token: value.token, command: .settings, key: "t", modifiers: control), 0)
            value = try catalog(owner)
            let snapshot = owner.rawSnapshot
            let bytes = try Data(contentsOf: path)
            XCTAssertNotEqual(edit(owner, token: value.token, action: 2, command: .newTab), 0)
            XCTAssertEqual(owner.rawSnapshot, snapshot)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            XCTAssertEqual(edit(owner, token: value.token, action: 3), 0)
            XCTAssertTrue(owner.rawSnapshot?.shortcutOverrides(for: .windows)?.isEmpty != false)
        }
    }

    func testStaleInvalidEscapeAndUnavailableEditsNeverChangeTheWorkspace() throws {
        try withWorkspace { owner, path in
            let old = try catalog(owner)
            XCTAssertEqual(edit(owner, token: old.token, key: "j", modifiers: control | shift | (1 << 19)), 0)
            let value = try catalog(owner)
            let snapshot = owner.rawSnapshot
            let bytes = try Data(contentsOf: path)
            XCTAssertNotEqual(edit(owner, token: old.token, action: 1), 0)
            XCTAssertNotEqual(edit(owner, token: value.token, key: "a"), 0)
            XCTAssertNotEqual(edit(owner, token: value.token, key: "\u{1B}"), 0)
            XCTAssertNotEqual(edit(owner, token: value.token, key: "a", modifiers: UInt.max), 0)
            XCTAssertNotEqual(edit(owner, token: value.token, command: .hideOthers, key: "a", modifiers: control), 0)
            XCTAssertEqual(owner.rawSnapshot, snapshot)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
        }
    }

    func testFailedSavePreservesBindingsAndScopeEffectsAndSavedBindingReloads() throws {
        try withWorkspace { owner, path in
            let value = try catalog(owner)
            XCTAssertEqual(
                edit(owner, token: value.token, command: .reload, key: "k", modifiers: control | shift | (1 << 19)), 0)
            let restartPath = path.deletingLastPathComponent().appendingPathComponent("restart.json")
            try FileManager.default.copyItem(at: path, to: restartPath)
            let restarted = try DesktopWorkspace(path: restartPath.path)
            for scope in [DesktopShortcutScope.regular, .privateWindow, .glance] {
                XCTAssertEqual(
                    desktopWindowsShortcuts(restarted.rawSnapshot?.shortcutOverrides(for: .windows), scope: scope)[
                        .reload],
                    [.init("k", modifiers: control | shift | (1 << 19))])
            }
            let current = try catalog(owner)
            let snapshot = owner.rawSnapshot
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertNotEqual(edit(owner, token: current.token, action: 1, command: .reload), 0)
            XCTAssertEqual(owner.rawSnapshot, snapshot)
        }
    }
    func testSharedIntentUsesExactSelectedTabAndPrivateSessionWithoutSaving() throws {
        try withWorkspace { owner, path in
            let first = AvenTab(url: try XCTUnwrap(URL(string: "https://first.test/")))
            let second = AvenTab(url: try XCTUnwrap(URL(string: "https://second.test/")))
            try owner.mutate { workspace in
                workspace.spaces[0].tabs = [first, second]
                workspace.spaces[0].selectedTabID = first.id
            }
            let original = owner.rawSnapshot
            let bytes = try Data(contentsOf: path)
            func intent(_ command: String, selected: String, flags: Int32 = 0) throws -> [String: Any]? {
                let pointer = command.withCString { command in
                    selected.withCString { selected in
                        desktopWorkspaceShortcutIntent(
                            Unmanaged.passUnretained(owner).toOpaque(), nil, command, selected, flags, -1)
                    }
                }
                defer { disposeString(pointer) }
                return try pointer.map {
                    try JSONSerialization.jsonObject(with: Data(String(cString: $0).utf8)) as? [String: Any]
                } ?? nil
            }
            let next = try XCTUnwrap(intent("nextTab", selected: first.id.uuidString))
            XCTAssertEqual(next["kind"] as? String, "selectTab")
            XCTAssertEqual(next["id"] as? String, second.id.uuidString)
            XCTAssertEqual(try intent("addSplit", selected: first.id.uuidString)?["kind"] as? String, "none")
            XCTAssertEqual(
                try intent("addSplit", selected: first.id.uuidString, flags: 4)?["kind"] as? String, "commandBar")
            XCTAssertNil(try intent("nextTab", selected: second.id.uuidString))
            let privateWindow = try DesktopPrivateWindow(owner: owner, source: try XCTUnwrap(owner.snapshot))
            let privateSpace = try XCTUnwrap(privateWindow.snapshot?.spaces.first)
            let privateTab = try XCTUnwrap(
                privateWindow.apply(
                    .addTab, id: privateSpace.id.uuidString, value: "https://private.test/", argument: ""))
            func privateIntent(_ command: String, generation: UUID) -> UnsafeMutablePointer<CChar>? {
                generation.uuidString.withCString { generation in
                    command.withCString { command in
                        privateTab.uuidString.withCString { selected in
                            desktopPrivateShortcutIntent(
                                Unmanaged.passUnretained(privateWindow).toOpaque(), generation, command, selected, 16,
                                -1)
                        }
                    }
                }
            }
            XCTAssertNil(privateIntent("newDocument", generation: privateWindow.generation))
            XCTAssertNil(privateIntent("pinTab", generation: privateWindow.generation))
            XCTAssertNil(privateIntent("reload", generation: UUID()))
            XCTAssertNil(privateIntent("reader", generation: UUID()))
            XCTAssertNil(try intent("reader", selected: second.id.uuidString, flags: 16))
            let reader = try XCTUnwrap(privateIntent("reader", generation: privateWindow.generation))
            defer { disposeString(reader) }
            let result = try JSONSerialization.jsonObject(with: Data(String(cString: reader).utf8)) as? [String: Any]
            XCTAssertEqual(result?["id"] as? String, privateTab.uuidString)
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
        }
    }

    func testPureNormalizerAndDefaultAliasProjectionUseTheSameSavedEncoding() throws {
        try withWorkspace { owner, _ in
            var modifiers: UInt64 = 99
            let normalized = "?".withCString { normalizeDesktopShortcut($0, UInt64(control), &modifiers) }
            defer { disposeString(normalized) }
            XCTAssertEqual(normalized.map { String(cString: $0) }, "/")
            XCTAssertEqual(modifiers, UInt64(control | shift))
            modifiers = 99
            XCTAssertNil("ab".withCString { normalizeDesktopShortcut($0, UInt64(control), &modifiers) })
            XCTAssertEqual(modifiers, 99)
            let current = try catalog(owner)
            XCTAssertEqual(
                edit(owner, token: current.token, command: .reload, key: "k", modifiers: control | shift | (1 << 19)), 0
            )
            final class Bindings { var values = [(String, String, UInt64)]() }
            func bindings(_ scope: Int32) -> [(String, String, UInt64)] {
                let state = Bindings()
                XCTAssertEqual(
                    visitDesktopShortcuts(
                        Unmanaged.passUnretained(owner).toOpaque(), scope,
                        Unmanaged.passUnretained(state).toOpaque(),
                        { context, command, key, modifiers in
                            guard let context else { return }
                            Unmanaged<Bindings>.fromOpaque(context).takeUnretainedValue().values.append(
                                (String(cString: command), String(cString: key), modifiers))
                        }), 0)
                return state.values
            }
            XCTAssertEqual(bindings(0).first { $0.0 == "reload" }?.1, "k")
            XCTAssertEqual(bindings(4).first { $0.0 == "reload" }?.1, "r")
            XCTAssertEqual(bindings(2).first { $0.0 == "reload" }?.1, "k")
            XCTAssertEqual(bindings(6).first { $0.0 == "reload" }?.1, "r")
        }
    }

}
