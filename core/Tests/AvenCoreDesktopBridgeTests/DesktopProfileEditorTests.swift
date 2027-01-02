import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfileEditorTests: XCTestCase {
    private typealias Editor = DesktopProfileEditor
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let generation = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let workspace: Workspace = {
        var workspace = Workspace()
        workspace.profiles[0].name = " Test "
        workspace.profiles[0].icon = "circle.fill"
        return workspace
    }()

    private var selected: Editor.Selection {
        .init(profile: workspace.profiles[0].id, generation: generation)
    }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func facts(
        _ scope: Navigation.Scope, store: UUID? = nil, revision: UInt64 = 1, accessible: Bool = true,
        selection: Editor.Selection? = nil, sample: Workspace? = nil
    ) -> Editor.Availability {
        let current = selection ?? selected
        return .macOS(
            .init(
                scope: scope, source: store ?? source, revision: revision, workspace: sample ?? workspace,
                profile: current.profile, accessible: accessible), selection: current)
    }

    private func command(_ editor: Editor, _ suffix: String) -> Data {
        Data("1|\(editor.session.uuidString)|\(editor.revision)|\(suffix)".utf8)
    }

    func testInitialEditAndFailedRetryPreserveRawNameAndPrivateIcon() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        let editor = Editor(navigation: navigation, macSource: source, mode: .edit)
        func present(failedSave: Data? = nil) throws -> NSDictionary {
            let data = editor.present(
                from: scope, current: mac, admitted: true, availability: current, failedSave: failedSave)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? NSDictionary)
        }
        func resolve(_ event: Data) -> Editor.Effect? {
            editor.resolve(event, current: mac, admitted: true, availability: current)
        }
        XCTAssertEqual(
            try present(),
            [
                "version": 1, "session": editor.session.uuidString, "revision": 1, "style": "mac", "mode": "edit",
                "name": " Test ", "failed": false,
            ])
        XCTAssertNil(resolve(command(editor, "save|1")))
        let initial = try XCTUnwrap(
            editor.validate(revision: 1, name: " Test ", current: mac, admitted: true, availability: current))
        let name = "  Renamed 🐛  "
        let ticket = try XCTUnwrap(
            editor.validate(revision: 1, name: name, current: mac, admitted: true, availability: current))
        XCTAssertGreaterThan(ticket, initial)
        for suffix in ["save|\(initial)", "save|0\(ticket)", "save|+\(ticket)", "save|\(ticket)\n", "cancel|1"] {
            XCTAssertNil(resolve(command(editor, suffix)))
        }
        let save = command(editor, "save|\(ticket)")
        let cancel = command(editor, "cancel")
        let effect = Editor.Effect.edit(selected.profile, name: "Renamed 🐛", icon: "circle.fill")
        XCTAssertEqual(resolve(save), effect)
        XCTAssertNil(resolve(save))
        XCTAssertNil(resolve(cancel))
        XCTAssertNil(editor.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertEqual(
            try present(failedSave: save),
            [
                "version": 1, "session": editor.session.uuidString, "revision": 2, "style": "mac", "mode": "edit",
                "name": name, "failed": true,
            ])
        XCTAssertNil(resolve(command(editor, "save|\(ticket)")))
        let retry = try XCTUnwrap(
            editor.validate(revision: 2, name: name, current: mac, admitted: true, availability: current))
        XCTAssertGreaterThan(retry, ticket)
        XCTAssertNil(resolve(save))
        XCTAssertNil(resolve(cancel))
        XCTAssertNil(editor.validate(revision: 1, name: "late", current: mac, admitted: true, availability: current))
        let second = command(editor, "save|\(retry)")
        XCTAssertEqual(resolve(second), effect)
        XCTAssertNil(editor.present(from: scope, current: mac, admitted: true, availability: current, failedSave: save))
        XCTAssertNil(editor.validate(revision: 2, name: "late", current: mac, admitted: true, availability: current))
        XCTAssertNil(resolve(second))
        XCTAssertEqual(try present(failedSave: second)["revision"] as? Int, 3)
        XCTAssertEqual(workspace.profiles[0].name, " Test ")
    }

    func testCreateInvalidEditsRevokeTicketAndMacUsesDefaultIcon() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        let editor = Editor(navigation: navigation, macSource: source, mode: .create)
        let data = try XCTUnwrap(editor.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: data) as? NSDictionary,
            [
                "version": 1, "session": editor.session.uuidString, "revision": 1, "style": "mac", "mode": "create",
                "name": "", "failed": false,
            ])
        func validate(_ name: String) -> UInt64? {
            editor.validate(revision: 1, name: name, current: mac, admitted: true, availability: current)
        }
        func save(_ token: UInt64) -> Editor.Effect? {
            editor.resolve(command(editor, "save|\(token)"), current: mac, admitted: true, availability: current)
        }
        XCTAssertNil(validate(""))
        let limit = String(repeating: "é", count: 8192)
        for invalid in ["", " \u{2003}", "a\n", "x\0y", "a\u{7F}", limit + "x"] {
            let previous = try XCTUnwrap(validate(limit))
            XCTAssertNil(validate(invalid))
            XCTAssertNil(save(previous))
        }
        let valid = try XCTUnwrap(validate("  New  "))
        XCTAssertEqual(save(valid), .create(name: "New", icon: "person.crop.circle.fill"))
    }

    func testRefreshInvalidatesActionsAndCancelIsTerminal() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        let editor = Editor(navigation: navigation, macSource: source, mode: .edit)
        func present() -> Data? {
            editor.present(from: scope, current: mac, admitted: true, availability: current)
        }
        func resolve(_ event: Data) -> Editor.Effect? {
            editor.resolve(event, current: mac, admitted: true, availability: current)
        }
        XCTAssertNotNil(present())
        let token = try XCTUnwrap(
            editor.validate(revision: 1, name: "next", current: mac, admitted: true, availability: current))
        let old = command(editor, "cancel")
        XCTAssertNotNil(present())
        XCTAssertNil(resolve(command(editor, "save|\(token)")))
        XCTAssertNil(resolve(old))
        XCTAssertNil(resolve(Data("1|\(UUID().uuidString)|2|cancel".utf8)))
        let cancel = command(editor, "cancel")
        XCTAssertEqual(resolve(cancel), .cancel)
        XCTAssertNil(resolve(cancel))
        XCTAssertNil(present())
        XCTAssertNil(editor.validate(revision: 2, name: "late", current: mac, admitted: true, availability: current))
    }

    func testAuthorityLossCannotReviveOpeningOrTicket() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        var renamed = workspace
        renamed.profiles[0].name = "Other"
        var changed = workspace
        changed.profiles[0].icon = nil
        var duplicate = workspace
        duplicate.profiles.append(workspace.profiles[0])
        var missing = workspace
        missing.profiles.removeAll()
        for stale in [
            facts(scope, store: UUID()), facts(scope, revision: 2), facts(scope, accessible: false),
            facts(scope, selection: .init(profile: selected.profile, generation: UUID())),
            facts(scope, sample: renamed), facts(scope, sample: changed), facts(scope, sample: duplicate),
            facts(scope, sample: missing), facts(self.navigation(mac).snapshot.scope), .windows(selection: selected),
        ] {
            let editor = Editor(navigation: navigation, macSource: source, mode: .edit)
            func present() -> Data? {
                editor.present(from: scope, current: mac, admitted: true, availability: current)
            }
            XCTAssertNotNil(present())
            let token = try XCTUnwrap(
                editor.validate(revision: 1, name: "X", current: mac, admitted: true, availability: current))
            XCTAssertNil(
                editor.resolve(command(editor, "save|\(token)"), current: mac, admitted: true, availability: stale))
            XCTAssertNil(editor.resolve(command(editor, "cancel"), current: mac, admitted: true, availability: current))
            XCTAssertNil(present())
        }
        let editor = Editor(navigation: navigation, macSource: source, mode: .create)
        XCTAssertNotNil(editor.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertNil(editor.validate(revision: 0, name: "late", current: mac, admitted: false, availability: current))
        XCTAssertFalse(editor.isCurrent(current: mac, admitted: true, availability: current))
    }

    func testInitialUnsafeNamesAndInvalidRetainedIconCannotBeSubmitted() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        var sample = workspace
        for name in ["invalid\nname", String(repeating: "é", count: 8193)] {
            sample.profiles[0].name = name
            let editor = Editor(navigation: navigation, macSource: source, mode: .edit)
            XCTAssertNil(
                editor.present(from: scope, current: mac, admitted: true, availability: facts(scope, sample: sample)))
        }
        sample.profiles[0].name = "Good"
        sample.profiles[0].icon = "unknown-icon"
        let current = facts(scope, sample: sample)
        let editor = Editor(navigation: navigation, macSource: source, mode: .edit)
        XCTAssertNotNil(editor.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertNil(editor.validate(revision: 1, name: "Good", current: mac, admitted: true, availability: current))
        XCTAssertEqual(
            editor.resolve(command(editor, "cancel"), current: mac, admitted: true, availability: current), .cancel)
    }

    func testWindowsLimitsAndProtectedAccessWithoutWrites() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let locked = AvenProfile(name: "Locked")
        let owner = try settingsProfileFixture(workspace, locked: locked, file: file)
        let navigation = navigation(windows)
        let scope = navigation.snapshot.scope
        let current = Editor.Availability.windows(selection: selected)
        let blocked = Editor(navigation: navigation, owner: owner, mode: .edit)
        XCTAssertNil(
            blocked.present(
                from: scope, current: windows, admitted: true,
                availability: .windows(selection: .init(profile: locked.id, generation: UUID()))))
        let before = owner.revision
        let editor = Editor(navigation: navigation, owner: owner, mode: .create)
        let data = try XCTUnwrap(editor.present(from: scope, current: windows, admitted: true, availability: current))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? NSDictionary)?["style"] as? String, "windows")
        func validate(_ name: String) -> UInt64? {
            editor.validate(
                revision: editor.revision, name: name, current: windows, admitted: true, availability: current)
        }
        let limit = String(repeating: "🐛", count: 2048)
        XCTAssertNil(validate(limit + "x"))
        let token = try XCTUnwrap(validate(limit))
        XCTAssertEqual(
            editor.resolve(command(editor, "save|\(token)"), current: windows, admitted: true, availability: current),
            .create(name: limit, icon: nil))
        XCTAssertEqual(owner.revision, before)
        XCTAssertNotNil(
            editor.present(
                from: scope, current: windows, admitted: true, availability: current,
                failedSave: command(editor, "save|\(token)")))
        let retry = try XCTUnwrap(validate("Retry"))
        owner.protectedAccessChanged()
        XCTAssertNil(
            editor.resolve(command(editor, "save|\(retry)"), current: windows, admitted: true, availability: current))
        XCTAssertNil(editor.present(from: scope, current: windows, admitted: true, availability: current))
    }
}

