import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpaceCreationTests: XCTestCase {
    private typealias Editor = DesktopSpaceCreation
    private let workspace = Workspace()
    private let store = UUID()
    private let window = UUID()
    private let generation = UUID()
    private var scope: Editor.Scope {
        .init(window: window, profile: workspace.profiles[0].id, generation: generation)
    }

    private func mac(
        _ sample: Workspace? = nil, opening: Editor.Scope? = nil, source: UUID? = nil, revision: UInt64 = 1,
        admitted: Bool = true, isPrivate: Bool = false, accessible: Set<UUID>? = nil
    ) -> Editor.Source {
        .init(
            scope: opening ?? scope, admitted: admitted,
            availability: .macOS(
                source: source ?? store, revision: revision, workspace: sample ?? workspace, isPrivate: isPrivate,
                accessible: accessible ?? Set((sample ?? workspace).profiles.map(\.id))))
    }

    private func command(_ editor: Editor, _ suffix: String) -> Data {
        Data("1|\(editor.session.uuidString)|\(editor.revision)|\(suffix)".utf8)
    }

    func testExistingProfileCreationAndExactFailureRetry() throws {
        let editor = Editor(scope: scope, macSource: store, symbol: "👩🏽‍💻")
        let current = mac()
        func present(_ failed: Data? = nil) throws -> NSDictionary {
            let data = try XCTUnwrap(editor.present(current, failedSave: failed))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        func validate(_ name: String) -> UInt64? {
            editor.validate(revision: editor.revision, name: name, selected: 0, newName: "", current: current)
        }
        XCTAssertEqual(
            try present(),
            [
                "version": 1, "session": editor.session.uuidString, "revision": 1, "style": "mac", "mode": "create",
                "profiles": ["labels": [workspace.profiles[0].name], "selected": 0, "newName": ""],
                "name": "", "failed": false,
            ])
        XCTAssertNil(validate(""))
        for bad in [" \u{a0}\u{2003}", "two\nlines", String(repeating: "é", count: 8193)] {
            let valid = try XCTUnwrap(validate("Work"))
            XCTAssertNil(validate(bad))
            XCTAssertNil(editor.resolve(command(editor, "save|\(valid)"), current: current))
        }
        let name = "  Atlas 🐛  "
        let ticket = try XCTUnwrap(validate(name))
        for suffix in ["save|0\(ticket)", "save|+\(ticket)", "save|\(ticket)\n", "cancel|1"] {
            XCTAssertNil(editor.resolve(command(editor, suffix), current: current))
        }
        let save = command(editor, "save|\(ticket)")
        let cancel = command(editor, "cancel")
        let expected = Editor.Effect.create(name: "Atlas 🐛", symbol: "👩🏽‍💻", profile: scope.profile)
        XCTAssertEqual(editor.resolve(save, current: current), expected)
        XCTAssertNil(editor.resolve(save, current: current))
        XCTAssertNil(editor.resolve(cancel, current: current))
        XCTAssertNil(editor.present(current))
        XCTAssertNil(editor.present(current, failedSave: cancel))
        XCTAssertEqual(
            try present(save),
            [
                "version": 1, "session": editor.session.uuidString, "revision": 2, "style": "mac", "mode": "create",
                "profiles": ["labels": [workspace.profiles[0].name], "selected": 0, "newName": ""],
                "name": name, "failed": true,
            ])
        let retry = try XCTUnwrap(validate(name))
        XCTAssertGreaterThan(retry, ticket)
        XCTAssertNil(editor.validate(revision: 1, name: "Late", selected: 0, newName: "", current: current))
        XCTAssertNil(editor.resolve(save, current: current))
        XCTAssertNil(editor.resolve(cancel, current: current))
        XCTAssertNil(editor.resolve(command(editor, "save|\(ticket)"), current: current))
        XCTAssertEqual(editor.resolve(command(editor, "save|\(retry)"), current: current), expected)
        XCTAssertNil(editor.present(current, failedSave: save))
        editor.retire()
        XCTAssertNil(editor.present(current))
        XCTAssertEqual(workspace.spaces.count, 1)
    }

    func testSelectionSwitchAndInlineCreationPreserveRawRetry() throws {
        var sample = workspace
        let other = AvenProfile(name: sample.profiles[0].name)
        sample.profiles.insert(other, at: 0)
        sample.profiles.append(AvenProfile(name: "Denied"))
        let current = mac(sample, accessible: [scope.profile, other.id])
        let editor = Editor(scope: scope, macSource: store, symbol: "circle.fill")
        let name = " Atlas "
        let profile = " \(other.name)  "
        func check(_ selected: Int, failed: Data? = nil) throws {
            let data = try XCTUnwrap(editor.present(current, failedSave: failed))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(frame["name"] as? String, failed == nil ? "" : name)
            XCTAssertEqual(
                frame["profiles"] as? NSDictionary,
                [
                    "labels": [other.name, other.name], "selected": selected, "newName": failed == nil ? "" : profile,
                ])
        }
        func validate(_ selected: Int, _ newName: String) -> UInt64? {
            editor.validate(
                revision: editor.revision, name: name, selected: selected, newName: newName, current: current)
        }
        try check(1)
        XCTAssertNotNil(validate(0, " "))
        XCTAssertNotNil(validate(0, String(repeating: "é", count: 8192)))
        for (index, bad) in [
            (-1, ""), (3, ""), (2, " "), (2, ""), (0, "a\nb"), (2, String(repeating: "é", count: 8193)),
            (0, String(repeating: "é", count: 8193)),
        ] {
            let ticket = try XCTUnwrap(validate(0, ""))
            XCTAssertNil(validate(index, bad))
            XCTAssertNil(editor.resolve(command(editor, "save|\(ticket)"), current: current))
        }
        let first = try XCTUnwrap(validate(2, profile))
        let switched = try XCTUnwrap(validate(0, profile))
        XCTAssertNil(editor.resolve(command(editor, "save|\(first)"), current: current))
        let save = command(editor, "save|\(switched)")
        XCTAssertEqual(
            editor.resolve(save, current: current), .create(name: "Atlas", symbol: "circle.fill", profile: other.id))
        try check(0, failed: save)
        let inline = try XCTUnwrap(validate(2, profile))
        let add = command(editor, "save|\(inline)")
        XCTAssertEqual(
            editor.resolve(add, current: current),
            .createWithProfile(
                name: "Atlas", symbol: "circle.fill", profileName: other.name, profileIcon: "person.crop.circle.fill"))
        XCTAssertNil(editor.present(current, failedSave: save))
        try check(2, failed: add)
        XCTAssertEqual(sample.profiles.count, 3)
    }

    func testOrderedEligibilityRecheckedBeforeDispatchAndRetry() throws {
        var sample = workspace
        let other = AvenProfile(name: "é")
        sample.profiles.append(other)
        sample.profiles.append(AvenProfile(name: other.name))
        var reordered = sample
        reordered.profiles.swapAt(1, 2)
        var relabeled = sample
        relabeled.profiles[1].name = "e\u{301}"
        var protected = sample
        var space = AvenSpace(name: "Locked", profileID: other.id)
        space.protection = .init(method: .password)
        protected.spaces.append(space)
        let current = mac(sample)
        for changed in [mac(reordered), mac(relabeled), mac(protected), mac(sample, accessible: [scope.profile])] {
            for submitted in [false, true] {
                let editor = Editor(scope: scope, macSource: store, symbol: "circle.fill")
                XCTAssertNotNil(editor.present(current))
                let ticket = try XCTUnwrap(
                    editor.validate(revision: 1, name: "Atlas", selected: 1, newName: "", current: current))
                let save = command(editor, "save|\(ticket)")
                if submitted {
                    XCTAssertNotNil(editor.resolve(save, current: current))
                    XCTAssertNil(editor.present(changed, failedSave: save))
                    XCTAssertNil(editor.present(current, failedSave: save))
                } else {
                    XCTAssertNil(editor.resolve(save, current: changed))
                    XCTAssertNil(editor.resolve(save, current: current))
                }
                XCTAssertFalse(editor.isCurrent(current))
            }
        }
    }

    func testListAndEscapedRetryBounds() throws {
        func open() -> Editor { Editor(scope: scope, macSource: store, symbol: "circle.fill") }
        var sample = workspace
        sample.profiles += (1...255).map { _ in AvenProfile(name: "A") }
        XCTAssertNotNil(open().present(mac(sample)))
        sample.profiles.append(AvenProfile(name: "A"))
        XCTAssertNil(open().present(mac(sample)))
        sample = workspace
        sample.profiles.append(AvenProfile(name: String(repeating: "a", count: 4097)))
        XCTAssertNil(open().present(mac(sample)))
        sample = workspace
        sample.profiles += (1...12).map { _ in AvenProfile(name: String(repeating: "a", count: 4096)) }
        let current = mac(sample)
        let editor = open()
        XCTAssertNotNil(editor.present(current))
        let ticket = try XCTUnwrap(editor.validate(revision: 1, name: "A", selected: 0, newName: "", current: current))
        XCTAssertNil(
            editor.validate(
                revision: 1, name: "A", selected: 0, newName: String(repeating: "\"", count: 8192), current: current))
        XCTAssertNil(editor.resolve(command(editor, "save|\(ticket)"), current: current))
        XCTAssertNotNil(editor.validate(revision: 1, name: "A", selected: 0, newName: "B", current: current))
    }

    func testMacAuthorityChangesAndDuplicateProfilesRetireTheDialog() throws {
        var duplicate = workspace
        duplicate.profiles.append(workspace.profiles[0])
        var protected = workspace
        protected.spaces[0].protection = .init(method: .password)
        var renamed = workspace
        renamed.profiles[0].name = "Changed"
        var missing = workspace
        missing.profiles = []
        for changed in [
            mac(duplicate), mac(protected), mac(renamed), mac(missing), mac(source: UUID()), mac(revision: 2),
            mac(admitted: false), mac(isPrivate: true), mac(accessible: []),
            mac(opening: .init(window: window, profile: scope.profile, generation: UUID())),
            mac(opening: .init(window: UUID(), profile: scope.profile, generation: generation)),
            mac(opening: .init(window: window, profile: UUID(), generation: generation)),
            Editor.Source(scope: scope, admitted: true, availability: .windows),
        ] {
            let editor = Editor(scope: scope, macSource: store, symbol: "circle.fill")
            XCTAssertNotNil(editor.present(mac()))
            let id = try XCTUnwrap(
                editor.validate(revision: 1, name: "Atlas", selected: 0, newName: "", current: mac()))
            let save = command(editor, "save|\(id)")
            XCTAssertNil(editor.resolve(save, current: changed))
            XCTAssertNil(editor.resolve(save, current: mac()))
            XCTAssertNil(editor.present(mac()))
        }
    }

    func testInvalidSymbolAndDenialWhileSaveIsPending() throws {
        for symbol in ["", " ", "\u{0}", "unknown.icon"] {
            let editor = Editor(scope: scope, macSource: store, symbol: symbol)
            XCTAssertNil(editor.present(mac()))
        }
        let editor = Editor(scope: scope, macSource: store, symbol: "circle.fill")
        XCTAssertNotNil(editor.present(mac()))
        let ticket = try XCTUnwrap(
            editor.validate(revision: 1, name: "First", selected: 0, newName: "", current: mac()))
        let save = command(editor, "save|\(ticket)")
        XCTAssertNotNil(editor.resolve(save, current: mac()))
        XCTAssertFalse(editor.isCurrent(mac(accessible: [])))
        XCTAssertNil(editor.present(mac(), failedSave: save))
    }

    func testWindowsWindowAndProfileAuthorityAndNoMutation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let locked = AvenProfile(name: "Locked")
        let owner = try settingsProfileFixture(workspace, locked: locked, file: file)
        func open(_ window: UUID, _ profile: UUID) -> (Editor, Editor.Source) {
            let target = Editor.Scope(window: window, profile: profile, generation: generation)
            return (
                Editor(scope: target, owner: owner, symbol: "circle.fill"),
                .init(scope: target, admitted: true, availability: .windows)
            )
        }
        for (editor, current) in [open(UUID(), scope.profile), open(owner.primaryWindowID, locked.id)] {
            XCTAssertNil(editor.present(current))
        }
        let (inline, inlineSource) = open(owner.primaryWindowID, scope.profile)
        let frame = try XCTUnwrap(inline.present(inlineSource))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        let choices = try XCTUnwrap(fields["profiles"] as? NSDictionary)
        XCTAssertEqual(choices["labels"] as? [String], [workspace.profiles[0].name])
        for selection in [0, 1] {
            let valid = try XCTUnwrap(
                inline.validate(
                    revision: 1, name: "A", selected: selection, newName: String(repeating: "🐛", count: 2048),
                    current: inlineSource))
            XCTAssertNil(
                inline.validate(
                    revision: 1, name: "A", selected: selection, newName: String(repeating: "🐛", count: 2048) + "a",
                    current: inlineSource))
            XCTAssertNil(inline.resolve(command(inline, "save|\(valid)"), current: inlineSource))
        }
        let add = try XCTUnwrap(
            inline.validate(revision: 1, name: "A", selected: 1, newName: " B ", current: inlineSource))
        XCTAssertEqual(
            inline.resolve(command(inline, "save|\(add)"), current: inlineSource),
            .createWithProfile(name: "A", symbol: "circle.fill", profileName: "B", profileIcon: nil))

        let before = owner.rawSnapshot
        let revision = owner.revision
        let (editor, current) = open(owner.primaryWindowID, scope.profile)
        let data = try XCTUnwrap(editor.present(current))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? NSDictionary)?["style"] as? String, "windows")
        XCTAssertNil(
            editor.validate(
                revision: 1, name: String(repeating: "🐛", count: 2049), selected: 0, newName: "", current: current))
        let ticket = try XCTUnwrap(
            editor.validate(revision: 1, name: " Atlas ", selected: 0, newName: "", current: current))
        let save = command(editor, "save|\(ticket)")
        XCTAssertEqual(
            editor.resolve(save, current: current),
            .create(name: "Atlas", symbol: "circle.fill", profile: scope.profile))
        XCTAssertEqual(owner.rawSnapshot, before)
        XCTAssertEqual(owner.revision, revision)
        XCTAssertNotNil(editor.present(current, failedSave: save))
        let cancel = command(editor, "cancel")
        XCTAssertEqual(editor.resolve(cancel, current: current), .cancel)
        XCTAssertNil(editor.resolve(cancel, current: current))
        XCTAssertNil(editor.present(current))

        var child = owner.openRegularWindow(from: nil)
        let (other, childSource) = open(try XCTUnwrap(child?.id), scope.profile)
        XCTAssertNotNil(other.present(childSource))
        let fresh = try XCTUnwrap(
            other.validate(revision: 1, name: "Atlas", selected: 0, newName: "", current: childSource))
        child = nil
        XCTAssertNil(other.resolve(command(other, "save|\(fresh)"), current: childSource))

        let (stale, source) = open(owner.primaryWindowID, scope.profile)
        XCTAssertNotNil(stale.present(source))
        owner.protectedAccessChanged()
        XCTAssertNil(stale.validate(revision: 0, name: "Late", selected: 0, newName: "", current: source))
        XCTAssertFalse(stale.isCurrent(source))
        XCTAssertNil(stale.present(source))
    }
}

