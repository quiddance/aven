import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSidebarIntentTests: XCTestCase {
    private func fixture(protected: Bool = false) throws -> (DesktopWorkspace, DesktopSidebarState, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let space = try SidebarFixture.fixture(profile: workspace.profiles[0].id)
        workspace.spaces = [space]
        workspace.selectedSpaceID = space.id
        if protected {
            workspace.version = 2
            workspace.spaces[0].protection = .init(method: .password)
        } else {
            workspace.spaces.append(AvenSpace(name: "Other", profileID: space.profileID))
        }
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path, supportsProtection: protected)
        return (
            owner,
            DesktopSidebarState(
                windowID: owner.primaryWindowID, spaceID: space.id,
                loadedTabIDs: try [SidebarFixture.id(6)]), path
        )
    }

    private func actions(_ binding: DesktopSidebarBinding, _ state: DesktopSidebarState) throws -> [Data] {
        let presentation = try XCTUnwrap(binding.present(state))
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = repo.appendingPathComponent("platforms/desktop/sidebar-view/tests/fixtures/actions-v1.txt")
        let text = try String(contentsOf: path, encoding: .ascii)
            .replacingOccurrences(of: SidebarFixture.id(0).uuidString, with: state.windowID.uuidString)
            .replacingOccurrences(of: SidebarFixture.id(42).uuidString, with: presentation.token.uuidString)
        return try XCTUnwrap(actionRecords(text), "Expected eight nonempty sidebar action records")
    }

    private func actionRecords(_ text: String) -> [Data]? {
        // Match Rust str::lines. Swift treats CRLF as a single Character.
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        if lines.last?.isEmpty == true { lines.removeLast() }
        guard lines.count == 8, lines.allSatisfy({ !$0.isEmpty }) else { return nil }
        return lines.map { Data($0.utf8) }
    }

    func testActionRecordsPreservePayloadAcrossCheckoutLineEndings() {
        let rows = (1...8).map { "action|\($0)" }
        let expected = rows.map { Data($0.utf8) }
        for newline in ["\n", "\r\n"] {
            let text = rows.joined(separator: newline)
            XCTAssertEqual(actionRecords(text), expected)
            XCTAssertEqual(actionRecords(text + newline), expected)
            XCTAssertNil(actionRecords(rows.dropLast().joined(separator: newline)))
            XCTAssertNil(actionRecords(text + newline + newline))
            XCTAssertNil(actionRecords(text.replacingOccurrences(of: "action|4", with: "")))
        }
    }

    func testRustIntentsResolveWithoutExecuting() throws {
        let (owner, state, path) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let before = try Data(contentsOf: path)
        let revision = owner.revision
        let id = SidebarFixture.id
        let expected: [DesktopSidebarBinding.Target] = try [
            .workspace(.selectTab, id(2)), .workspace(.selectTab, id(3)), .workspace(.toggleFolder, id(5)),
            .workspace(.selectTab, id(6)), .command(.newTab), .workspace(.selectTab, id(7)),
            .workspace(.selectTab, id(8)), .workspace(.selectTab, id(9)),
        ]
        let inputs = try actions(binding, state)
        XCTAssertEqual(inputs.count, expected.count)
        for (input, target) in zip(inputs, expected) {
            XCTAssertEqual(binding.resolve(input, state: state), target)
        }
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(try Data(contentsOf: path), before)
    }

    func testNewTabHelpTracksPlatformOverridesAndRetirement() throws {
        for host in [DesktopDynamicPreview.Host.mac, .windows] {
            let (owner, state, _) = try fixture()
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let platform: ShortcutPlatform = host == .mac ? .macOS : .windows
            let primary = host == .mac ? ShortcutBinding.command : ShortcutBinding.control
            let changed = ShortcutBinding("j", modifiers: primary | ShortcutBinding.option | ShortcutBinding.shift)
            var source = DesktopDynamicPreview.Source(state: state, admitted: true, host: host)
            func check(_ expected: String) throws {
                let token = try XCTUnwrap(binding.present(state)?.token)
                let workspace = try XCTUnwrap(owner.snapshot)
                var mac: DesktopSidebarBinding.MacNewTabShortcut?
                if host == .mac {
                    mac = .init(
                        presentation: token, revision: 1, workspace: workspace, legacyPosition: { _ in nil },
                        available: { _ in true }
                    ) {
                        if $0 == ShortcutBinding("t", modifiers: ShortcutBinding.command) { return "⌘T" }
                        return $0 == changed ? "⌥⇧⌘J" : ""
                    }
                }
                let raw = try XCTUnwrap(binding.newTabHelp(source, presentation: token, revision: 1, mac: mac))
                let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? IntegrationData)
                XCTAssertEqual(
                    Set(frame.keys),
                    ["version", "window", "space", "presentation", "revision", "style", "help", "accelerator"])
                XCTAssertEqual(frame.string("help"), expected.isEmpty ? "New Tab" : "New Tab (\(expected))")
                XCTAssertEqual(frame.string("accelerator"), host == .mac ? "" : expected)
                XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 1, mac: mac))
                source.admitted = false
                XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 2, mac: mac))
                source.admitted = true
                XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 2, mac: mac))
                binding.retire()
                XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 3, mac: mac))
            }
            try check(host == .mac ? "⌘T" : "Ctrl+T")
            let old = try XCTUnwrap(binding.present(state)?.token)
            try owner.mutate { $0.setShortcutOverrides(["newTab": ShortcutOverride(binding: changed)], for: platform) }
            XCTAssertNil(binding.newTabHelp(source, presentation: old, revision: 1))
            try check(host == .mac ? "⌥⇧⌘J" : "Ctrl+Alt+Shift+J")
            try owner.mutate { $0.setShortcutOverrides(["newTab": ShortcutOverride(binding: nil)], for: platform) }
            try check("")
        }
    }

    func testWindowsNewTabHintUppercasesOnlyASCIIKeys() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .windows)
        // A single lowercase digraph with distinct Unicode uppercase and no virtual key.
        let legacy = ShortcutBinding("ǆ", modifiers: ShortcutBinding.control)
        XCTAssertTrue(legacy.isValid)
        XCTAssertEqual(desktopShortcutDisplay(legacy), "Ctrl+Ǆ")
        XCTAssertEqual(desktopWindowsHintDisplay(legacy), "Ctrl+ǆ")
        let cases: [(ShortcutBinding?, String)] = [
            (legacy, "Ctrl+ǆ"),
            (ShortcutBinding("t", modifiers: ShortcutBinding.control), "Ctrl+T"),
            (
                ShortcutBinding("\u{F72C}", modifiers: ShortcutBinding.control | ShortcutBinding.option),
                "Ctrl+Alt+Page Up"
            ),
            (nil, ""),
        ]
        for (shortcut, accelerator) in cases {
            try owner.mutate { $0.setShortcutOverrides(["newTab": ShortcutOverride(binding: shortcut)], for: .windows) }
            let token = try XCTUnwrap(binding.present(state)?.token)
            let bytes = try XCTUnwrap(binding.newTabHelp(source, presentation: token, revision: 1))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? IntegrationData)
            XCTAssertEqual(frame["accelerator"] as? String, accelerator)
            XCTAssertEqual(frame.string("help"), accelerator.isEmpty ? "New Tab" : "New Tab (\(accelerator))")
        }
    }

    func testMacNewTabUsesCurrentOverridesBeforeLayoutAndDisplay() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .mac)
        let original = try XCTUnwrap(owner.snapshot)
        let legacy = ShortcutBinding(
            "ж", modifiers: ShortcutBinding.command | ShortcutBinding.shift | ShortcutBinding.option)
        for saved in [ShortcutBinding?.none, legacy] {
            try owner.mutate { $0.setShortcutOverrides(["newTab": ShortcutOverride(binding: saved)], for: .macOS) }
            let token = try XCTUnwrap(binding.present(state)?.token)
            let stale = DesktopSidebarBinding.MacNewTabShortcut(
                presentation: token, revision: 1, workspace: original,
                legacyPosition: { _ in nil }, available: { _ in true }
            ) { _ in "⌘T" }
            XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 1, mac: stale))
            var formatted: [ShortcutBinding] = []
            let current = DesktopSidebarBinding.MacNewTabShortcut(
                presentation: token, revision: 2, workspace: try XCTUnwrap(owner.snapshot),
                legacyPosition: { $0 == "ж" ? "j" : nil }, available: { _ in true }
            ) { key in
                formatted.append(key)
                return "⌥⇧⌘J"
            }
            let bytes = try XCTUnwrap(binding.newTabHelp(source, presentation: token, revision: 2, mac: current))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? IntegrationData)
            XCTAssertEqual(formatted, saved == nil ? [] : [ShortcutBinding("j", modifiers: legacy.modifiers)])
            XCTAssertEqual(frame.string("help"), saved == nil ? "New Tab" : "New Tab (⌥⇧⌘J)")
        }
    }

    func testMacNewTabObservationMustMatchLayoutRevisionAndPresentation() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: .mac)
        let workspace = try XCTUnwrap(owner.snapshot)
        let token = try XCTUnwrap(binding.present(state)?.token)
        func sample(_ revision: UInt64, _ display: String) -> DesktopSidebarBinding.MacNewTabShortcut? {
            .init(
                presentation: token, revision: revision, workspace: workspace,
                legacyPosition: { _ in nil }, available: { _ in true }
            ) { _ in display }
        }
        XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 1))
        XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 2, mac: sample(1, "⌘T")))
        XCTAssertNil(binding.newTabHelp(source, presentation: token, revision: 3, mac: sample(3, "⌘T\n")))
        XCTAssertNotNil(binding.newTabHelp(source, presentation: token, revision: 4, mac: sample(4, "⌘T")))
        let next = try XCTUnwrap(binding.present(state)?.token)
        XCTAssertNil(binding.newTabHelp(source, presentation: next, revision: 1, mac: sample(1, "⌘T")))
    }

    private typealias Close = DesktopSidebarClose

    private func closeSource(_ owner: DesktopWorkspace, _ state: DesktopSidebarState, _ binding: DesktopSidebarBinding)
        throws -> Close.Source
    {
        let token = try XCTUnwrap(binding.present(state)?.token)
        return Close.Source(
            window: state.windowID, space: state.spaceID, presentation: token,
            tab: try SidebarFixture.id(7), profile: try XCTUnwrap(owner.snapshot?.spaces.first?.profileID),
            host: .mac, ticket: 41, admitted: true, renaming: false)
    }

    private func closeAction(_ source: Close.Source) -> Data {
        Data("1|\(source.window)|\(source.space)|\(source.presentation)|close|\(source.tab)".utf8)
    }

    func testCloseReturnsOnlyAnAddressedProposalAndConsumesSiblingTickets() throws {
        let (owner, state, file) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        try owner.mutate { $0.spaces[0].splits = [] }
        let before = try Data(contentsOf: file)
        let revision = owner.revision
        for host in [DesktopDynamicPreview.Host.mac, .windows] {
            var source = try closeSource(owner, state, binding)
            source.host = host
            let data = try XCTUnwrap(binding.presentClose(state, current: source))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? IntegrationData)
            XCTAssertEqual(Set(frame.keys), ["version", "window", "space", "presentation", "tab", "style", "name"])
            XCTAssertEqual(frame.string("name"), host == .mac ? "Close Tab" : "Close Regular")
            XCTAssertEqual(frame.string("style"), host.rawValue)
            XCTAssertEqual(frame.id("tab"), source.tab)
            var second = source
            second.tab = try SidebarFixture.id(8)
            XCTAssertNil(binding.presentClose(state, current: second))
            second.ticket += 1
            XCTAssertNotNil(binding.presentClose(state, current: second))
            let action = closeAction(source)
            XCTAssertNil(binding.resolve(action, state: state))
            XCTAssertNil(binding.resolveClose(action + Data([0]), state: state, current: source))
            XCTAssertEqual(
                binding.resolveClose(action, state: state, current: source),
                .init(window: source.window, space: source.space, tab: source.tab))
            XCTAssertNil(binding.resolveClose(action, state: state, current: source))
            XCTAssertNil(binding.resolveClose(closeAction(second), state: state, current: second))
        }
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testCloseRejectsUnavailableRowsAndChangedOwnership() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        for id in [2, 3, 6, 8, 9, 11] {
            var source = try closeSource(owner, state, binding)
            source.tab = try SidebarFixture.id(id)
            XCTAssertNil(binding.presentClose(state, current: source))
        }
        var batch = state
        batch.selection = TabSelection(spaceID: state.spaceID, ids: try [SidebarFixture.id(7), SidebarFixture.id(8)])
        let multi = try closeSource(owner, batch, binding)
        XCTAssertNil(binding.presentClose(batch, current: multi))
        let changes: [(inout Close.Source) -> Void] = [
            { $0.ticket = 0 }, { $0.admitted = false }, { $0.renaming = true }, { $0.profile = UUID() },
            { $0.tab = UUID() }, { $0.window = UUID() }, { $0.space = UUID() }, { $0.presentation = UUID() },
        ]
        for change in changes {
            let source = try closeSource(owner, state, binding)
            var changed = source
            change(&changed)
            XCTAssertNil(binding.presentClose(state, current: changed))
            XCTAssertNotNil(binding.presentClose(state, current: source))
            XCTAssertNil(binding.resolveClose(closeAction(source), state: state, current: changed))
            XCTAssertNil(binding.resolveClose(closeAction(source), state: state, current: source))
        }
    }

    func testCloseRetiresOnSiblingPreviewAndNewPresentation() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let old = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: old))
        let source = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: source))
        XCTAssertNil(binding.resolveClose(closeAction(old), state: state, current: old))
        let sibling = Data(
            "1|\(source.window)|\(source.space)|\(source.presentation)|tab|\(try SidebarFixture.id(3))".utf8)
        XCTAssertNotNil(binding.resolve(sibling, state: state))
        XCTAssertNil(binding.resolveClose(closeAction(source), state: state, current: source))
        XCTAssertNil(binding.presentClose(state, current: source))
        let fresh = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: fresh))
        let preview = DesktopFolderPreview(
            binding: binding, presentation: fresh.presentation, folder: try SidebarFixture.id(4))
        XCTAssertNotNil(preview.present(.init(state: state, admitted: true, host: .macOS(store: UUID(), revision: 1))))
        preview.retire()
        XCTAssertNil(binding.resolveClose(closeAction(fresh), state: state, current: fresh))
        XCTAssertNil(binding.presentClose(state, current: fresh))
    }

    func testCloseRevalidatesCurrentRowsAndPendingUnload() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let original = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: original))
        try owner.mutate { $0.spaces[0].tabs[4].title = "Updated" }
        XCTAssertNil(binding.resolveClose(closeAction(original), state: state, current: original))
        let current = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: current))
        let page = UUID()
        let ticket = try owner.beginRegularTabClose(in: state.windowID, tab: current.tab, page: page)
        XCTAssertNil(binding.resolveClose(closeAction(current), state: state, current: current))
        try owner.finishRegularTabClose(in: state.windowID, tab: current.tab, page: page, token: ticket, allowed: false)
        XCTAssertNil(binding.resolveClose(closeAction(current), state: state, current: current))
    }

    func testCloseCannotOutliveQuickViewOrTicketReplacement() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let source = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: source))
        let page = UUID()
        let preview = try XCTUnwrap(
            owner.beginQuickView(source: source.tab, page: page, profile: source.profile, in: nil))
        XCTAssertNil(binding.resolveClose(closeAction(source), state: state, current: source))
        XCTAssertTrue(owner.discardQuickView(id: preview, page: page, in: nil))
        XCTAssertNil(binding.resolveClose(closeAction(source), state: state, current: source))
        let fresh = try closeSource(owner, state, binding)
        XCTAssertNotNil(binding.presentClose(state, current: fresh))
        var newer = fresh
        newer.ticket += 1
        XCTAssertNil(binding.resolveClose(closeAction(fresh), state: state, current: newer))
        XCTAssertNil(binding.resolveClose(closeAction(fresh), state: state, current: fresh))
    }

    func testRejectMalformedHiddenAndRetiredIntents() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let input = try actions(binding, state)[3]
        let prefix = String(decoding: input.dropLast(40), as: UTF8.self)
        let id = SidebarFixture.id
        for suffix in try [
            "", "new|", "new\0", "tab|\(id(11))", "folder|\(id(7))", "tab|\(id(8))",
            "pane|\(id(10))|\(id(7))", "pane|\(id(4))|\(id(8))", String(repeating: "x", count: 200),
        ] {
            XCTAssertNil(binding.resolve(Data((prefix + suffix).utf8), state: state))
        }
        let valid = String(decoding: input, as: UTF8.self)
        for invalid in [
            "2" + valid.dropFirst(), valid.replacingOccurrences(of: state.windowID.uuidString, with: UUID().uuidString),
            valid.replacingOccurrences(of: state.spaceID.uuidString, with: UUID().uuidString),
        ] {
            XCTAssertNil(binding.resolve(Data(invalid.utf8), state: state))
        }
        owner.visitSnapshot { _ in XCTAssertNil(binding.resolve(input, state: state)) }
        var hidden = state
        hidden.loadedTabIDs.removeAll()
        XCTAssertNil(binding.resolve(input, state: hidden))
        let next = try actions(binding, hidden)[3]
        XCTAssertNil(binding.resolve(next, state: hidden))
        _ = try actions(binding, state)
        XCTAssertNil(binding.resolve(input, state: state))
        let latest = try actions(binding, state)[3]
        XCTAssertNotNil(binding.resolve(latest, state: state))
        binding.retire()
        XCTAssertNil(binding.resolve(latest, state: state))
        withExtendedLifetime(owner) {}
    }

    private func headingPrefix(_ state: DesktopSidebarState, _ frame: DesktopSidebarBinding.Presentation) -> String {
        "1|\(state.windowID)|\(state.spaceID)|\(frame.token)|"
    }

    func testHeadingRequiresOptInExactObservedFlagAndFreshPresentation() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let legacy = try XCTUnwrap(binding.present(state))
        let forged = Data((headingPrefix(state, legacy) + "pins|0").utf8)
        XCTAssertNil(binding.resolve(forged, state: state))

        let frame = try XCTUnwrap(binding.present(state, headingActive: true))
        let prefix = headingPrefix(state, frame)
        let valid = Data((prefix + "pins|0").utf8)
        XCTAssertNil(binding.resolve(forged, state: state))
        for suffix in ["pins", "pins|", "pins|1", "pins|00", "pins|false", "pins|0|", "pins|0\n", "pins|0\0"] {
            XCTAssertNil(binding.resolve(Data((prefix + suffix).utf8), state: state))
        }
        for id in [state.windowID, state.spaceID, frame.token] {
            let other = prefix.replacingOccurrences(of: id.uuidString, with: UUID().uuidString)
            XCTAssertNil(binding.resolve(Data((other + "pins|0").utf8), state: state))
        }
        owner.visitSnapshot { _ in XCTAssertNil(binding.resolve(valid, state: state)) }
        var changed = state
        changed.loadedTabIDs.removeAll()
        XCTAssertNil(binding.resolve(valid, state: changed))
        let revision = owner.revision
        XCTAssertEqual(binding.resolve(valid, state: state), .workspace(.togglePins, state.spaceID))
        XCTAssertEqual(owner.revision, revision)
        XCTAssertFalse(binding.isCurrent(state))
        XCTAssertNil(binding.resolve(valid, state: state))

        let old = try XCTUnwrap(binding.present(state, headingActive: true))
        try owner.regularSidebarAction(in: nil, expectedSpace: state.spaceID, kind: 0, item: nil, anchor: nil)
        XCTAssertNil(binding.resolve(Data((headingPrefix(state, old) + "pins|1").utf8), state: state))
        let fresh = try XCTUnwrap(binding.present(state, headingActive: true))
        let current = headingPrefix(state, fresh)
        XCTAssertNil(binding.resolve(Data((current + "pins|0").utf8), state: state))
        XCTAssertEqual(
            binding.resolve(Data((current + "pins|1").utf8), state: state), .workspace(.togglePins, state.spaceID))
    }

    func testHeadingTargetsChildSpaceEvenWhenEmptyAndRetiresOnWindowChange() throws {
        let (owner, primary, _) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let other = try XCTUnwrap(owner.snapshot?.spaces.last)
        let state = DesktopSidebarState(windowID: child.id, spaceID: other.id)
        let binding = DesktopSidebarBinding(owner: owner, window: child.id)
        XCTAssertNil(binding.present(state, headingActive: true))
        try owner.selectRegularWindow(id: child.id, action: Action.selectSpace.rawValue, target: other.id.uuidString)
        let frame = try XCTUnwrap(binding.present(state, headingActive: true))
        let action = Data((headingPrefix(state, frame) + "pins|0").utf8)
        XCTAssertNil(binding.resolve(action, state: primary))
        XCTAssertEqual(binding.resolve(action, state: state), .workspace(.togglePins, other.id))
        try owner.regularSidebarAction(in: child.id, expectedSpace: other.id, kind: 0, item: nil, anchor: nil)
        XCTAssertEqual(owner.sidebarSnapshot(in: child.id, state: state)?.pinsCollapsed, true)
        XCTAssertEqual(owner.sidebarSnapshot(in: primary.windowID, state: primary)?.pinsCollapsed, false)
        let latest = try XCTUnwrap(binding.present(state, headingActive: true))
        let stale = Data((headingPrefix(state, latest) + "pins|1").utf8)
        owner.closeRegularWindow(child.id)
        XCTAssertNil(binding.resolve(stale, state: state))
    }

    func testSplitReplacementInvalidatesEvenRetainedPane() throws {
        let (owner, state, _) = try fixture()
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let inputs = try actions(binding, state)
        try owner.mutate { workspace in
            workspace.spaces[0].splits[0].tabIDs = try [SidebarFixture.id(8), SidebarFixture.id(7)]
        }
        XCTAssertNil(binding.resolve(inputs[6], state: state))
        let fresh = try actions(binding, state)
        XCTAssertNotNil(binding.resolve(fresh[6], state: state))
        XCTAssertNil(binding.resolve(fresh[7], state: state))
        withExtendedLifetime(owner) {}
    }

    func testSecondaryWindowSwitchReturnAndClose() throws {
        let (owner, primary, _) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let state = DesktopSidebarState(windowID: child.id, spaceID: primary.spaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: child.id)
        let input = try actions(binding, state)[4]
        XCTAssertNotNil(binding.resolve(input, state: state))
        XCTAssertNil(binding.resolve(input, state: primary))
        let other = try XCTUnwrap(owner.snapshot?.spaces.last)
        for space in [other.id, primary.spaceID] {
            try owner.selectRegularWindow(id: child.id, action: Action.selectSpace.rawValue, target: space.uuidString)
            XCTAssertNil(binding.resolve(input, state: state))
        }
        let latest = try actions(binding, state)[4]
        owner.closeRegularWindow(child.id)
        XCTAssertNil(binding.resolve(latest, state: state))
    }

    #if !os(Windows)
        func testLockAndRegrantCannotReviveIntent() throws {
            let (owner, state, _) = try fixture(protected: true)
            try owner.enableProtection()
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            func grant() throws {
                let request = try owner.beginSpaceAuthentication(in: nil, space: state.spaceID)
                try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            }
            try grant()
            let input = try actions(binding, state)[0]
            XCTAssertNotNil(binding.resolve(input, state: state))
            let heading = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let frame = try XCTUnwrap(heading.present(state, headingActive: true))
            let toggle = Data((headingPrefix(state, frame) + "pins|0").utf8)
            try owner.lockProtectedSpace(state.spaceID)
            XCTAssertNil(heading.resolve(toggle, state: state))
            XCTAssertNil(binding.resolve(input, state: state))
            try grant()
            XCTAssertNil(binding.resolve(input, state: state))
            XCTAssertNil(heading.resolve(toggle, state: state))
            let latest = try actions(binding, state)[0]
            XCTAssertNotNil(binding.resolve(latest, state: state))
            withExtendedLifetime(owner) {}
        }
    #endif
}