extension DesktopProfileEditorTests {
    private func frame(_ data: Data?) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? NSDictionary)
    }

    func testPresetAndNameShareTicketAndFailedDraft() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        let editor = Editor(navigation: navigation, macSource: source, mode: .edit, icons: true)
        func validate(_ preset: Int?, _ name: String = "  Revised  ") -> UInt64? {
            editor.validate(
                revision: editor.revision, name: name, preset: preset, current: mac, admitted: true,
                availability: current)
        }
        func resolve(_ data: Data) -> Editor.Effect? {
            editor.resolve(data, current: mac, admitted: true, availability: current)
        }
        let first = try frame(editor.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertEqual(first["icons"] as? [String: Int], ["selected": 0])
        let last = SpaceSymbols.presets.count - 1
        for invalid: Int? in [nil, -2, last + 1, Int.max, Int.min] {
            let ticket = try XCTUnwrap(validate(last))
            XCTAssertNil(validate(invalid))
            XCTAssertNil(resolve(command(editor, "save|\(ticket)")))
        }
        let stale = try XCTUnwrap(validate(0))
        XCTAssertNil(validate(last, "  "))
        XCTAssertNil(resolve(command(editor, "save|\(stale)")))
        let previous = try XCTUnwrap(validate(0))
        let ticket = try XCTUnwrap(validate(last))
        XCTAssertNil(resolve(command(editor, "save|\(previous)")))
        let save = command(editor, "save|\(ticket)")
        XCTAssertEqual(resolve(save), .edit(selected.profile, name: "Revised", icon: SpaceSymbols.presets[last].symbol))
        XCTAssertNil(resolve(save))
        let retry = try frame(
            editor.present(from: scope, current: mac, admitted: true, availability: current, failedSave: save))
        XCTAssertEqual(retry["name"] as? String, "  Revised  ")
        XCTAssertEqual(retry["icons"] as? [String: Int], ["selected": last])
        XCTAssertEqual(retry["failed"] as? Bool, true)
        XCTAssertNil(resolve(command(editor, "save|\(ticket)")))
        let restore = try XCTUnwrap(validate(-1))
        XCTAssertNil(editor.validate(revision: 1, name: "late", current: mac, admitted: true, availability: current))
        XCTAssertEqual(
            resolve(command(editor, "save|\(restore)")), .edit(selected.profile, name: "Revised", icon: "circle.fill"))
        XCTAssertEqual(workspace.profiles[0].name, " Test ")
    }

    func testCustomIconAndDefaultRemainOwnerOnly() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let person = try XCTUnwrap(SpaceSymbols.presets.firstIndex { $0.symbol == "person.crop.circle.fill" })
        var sample = workspace
        sample.profiles[0].icon = "🐛"
        let current = facts(scope, sample: sample)
        for mode in [Editor.Mode.edit, .create] {
            let editor = Editor(navigation: navigation, macSource: source, mode: mode, icons: true)
            let data = try XCTUnwrap(editor.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("🐛"))
            XCTAssertEqual(try frame(data)["icons"] as? [String: Int], ["selected": mode == .edit ? -1 : person])
            XCTAssertNotNil(
                editor.validate(revision: 1, name: "A", preset: 0, current: mac, admitted: true, availability: current))
            let ticket = try XCTUnwrap(
                editor.validate(revision: 1, name: "A", preset: -1, current: mac, admitted: true, availability: current)
            )
            let expected: Editor.Effect =
                mode == .edit
                ? .edit(selected.profile, name: "A", icon: "🐛") : .create(name: "A", icon: "person.crop.circle.fill")
            XCTAssertEqual(
                editor.resolve(command(editor, "save|\(ticket)"), current: mac, admitted: true, availability: current),
                expected)
        }
        let plain = Editor(navigation: navigation, macSource: source, mode: .edit)
        XCTAssertNil(
            try frame(plain.present(from: scope, current: mac, admitted: true, availability: current))["icons"])
        XCTAssertNil(
            plain.validate(revision: 1, name: "A", preset: 0, current: mac, admitted: true, availability: current))
    }

    func testWindowsExplicitResetSurvivesRetryAndDoesNotRestoreTheOpeningIcon() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var sample = workspace
        sample.profiles[0].icon = "🐛"
        let owner = try settingsProfileFixture(sample, locked: AvenProfile(name: "Locked"), file: file)
        let navigation = navigation(windows)
        let scope = navigation.snapshot.scope
        let current = Editor.Availability.windows(selection: selected)
        let before = owner.revision
        let editor = Editor(navigation: navigation, owner: owner, mode: .edit, icons: true)
        func validate(_ index: Int) -> UInt64? {
            editor.validate(
                revision: editor.revision, name: " Team ", preset: index, current: windows, admitted: true,
                availability: current)
        }
        func resolve(_ event: Data) -> Editor.Effect? {
            editor.resolve(event, current: windows, admitted: true, availability: current)
        }
        let opening = try frame(editor.present(from: scope, current: windows, admitted: true, availability: current))
        XCTAssertEqual(opening["icons"] as? [String: Int], ["selected": -1])
        let keep = try XCTUnwrap(validate(-1))
        let stale = try XCTUnwrap(validate(-2))
        XCTAssertNil(validate(-3))
        XCTAssertNil(resolve(command(editor, "save|\(stale)")))
        let ticket = try XCTUnwrap(validate(-2))
        XCTAssertNil(resolve(command(editor, "save|\(keep)")))
        let save = command(editor, "save|\(ticket)")
        XCTAssertEqual(resolve(save), .edit(selected.profile, name: "Team", icon: nil))
        XCTAssertNil(resolve(save))
        let retry = try frame(
            editor.present(from: scope, current: windows, admitted: true, availability: current, failedSave: save))
        XCTAssertEqual(retry["icons"] as? [String: Int], ["selected": -2])
        XCTAssertEqual(retry["name"] as? String, " Team ")
        XCTAssertNotNil(validate(-2))
        let restore = try XCTUnwrap(validate(-1))
        XCTAssertEqual(resolve(command(editor, "save|\(restore)")), .edit(selected.profile, name: "Team", icon: "🐛"))
        XCTAssertEqual(owner.revision, before)
    }

    func testWindowsPresetCreationAndRevocation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let owner = try settingsProfileFixture(workspace, locked: AvenProfile(name: "Locked"), file: file)
        let navigation = navigation(windows)
        let scope = navigation.snapshot.scope
        let current = Editor.Availability.windows(selection: selected)
        let before = owner.revision
        for preset in [-2, -1, 0, 1] {
            let editor = Editor(navigation: navigation, owner: owner, mode: .create, icons: true)
            let initial = try frame(
                editor.present(from: scope, current: windows, admitted: true, availability: current))
            XCTAssertEqual(initial["icons"] as? [String: Int], ["selected": -1])
            let ticket = try XCTUnwrap(
                editor.validate(
                    revision: 1, name: " Team ", preset: preset, current: windows, admitted: true, availability: current
                ))
            let save = command(editor, "save|\(ticket)")
            if preset == 1 {
                owner.protectedAccessChanged()
                XCTAssertNil(editor.resolve(save, current: windows, admitted: true, availability: current))
                XCTAssertFalse(editor.isCurrent(current: windows, admitted: true, availability: current))
            } else {
                XCTAssertEqual(
                    editor.resolve(save, current: windows, admitted: true, availability: current),
                    .create(name: "Team", icon: preset < 0 ? nil : "circle.fill"))
                XCTAssertEqual(owner.revision, before)
            }
        }
    }
}