extension DesktopSpaceCreationTests {
    func testSpacePresetRequiresAnExplicitCatalogChoice() throws {
        let current = mac()
        let emoji = "👩🏽‍💻"
        XCTAssertNil(Editor(scope: scope, macSource: store, symbol: emoji, icons: true).present(current))
        let plain = Editor(scope: scope, macSource: store, symbol: emoji)
        XCTAssertNotNil(plain.present(current))
        XCTAssertNil(plain.validate(revision: 1, name: "A", selected: 0, newName: "", preset: 0, current: current))
        let editor = Editor(scope: scope, macSource: store, symbol: "house.fill", icons: true)
        let frame = try XCTUnwrap(editor.present(current))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(fields["icons"] as? [String: Int], ["selected": 1])
        XCTAssertNotNil(fields["profiles"])
        func validate(_ preset: Int?) -> UInt64? {
            editor.validate(revision: 1, name: "A", selected: 0, newName: "", preset: preset, current: current)
        }
        for invalid: Int? in [nil, -1, -2, Int.min, SpaceSymbols.presets.count, Int.max] {
            let previous = try XCTUnwrap(validate(0))
            XCTAssertNil(validate(invalid))
            XCTAssertNil(editor.resolve(command(editor, "save|\(previous)"), current: current))
        }
        let last = SpaceSymbols.presets.count - 1
        let ticket = try XCTUnwrap(validate(last))
        XCTAssertEqual(
            editor.resolve(command(editor, "save|\(ticket)"), current: current),
            .create(name: "A", symbol: SpaceSymbols.presets[last].symbol, profile: scope.profile))
    }

