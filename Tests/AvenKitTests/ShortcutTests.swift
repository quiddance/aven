import AppKit
import enum AvenCore.WorkspaceRestorePolicy
import enum AvenCore.WorkspaceSnapshot
import XCTest
@testable import AvenKit

@MainActor
private func withShortcutStore(_ body: (AvenStore, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let state = directory.appendingPathComponent("workspace.json")
    try body(AvenStore(engine: nil, stateURL: state), state)
}

final class ShortcutTests: XCTestCase {
    func testMobileOnlyCommandsDoNotClaimOrReplaceMacShortcuts() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                let prior: [String: ShortcutOverride] = [
                    "moveTabUp": .init(binding: ShortcutBinding("t")),
                    "moveTabDown": .init(binding: ShortcutBinding("r")),
                    "focusBrowserToolbar": .init(binding: ShortcutBinding("e")),
                ]
                store.workspace.shortcutOverrides = prior
                XCTAssertEqual(store.shortcuts(for: .newTab), [ShortcutBinding("t")])
                XCTAssertEqual(store.shortcuts(for: .reload).first, ShortcutBinding("r"))
                for command in [BrowserCommand.moveTabUp, .moveTabDown, .focusBrowserToolbar] {
                    XCTAssertTrue(command.bindings(overrides: prior).isEmpty)
                    XCTAssertTrue(store.shortcuts(for: command).isEmpty)
                    XCTAssertThrowsError(try store.setShortcut(command, binding: ShortcutBinding("e"))) {
                        XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
                    }
                    XCTAssertThrowsError(try store.resetShortcut(command)) {
                        XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
                    }
                }

                try store.setShortcut(.newTab, binding: ShortcutBinding("t"))
                let reloaded = AvenStore(engine: nil, stateURL: state)
                for (name, override) in prior {
                    XCTAssertEqual(reloaded.workspace.shortcutOverrides?[name], override)
                }
                XCTAssertEqual(reloaded.shortcuts(for: .newTab), [ShortcutBinding("t")])
            }
        }
    }

    func testMobileRecentTabReturnIsUnavailableInMacShortcutSettings() async throws {
        try await MainActor.run {
            try withShortcutStore { store, _ in
                let binding = ShortcutBinding("t")
                let openCommand = BrowserCommand.openRecentTab.rawValue
                let overrides = [openCommand: ShortcutOverride(binding: binding)]
                store.workspace.shortcutOverrides = overrides
                let resolved = ShortcutCatalog.resolve(overrides)
                XCTAssertNil(resolved[.openRecentTab])
                XCTAssertEqual(resolved[.newTab], [binding])
                XCTAssertTrue(BrowserCommand.openRecentTab.bindings(overrides: overrides).isEmpty)

                let workspace = store.workspace
                let commands = workspace.matchingShortcuts("", bindings: resolved, display: \.display)
                XCTAssertFalse(commands.contains(.openRecentTab))
                XCTAssertTrue(commands.contains(.dismissFeature))
                XCTAssertTrue(commands.contains(.closeRecentTab))
                XCTAssertFalse(
                    workspace.matchingShortcuts("open highlighted tab", bindings: resolved, display: \.display)
                        .contains(.openRecentTab))
                XCTAssertThrowsError(try store.setShortcut(.openRecentTab, binding: binding)) {
                    XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
                }
                let edited = ShortcutBinding("x", .control)
                try store.setShortcut(.closeRecentTab, binding: edited)
                XCTAssertEqual(store.shortcuts(for: .closeRecentTab), [edited])
                XCTAssertEqual(store.workspace.shortcutOverrides?[openCommand], overrides[openCommand])
            }
        }
    }

    func testDeveloperModeFollowsLoopbackAndCanBeOverriddenPerTab() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                for address in [
                    "http://localhost:5173/", "https://app.localhost./", "http://127.0.0.2/", "http://[::1]/",
                ] {
                    XCTAssertTrue(AvenStore.isLocalDevelopmentURL(try XCTUnwrap(URL(string: address))), address)
                }
                for address in [
                    "https://localhost.example/", "http://192.168.1.1/", "file:///localhost", "https://example.com/",
                ] {
                    XCTAssertFalse(AvenStore.isLocalDevelopmentURL(try XCTUnwrap(URL(string: address))), address)
                }
                XCTAssertEqual(store.shortcuts(for: .developerMode), [.init("d", .control)])
                store.navigate("http://localhost:5173/")
                let local = try XCTUnwrap(store.selectedTab?.id)
                XCTAssertTrue(store.developerMode)
                store.performCommand(.developerMode)
                XCTAssertFalse(store.developerMode)
                store.navigate("https://example.com/")
                XCTAssertFalse(store.developerMode)
                store.performCommand(.developerMode)
                XCTAssertTrue(store.developerMode)
                store.selectTab(local)
                XCTAssertFalse(store.developerMode)
                let rebound = ShortcutBinding("d", [.control, .option])
                try store.setShortcut(.developerMode, binding: rebound)
                XCTAssertEqual(AvenStore(engine: nil, stateURL: state).shortcuts(for: .developerMode), [rebound])
            }
        }
    }

    func testDismissalUsesOneBindingAndOnlyClosesTheFrontFeature() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/kept")
                let tab = store.selectedTab?.id
                XCTAssertEqual(store.shortcuts(for: .dismissFeature), [.escape])
                let custom = ShortcutBinding("\u{1B}", .control)
                try store.setShortcut(.dismissFeature, binding: custom)
                XCTAssertEqual(AvenStore(engine: nil, stateURL: state).shortcuts(for: .dismissFeature), [custom])
                XCTAssertThrowsError(try store.setShortcut(.newTab, binding: .escape))

                store.findPresented = true
                store.librarySection = .downloads
                store.commandBarPresented = true
                XCTAssertTrue(store.dismissActiveFeature())
                XCTAssertFalse(store.commandBarPresented)
                XCTAssertEqual(store.librarySection, .downloads)
                XCTAssertTrue(store.dismissActiveFeature())
                XCTAssertNil(store.librarySection)
                XCTAssertTrue(store.findPresented)
                XCTAssertTrue(store.dismissActiveFeature())
                XCTAssertFalse(store.findPresented)
                XCTAssertFalse(store.dismissActiveFeature())
                XCTAssertEqual(store.selectedTab?.id, tab)
                try store.setShortcut(.dismissFeature, binding: nil)
                XCTAssertTrue(store.shortcuts(for: .dismissFeature).isEmpty)
                try store.resetShortcut(.dismissFeature)
                XCTAssertEqual(store.shortcuts(for: .dismissFeature), [.escape])
            }
        }
    }

    func testExistingControlWOverrideSurvivesTheNewSwitcherDefault() async throws {
        try await MainActor.run {
            try withShortcutStore { store, _ in
                let oldBinding = ShortcutBinding("w", .control)
                store.workspace.shortcutOverrides = [BrowserCommand.newTab.rawValue: .init(binding: oldBinding)]
                XCTAssertEqual(store.shortcuts(for: .newTab), [oldBinding])
                XCTAssertTrue(store.shortcuts(for: .closeRecentTab).isEmpty)
                try store.setShortcut(.dismissFeature, binding: .init("x", .control))
                XCTAssertEqual(store.shortcuts(for: .newTab), [oldBinding])
                XCTAssertThrowsError(try store.resetShortcut(.closeRecentTab)) {
                    XCTAssertEqual($0 as? ShortcutError, .conflict(.newTab))
                }
            }
        }
    }

    func testMenuEditorsAndClearingArchivePreserveTheOpenWorkspace() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/archived")
                store.closeTab(store.selectedTab!.id)
                store.navigate("https://example.com/kept")
                let spaces = store.workspace.spaces
                let oldRename = ShortcutBinding("e", [.command, .option, .control])
                let resolved = ShortcutCatalog.resolve(["renameSpace": .init(binding: oldRename)])
                XCTAssertEqual(resolved[.editSpace], [oldRename])
                for command in [BrowserCommand.editSpace] + BrowserCommand.legacySpaceEditorCommands {
                    store.performCommand(command)
                    XCTAssertEqual(store.requestedEditor, .editSpace)
                    XCTAssertEqual(store.workspace.spaces, spaces)
                }
                store.performCommand(.newProfile)
                XCTAssertEqual(store.requestedEditor, .newProfile)
                XCTAssertEqual(store.workspace.spaces, spaces)
                XCTAssertFalse(store.workspace.archivedTabs!.isEmpty)
                store.performCommand(.clearArchive)
                XCTAssertEqual(store.workspace.archivedTabs, [])
                XCTAssertEqual(store.workspace.spaces, spaces)
                XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            }
        }
    }
    func testDefaultCatalogHasUniqueValidBindingsAndPrimaryArcDefaults() throws {
        try ShortcutCatalog.validate(nil)
        let bindings = BrowserCommand.allCases.flatMap(\.defaults)
        XCTAssertTrue(bindings.allSatisfy(\.isValid))
        XCTAssertEqual(Set(bindings).count, bindings.count)
        let resolved = ShortcutCatalog.resolve(nil)
        for command in BrowserCommand.catalogCommands {
            XCTAssertEqual(resolved[command], command.defaults, command.rawValue)
        }
        let primary: [BrowserCommand: ShortcutBinding] = [
            .newTab: .init("t"), .openLocation: .init("l"), .closeTab: .init("w"),
            .reopenTab: .init("t", [.command, .shift]), .closeWindow: .init("w", [.command, .shift]),
            .privateWindow: .init("n", [.command, .shift]), .pinTab: .init("d"),
            .sidebar: .init("s"), .library: .init("l", [.command, .shift]),
            .clearTabs: .init("k", [.command, .shift]), .downloads: .init("j", [.command, .shift]),
            .recentTab: .init("\t", .control), .previousRecentTab: .init("\t", [.control, .shift]),
            .nextTab: .init("\u{F701}", [.command, .option]),
            .previousTab: .init("\u{F700}", [.command, .option]),
            .nextSpace: .init("\u{F703}", [.command, .option]),
            .previousSpace: .init("\u{F702}", [.command, .option]),
            .lastTab: .init("9"), .addSplit: .init("=", [.control, .shift]),
            .closeSplit: .init("-", [.control, .shift]),
            .copyURL: .init("c", [.command, .shift]),
            .copyMarkdown: .init("c", [.command, .option, .shift]),
            .pasteAsTab: .init("v", [.command, .option]),
            .reload: .init("r"), .forceReload: .init("r", [.command, .shift]),
            .find: .init("f"), .findNext: .init("g"), .findPrevious: .init("g", [.command, .shift]),
            .savePage: .init("s", [.command, .shift]),
            .developerTools: .init("i", [.command, .option]),
            .console: .init("j", [.command, .option]), .inspectElements: .init("c", [.command, .option])
        ]
        for (command, expected) in primary {
            XCTAssertEqual(command.defaults.first, expected, command.rawValue)
        }
        for (index, command) in BrowserCommand.numberedTabs.enumerated() {
            XCTAssertEqual(command.defaults, [ShortcutBinding(String(index + 1))])
        }
        XCTAssertEqual(BrowserCommand.back.defaults, [.init("["), .init("\u{F702}")])
        XCTAssertEqual(BrowserCommand.forward.defaults, [.init("]"), .init("\u{F703}")])
        XCTAssertEqual(BrowserCommand.zoomIn.defaults, [.init("=", [.command, .shift]), .init("=")])
    }

    func testBindingNormalizationHandlesCaseBacktabAndShiftedPunctuation() throws {
        XCTAssertEqual(ShortcutBinding("T"), ShortcutBinding("t", [.command, .shift]))
        XCTAssertEqual(ShortcutBinding("T", [.command, .capsLock, .numericPad]), ShortcutBinding("T"))
        XCTAssertEqual(ShortcutBinding("\u{19}", .control), ShortcutBinding("\t", [.control, .shift]))
        let aliases = [("+", "="), ("?", "/"), ("{", "["), ("}", "]"), ("!", "1"), ("~", "`")]
        for (shifted, base) in aliases {
            XCTAssertEqual(ShortcutBinding(shifted), ShortcutBinding(base, [.command, .shift]), shifted)
        }
        XCTAssertNotEqual(ShortcutBinding("="), ShortcutBinding("+"))
        XCTAssertEqual(ShortcutBinding("e\u{301}"), ShortcutBinding("é"))
        XCTAssertEqual(ShortcutBinding("S").display, "⇧⌘S")
        XCTAssertFalse(ShortcutBinding("").isValid)
        XCTAssertFalse(ShortcutBinding("two").isValid)
        XCTAssertFalse(ShortcutBinding("x", .shift).isValid)
        XCTAssertTrue(ShortcutBinding("\u{F70F}", []).isValid)
        let binding = ShortcutBinding("?", [.command, .option])
        XCTAssertEqual(try JSONDecoder().decode(ShortcutBinding.self, from: JSONEncoder().encode(binding)), binding)
    }

    func testRemappingDisablingAndResettingPersistAndRejectCollisionsAtomically() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/kept")
                let selected = store.selectedTab!.id
                let custom = ShortcutBinding("t", [.command, .option])
                try store.setShortcut(.newTab, binding: custom)
                try store.setShortcut(.openLocation, binding: nil)
                let restored = AvenStore(engine: nil, stateURL: state)
                XCTAssertEqual(restored.shortcuts(for: .newTab), [custom])
                XCTAssertEqual(restored.shortcuts(for: .openLocation), [])
                XCTAssertEqual(restored.selectedTab?.id, selected)

                let before = store.workspace, saved = try Data(contentsOf: state)
                XCTAssertThrowsError(try store.setShortcut(.copy, binding: .init("r"))) {
                    XCTAssertEqual($0 as? ShortcutError, .conflict(.reload))
                }
                XCTAssertEqual(store.workspace, before)
                XCTAssertEqual(try Data(contentsOf: state), saved)
                XCTAssertThrowsError(try store.setShortcut(.copy, binding: .init("+"))) {
                    XCTAssertEqual($0 as? ShortcutError, .conflict(.zoomIn))
                }
                XCTAssertEqual(store.workspace, before)
                XCTAssertEqual(try Data(contentsOf: state), saved)
                XCTAssertThrowsError(try store.setShortcut(.newTab, binding: .init("invalid"))) {
                    XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
                }
                XCTAssertEqual(store.workspace, before)
                XCTAssertEqual(try Data(contentsOf: state), saved)

                try store.resetShortcut(.openLocation)
                XCTAssertEqual(store.shortcuts(for: .openLocation), BrowserCommand.openLocation.defaults)
                XCTAssertEqual(store.shortcuts(for: .newTab), [custom])
                try store.resetShortcut(.newTab)
                XCTAssertNil(store.workspace.shortcutOverrides)
                XCTAssertEqual(AvenStore(engine: nil, stateURL: state).shortcuts(for: .newTab), BrowserCommand.newTab.defaults)

                try store.setShortcut(.newTab, binding: nil)
                try store.setShortcut(.openLocation, binding: .init("t"))
                let beforeReset = store.workspace, savedBeforeReset = try Data(contentsOf: state)
                XCTAssertThrowsError(try store.resetShortcut(.newTab))
                XCTAssertEqual(store.workspace, beforeReset)
                XCTAssertEqual(try Data(contentsOf: state), savedBeforeReset)
                store.resetAllShortcuts()
                XCTAssertNil(store.workspace.shortcutOverrides)
                XCTAssertEqual(try Workspace.load(from: state), store.workspace)
                XCTAssertEqual(store.selectedTab?.id, selected)
            }
        }
    }

    func testMacEditsResetAndExportPreserveMobileShortcutPreferences() async throws {
        try await MainActor.run {
            try withShortcutStore { initial, state in
                var workspace = initial.workspace
                let mobile: [String: ShortcutOverride] = [
                    "newTab": .init(binding: .init("e", [.shift, .command])),
                    "reopenTab": .init(binding: nil),
                    "futureMobileCommand": .init(binding: .init("x")),
                ]
                workspace.mobileShortcutOverrides = mobile
                try workspace.save(to: state)
                let store = AvenStore(engine: nil, stateURL: state)
                XCTAssertEqual(store.shortcuts(for: .newTab), BrowserCommand.newTab.defaults)

                try store.setShortcut(.newTab, binding: .init("e", [.shift, .command]))
                XCTAssertEqual(try Workspace.load(from: state).mobileShortcutOverrides, mobile)
                try store.resetShortcut(.newTab)
                XCTAssertEqual(try Workspace.load(from: state).mobileShortcutOverrides, mobile)
                try store.setShortcut(.openLocation, binding: .init("e", [.shift, .command]))
                store.resetAllShortcuts()
                let reloaded = try Workspace.load(from: state)
                XCTAssertEqual(reloaded.mobileShortcutOverrides, mobile)
                XCTAssertNil(reloaded.shortcutOverrides)
                let exported = try WorkspaceSnapshot.encode(reloaded, includeSessionHistory: false)
                XCTAssertEqual(try WorkspaceRestorePolicy.decodeBackup(exported).mobileShortcutOverrides, mobile)
            }
        }
    }

    func testLoadedInvalidAndCollidingOverridesPreserveTabsAndResolveDeterministically() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/saved")
                var workspace = store.workspace
                workspace.shortcutOverrides = [
                    BrowserCommand.newTab.rawValue: .init(binding: .init("too-long")),
                    BrowserCommand.openLocation.rawValue: .init(binding: .init("x")),
                    BrowserCommand.closeTab.rawValue: .init(binding: .init("x")),
                    "futureCommand": .init(binding: .init("q"))
                ]
                try workspace.save(to: state)
                let saved = try Data(contentsOf: state)
                let restored = AvenStore(engine: nil, stateURL: state)
                XCTAssertNil(restored.error)
                XCTAssertEqual(restored.workspace.spaces, workspace.spaces)
                XCTAssertEqual(restored.selectedTab?.id, store.selectedTab?.id)
                XCTAssertEqual(restored.shortcuts(for: .newTab), [])
                XCTAssertEqual(restored.shortcuts(for: .openLocation), [.init("x")])
                XCTAssertEqual(restored.shortcuts(for: .closeTab), [])
                XCTAssertEqual(restored.shortcuts(for: .cut), [])
                XCTAssertEqual(restored.shortcuts(for: .quit), BrowserCommand.quit.defaults)
                XCTAssertNotNil(restored.workspace.shortcutOverrides?["futureCommand"])
                XCTAssertEqual(ShortcutCatalog.resolve(restored.workspace.shortcutOverrides), ShortcutCatalog.resolve(workspace.shortcutOverrides))
                XCTAssertEqual(try Data(contentsOf: state), saved)
            }
        }
    }

    func testStructurallyMalformedShortcutSettingsDoNotPreventWorkspaceRestoration() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/keep-my-tab")
                let workspace = store.workspace
                let original = try JSONSerialization.jsonObject(with: Data(contentsOf: state)) as! [String: Any]
                let malformed: [Any] = [
                    "not-a-dictionary",
                    ["newTab": ["binding": "not-a-binding"]],
                    ["newTab": ["binding": ["key": "t", "modifiers": "command"]]],
                    ["newTab": ["binding": ["modifiers": NSEvent.ModifierFlags.command.rawValue]]]
                ]
                for overrides in malformed {
                    var json = original
                    json["shortcutOverrides"] = overrides
                    let data = try JSONSerialization.data(withJSONObject: json)
                    try data.write(to: state, options: .atomic)
                    let restored = AvenStore(engine: nil, stateURL: state)
                    XCTAssertNil(restored.error)
                    XCTAssertEqual(restored.workspace.spaces, workspace.spaces)
                    XCTAssertEqual(restored.workspace.selectedSpaceID, workspace.selectedSpaceID)
                    XCTAssertNil(restored.workspace.shortcutOverrides)
                    XCTAssertEqual(restored.shortcuts(for: .newTab), BrowserCommand.newTab.defaults)
                    XCTAssertEqual(try Data(contentsOf: state), data)
                }
            }
        }
    }

    func testSidebarCommandsFollowDisplayOrderSkipCollapsedFoldersAndWrap() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                let firstFolder = AvenFolder(name: "Zulu"), secondFolder = AvenFolder(name: "Alpha")
                var collapsed = AvenFolder(name: "Hidden"); collapsed.collapsed = true
                let first = AvenTab(url: URL(string: "https://example.com/first")!)
                let last = AvenTab(url: URL(string: "https://example.com/last")!)
                let pin = AvenTab(url: URL(string: "https://example.com/pin")!, pinned: true)
                var essential = AvenTab(url: URL(string: "https://example.com/essential")!, pinned: true)
                essential.essential = true
                var inFirstFolder = AvenTab(url: URL(string: "https://example.com/zulu")!, pinned: true)
                inFirstFolder.folderID = firstFolder.id
                var inSecondFolder = AvenTab(url: URL(string: "https://example.com/alpha")!, pinned: true)
                inSecondFolder.folderID = secondFolder.id
                var hidden = AvenTab(url: URL(string: "https://example.com/hidden")!, pinned: true)
                hidden.folderID = collapsed.id
                let backing = [first, inSecondFolder, hidden, pin, essential, inFirstFolder, last]
                store.workspace.spaces[0].tabs = backing
                store.workspace.spaces[0].folders = [firstFolder, secondFolder, collapsed]
                let expected = [essential.id, pin.id, inFirstFolder.id, inSecondFolder.id, first.id, last.id]
                XCTAssertEqual(store.sidebarTabIDs, expected)

                store.selectTab(last.id)
                store.commandBarPresented = true; store.librarySection = .downloads
                for id in expected {
                    store.performCommand(.nextTab)
                    XCTAssertEqual(store.selectedTab?.id, id)
                }
                XCTAssertFalse(store.commandBarPresented)
                XCTAssertNil(store.librarySection)
                store.performCommand(.nextTab)
                store.performCommand(.previousTab)
                XCTAssertEqual(store.selectedTab?.id, last.id)
                store.performCommand(.tab2)
                XCTAssertEqual(store.selectedTab?.id, pin.id)
                store.performCommand(.tab8)
                XCTAssertEqual(store.selectedTab?.id, pin.id)
                store.performCommand(.lastTab)
                XCTAssertEqual(store.selectedTab?.id, last.id)

                store.selectTab(hidden.id)
                store.performCommand(.nextTab)
                XCTAssertEqual(store.selectedTab?.id, essential.id)
                store.selectTab(hidden.id)
                store.performCommand(.previousTab)
                XCTAssertEqual(store.selectedTab?.id, last.id)
                store.toggleFolder(collapsed.id)
                XCTAssertEqual(store.sidebarTabIDs, Array(expected.prefix(4)) + [hidden.id, first.id, last.id])
                store.performCommand(.tab5)
                XCTAssertEqual(store.selectedTab?.id, hidden.id)
                XCTAssertEqual(store.space.tabs.map(\.id), backing.map(\.id))
                XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            }
        }
    }

    func testEmptyAndUnselectedTabCommandsAreSafe() async throws {
        try await MainActor.run {
            try withShortcutStore { store, _ in
                let commands: [BrowserCommand] = [.nextTab, .previousTab, .tab1, .lastTab, .recentTab, .previousRecentTab, .reopenTab]
                for command in commands {
                    store.performCommand(command)
                }
                store.finishRecentTabs()
                XCTAssertNil(store.selectedTab)
                XCTAssertTrue(store.recentTabIDs.isEmpty)
                store.navigate("https://example.com/first")
                let first = store.selectedTab!.id
                store.navigate("https://example.com/last")
                let last = store.selectedTab!.id
                store.workspace.spaces[0].selectedTabID = nil
                store.performCommand(.nextTab)
                XCTAssertEqual(store.selectedTab?.id, first)
                store.workspace.spaces[0].selectedTabID = nil
                store.performCommand(.previousTab)
                XCTAssertEqual(store.selectedTab?.id, last)
            }
        }
    }

    func testSpaceCommandsWrapAndKeepEachSpacesSelectedTab() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/one")
                let firstSpace = store.space.id, firstTab = store.selectedTab!.id
                store.addSpace(name: "Two", profileID: store.space.profileID)
                store.navigate("https://example.com/two")
                let secondSpace = store.space.id, secondTab = store.selectedTab!.id
                store.addSpace(name: "Three", profileID: store.space.profileID)
                store.navigate("https://example.com/three")
                let lastSpace = store.space.id, lastTab = store.selectedTab!.id
                store.commandBarPresented = true; store.librarySection = .spaces
                store.performCommand(.nextSpace)
                XCTAssertEqual(store.space.id, firstSpace)
                XCTAssertEqual(store.selectedTab?.id, firstTab)
                XCTAssertFalse(store.commandBarPresented)
                XCTAssertNil(store.librarySection)
                store.performCommand(.previousSpace)
                XCTAssertEqual(store.space.id, lastSpace)
                XCTAssertEqual(store.selectedTab?.id, lastTab)
                store.performCommand(.previousSpace)
                XCTAssertEqual(store.space.id, secondSpace)
                XCTAssertEqual(store.selectedTab?.id, secondTab)
                XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            }
        }
    }

    func testRecentTabsUseAHeldSnapshotAndOnlySwitchSpacesOnCommit() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                var a = AvenTab(url: URL(string: "https://example.com/a")!)
                var b = AvenTab(url: URL(string: "https://example.com/b")!)
                var c = AvenTab(url: URL(string: "https://example.com/c")!)
                var d = AvenTab(url: URL(string: "https://example.com/d")!)
                a.lastVisitedAt = Date(timeIntervalSince1970: 40)
                b.lastVisitedAt = Date(timeIntervalSince1970: 30)
                c.lastVisitedAt = Date(timeIntervalSince1970: 20)
                d.lastVisitedAt = Date(timeIntervalSince1970: 10)
                store.workspace.spaces[0].tabs = [a, c]
                store.workspace.spaces[0].selectedTabID = a.id
                var other = AvenSpace(name: "Other", profileID: store.space.profileID)
                other.tabs = [b, d]; other.selectedTabID = b.id
                store.workspace.spaces.append(other)
                let original = store.workspace
                store.performCommand(.recentTab)
                XCTAssertEqual(store.recentTabIDs, [a.id, b.id, c.id, d.id])
                XCTAssertEqual(store.recentTabIndex, 1)
                XCTAssertEqual(store.workspace, original)
                store.performCommand(.recentTab)
                XCTAssertEqual(store.recentTabIndex, 2)
                store.performCommand(.previousRecentTab)
                XCTAssertEqual(store.recentTabIndex, 1)
                store.finishRecentTabs(commit: false)
                XCTAssertTrue(store.recentTabIDs.isEmpty)
                XCTAssertEqual(store.recentTabIndex, 0)
                XCTAssertEqual(store.workspace, original)

                store.performCommand(.recentTab)
                store.workspace.spaces[1].tabs[1].lastVisitedAt = Date(timeIntervalSince1970: 50)
                store.performCommand(.recentTab)
                XCTAssertEqual(store.recentTabIDs, [a.id, b.id, c.id, d.id])
                XCTAssertEqual(store.recentTabIndex, 2)
                XCTAssertEqual(store.selectedTab?.id, a.id)
                store.performCommand(.previousRecentTab)
                store.commandBarPresented = true; store.librarySection = .downloads
                store.finishRecentTabs()
                XCTAssertEqual(store.space.id, other.id)
                XCTAssertEqual(store.selectedTab?.id, b.id)
                XCTAssertGreaterThan(store.selectedTab!.lastVisitedAt!, b.lastVisitedAt!)
                XCTAssertTrue(store.recentTabIDs.isEmpty)
                XCTAssertEqual(store.recentTabIndex, 0)
                XCTAssertFalse(store.commandBarPresented)
                XCTAssertNil(store.librarySection)
                XCTAssertEqual(try Workspace.load(from: state), store.workspace)

                store.performCommand(.previousRecentTab)
                XCTAssertEqual(store.recentTabIDs, [b.id, d.id, a.id, c.id])
                XCTAssertEqual(store.recentTabIndex, 3)
                store.finishRecentTabs(commit: false)
                XCTAssertEqual(store.selectedTab?.id, b.id)
            }
        }
    }

    func testReopenRestoresMostRecentlyClosedTabsAcrossSpacesAndProfiles() async throws {
        try await MainActor.run {
            try withShortcutStore { store, state in
                store.navigate("https://example.com/first")
                let firstID = store.selectedTab!.id, firstSpace = store.space.id, firstProfile = store.space.profileID
                store.closeTab(firstID)
                store.addProfile(name: "Work")
                store.navigate("https://example.com/second")
                let secondID = store.selectedTab!.id, secondSpace = store.space.id, secondProfile = store.space.profileID
                store.closeTab(secondID)
                XCTAssertEqual(store.workspace.archivedTabs?.map(\.tab.url.path), ["/first", "/second"])
                store.commandBarPresented = true; store.librarySection = .archived
                store.performCommand(.reopenTab)
                XCTAssertEqual(store.selectedTab?.url.path, "/second")
                XCTAssertNotEqual(store.selectedTab?.id, secondID)
                XCTAssertEqual(store.space.id, secondSpace)
                XCTAssertEqual(store.space.profileID, secondProfile)
                XCTAssertFalse(store.commandBarPresented)
                XCTAssertNil(store.librarySection)
                XCTAssertEqual(store.workspace.archivedTabs?.map(\.tab.url.path), ["/first"])
                store.performCommand(.reopenTab)
                XCTAssertEqual(store.selectedTab?.url.path, "/first")
                XCTAssertNotEqual(store.selectedTab?.id, firstID)
                XCTAssertEqual(store.space.id, firstSpace)
                XCTAssertEqual(store.space.profileID, firstProfile)
                XCTAssertTrue(store.workspace.archivedTabs!.isEmpty)
                let restored = store.workspace
                store.performCommand(.reopenTab)
                XCTAssertEqual(store.workspace, restored)
                XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            }
        }
    }
}