extension DesktopProfileEditorTests {
    func testMacEmojiCommitAndRetryKeepOneGraphemeAndRevokeOldTickets() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        var sample = workspace
        sample.profiles[0].icon = "🇬🇪"
        let current = facts(scope, sample: sample)
        let editor = Editor(navigation: navigation, macSource: source, mode: .edit, emoji: true)
        func icons(_ failure: Data? = nil) throws -> NSDictionary {
            let page = try frame(
                editor.present(from: scope, current: mac, admitted: true, availability: current, failedSave: failure))
            return try XCTUnwrap(page["icons"] as? NSDictionary)
        }
        func validate(_ index: Int?, _ text: String?) -> UInt64? {
            editor.validate(
                revision: editor.revision, name: " Team ", preset: index, emoji: text, current: mac, admitted: true,
                availability: current)
        }
        func resolve(_ event: Data) -> Editor.Effect? {
            editor.resolve(event, current: mac, admitted: true, availability: current)
        }
        XCTAssertEqual(try icons(), ["selected": -1, "emoji": "🇬🇪"])
        let composed = "👩🏽‍💻"
        XCTAssertEqual(editor.normalizeEmoji(composed + "🌊"), composed)
        XCTAssertEqual(Array(editor.normalizeEmoji("e\u{301}x").utf8), Array("e\u{301}".utf8))
        XCTAssertEqual(editor.normalizeEmoji(""), "")
        let invalid: [(Int?, String?)] = [
            (-1, nil), (nil, ""), (-1, ""), (-1, "😀😀"), (-1, "house.fill"), (-1, "\u{0}"), (-2, ""),
            (0, composed), (SpaceSymbols.presets.count, ""),
        ]
        for (index, text) in invalid {
            let valid = try XCTUnwrap(validate(-1, composed))
            XCTAssertNil(validate(index, text))
            XCTAssertNil(resolve(command(editor, "save|\(valid)")))
        }
        let ticket = try XCTUnwrap(validate(-1, composed))
        let save = command(editor, "save|\(ticket)")
        XCTAssertEqual(resolve(save), .edit(selected.profile, name: "Team", icon: composed))
        XCTAssertNil(resolve(save))
        XCTAssertEqual(try icons(save), ["selected": -1, "emoji": composed])
        let clear = try XCTUnwrap(validate(0, ""))
        XCTAssertNil(
            editor.validate(
                revision: 1, name: "old", preset: -1, emoji: "X", current: mac, admitted: true, availability: current))
        let cleared = command(editor, "save|\(clear)")
        XCTAssertEqual(resolve(cleared), .edit(selected.profile, name: "Team", icon: "circle.fill"))
        XCTAssertEqual(try icons(cleared), ["selected": 0, "emoji": ""])
        XCTAssertNotNil(validate(1, ""))
        XCTAssertEqual(resolve(command(editor, "cancel")), .cancel)
        XCTAssertNil(validate(-1, composed))
        XCTAssertEqual(sample.profiles[0].icon, "🇬🇪")
    }

    func testUnsupportedStoredEmojiRequiresNativeEditor() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        for icon in ["\u{7F}", "e" + String(repeating: "\u{301}", count: 8192)] {
            var sample = workspace
            sample.profiles[0].icon = icon
            let current = facts(scope, sample: sample)
            let editor = Editor(navigation: navigation, macSource: source, mode: .edit, emoji: true)
            XCTAssertNil(editor.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertFalse(editor.isCurrent(current: mac, admitted: true, availability: current))
        }
    }

    func testLegacyModesRejectEmojiAndRevokeTicket() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        for enabled in [false, true] {
            let editor = Editor(navigation: navigation, macSource: source, mode: .edit, icons: enabled)
            XCTAssertNotNil(editor.present(from: scope, current: mac, admitted: true, availability: current))
            let preset: Int? = enabled ? 0 : nil
            let valid = try XCTUnwrap(
                editor.validate(
                    revision: 1, name: "A", preset: preset, current: mac, admitted: true, availability: current))
            XCTAssertNil(
                editor.validate(
                    revision: 1, name: "A", preset: preset, emoji: "", current: mac, admitted: true,
                    availability: current))
            XCTAssertNil(
                editor.resolve(command(editor, "save|\(valid)"), current: mac, admitted: true, availability: current))
        }
    }

    func testWindowsEmojiLimitsTrimAndResetDoNotRestoreCustomIcon() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var sample = workspace
        sample.profiles[0].icon = "🐛"
        let owner = try settingsProfileFixture(sample, locked: AvenProfile(name: "Locked"), file: file)
        let navigation = navigation(windows)
        let scope = navigation.snapshot.scope
        let current = Editor.Availability.windows(selection: selected)
        let before = owner.revision
        let editor = Editor(navigation: navigation, owner: owner, mode: .edit, emoji: true)
        func icons(_ failure: Data? = nil) throws -> NSDictionary {
            let page = try frame(
                editor.present(
                    from: scope, current: windows, admitted: true, availability: current, failedSave: failure))
            return try XCTUnwrap(page["icons"] as? NSDictionary)
        }
        func validate(_ index: Int, _ text: String) -> UInt64? {
            editor.validate(
                revision: editor.revision, name: " Team ", preset: index, emoji: text, current: windows, admitted: true,
                availability: current)
        }
        func resolve(_ event: Data) -> Editor.Effect? {
            editor.resolve(event, current: windows, admitted: true, availability: current)
        }
        XCTAssertEqual(try icons(), ["selected": -1, "emoji": "🐛"])
        let key = " house.fill "
        XCTAssertEqual(editor.normalizeEmoji(key), key)
        let units = String(repeating: " ", count: 63) + "x"
        let bytes = String(repeating: "\u{3000}", count: 42) + "é"
        for invalid in [units + " ", bytes + " ", "xy", "a\u{0}", "\t🐈", " x\n"] {
            let valid = try XCTUnwrap(validate(-1, units))
            XCTAssertNil(validate(-1, invalid))
            XCTAssertNil(resolve(command(editor, "save|\(valid)")))
        }
        XCTAssertNotNil(validate(-1, bytes))
        XCTAssertNil(validate(-2, "🐛"))
        XCTAssertNil(validate(1, "🐛"))
        let cases: [(Int, String, String?)] = [
            (-1, "👩🏽‍💻", "👩🏽‍💻"), (-1, key, "house.fill"), (-1, "  🐈  ", "🐈"), (-2, "", nil), (-1, "", nil),
            (1, "", "house.fill"),
        ]
        for (index, raw, icon) in cases {
            let ticket = try XCTUnwrap(validate(index, raw))
            let save = command(editor, "save|\(ticket)")
            XCTAssertEqual(resolve(save), .edit(selected.profile, name: "Team", icon: icon))
            XCTAssertEqual(try icons(save), ["selected": index, "emoji": raw])
        }
        XCTAssertEqual(owner.revision, before)
        let ticket = try XCTUnwrap(validate(-1, "🐈"))
        owner.protectedAccessChanged()
        XCTAssertNil(resolve(command(editor, "save|\(ticket)")))
        XCTAssertNil(validate(-1, "🐈"))
    }
}