    func testSpaceIconAndProfileRetryShareAuthority() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let owner = try settingsProfileFixture(workspace, locked: AvenProfile(name: "Locked"), file: file)
        let before = owner.rawSnapshot
        let opening = Editor.Scope(window: owner.primaryWindowID, profile: scope.profile, generation: generation)
        let current = Editor.Source(scope: opening, admitted: true, availability: .windows)
        let editor = Editor(scope: opening, owner: owner, symbol: "circle.fill", icons: true)
        XCTAssertNotNil(editor.present(current))
        func validate(_ selected: Int, _ preset: Int) -> UInt64? {
            editor.validate(
                revision: editor.revision, name: " Atlas ", selected: selected, newName: " Team ", preset: preset,
                current: current)
        }
        let stale = try XCTUnwrap(validate(0, 0))
        let inline = try XCTUnwrap(validate(1, 1))
        XCTAssertNil(editor.resolve(command(editor, "save|\(stale)"), current: current))
        let save = command(editor, "save|\(inline)")
        XCTAssertEqual(
            editor.resolve(save, current: current),
            .createWithProfile(name: "Atlas", symbol: "house.fill", profileName: "Team", profileIcon: nil))
        XCTAssertNil(editor.resolve(save, current: current))
        let data = try XCTUnwrap(editor.present(current, failedSave: save))
        let retry = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(retry["name"] as? String, " Atlas ")
        XCTAssertEqual(retry["failed"] as? Bool, true)
        XCTAssertEqual(retry["icons"] as? [String: Int], ["selected": 1])
        let choices = try XCTUnwrap(retry["profiles"] as? NSDictionary)
        XCTAssertEqual(choices["newName"] as? String, " Team ")
        XCTAssertEqual(choices["selected"] as? Int, 1)
        let ticket = try XCTUnwrap(validate(0, 1))
        XCTAssertNil(editor.resolve(save, current: current))
        XCTAssertEqual(owner.rawSnapshot, before)
        owner.protectedAccessChanged()
        XCTAssertNil(editor.resolve(command(editor, "save|\(ticket)"), current: current))
        XCTAssertFalse(editor.isCurrent(current))
    }
}
