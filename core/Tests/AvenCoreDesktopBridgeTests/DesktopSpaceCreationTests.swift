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
        admitted: Bool = true, isPrivate: Bool = false, accessible: Bool = true
    ) -> Editor.Source {
        .init(
            scope: opening ?? scope, admitted: admitted,
            availability: .macOS(
                source: source ?? store, revision: revision, workspace: sample ?? workspace, isPrivate: isPrivate,
                accessible: accessible))
    }

    private func command(_ editor: Editor, _ suffix: String) -> Data {
        Data("1|\(editor.session.uuidString)|\(editor.revision)|\(suffix)".utf8)
    }

    func testNameOnlyCreationAndExactFailureRetry() throws {
        let editor = Editor(scope: scope, macSource: store, symbol: "👩🏽‍💻")
        let current = mac()
        func present(_ failed: Data? = nil) throws -> NSDictionary {
            let data = try XCTUnwrap(editor.present(current, failedSave: failed))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        func validate(_ name: String) -> UInt64? {
            editor.validate(revision: editor.revision, name: name, current: current)
        }
        XCTAssertEqual(
            try present(),
            [
                "version": 1, "session": editor.session.uuidString, "revision": 1, "style": "mac", "mode": "create",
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
                "name": name, "failed": true,
            ])
        let retry = try XCTUnwrap(validate(name))
        XCTAssertGreaterThan(retry, ticket)
        XCTAssertNil(editor.validate(revision: 1, name: "Late", current: current))
        XCTAssertNil(editor.resolve(save, current: current))
        XCTAssertNil(editor.resolve(cancel, current: current))
        XCTAssertNil(editor.resolve(command(editor, "save|\(ticket)"), current: current))
        XCTAssertEqual(editor.resolve(command(editor, "save|\(retry)"), current: current), expected)
        XCTAssertNil(editor.present(current, failedSave: save))
        editor.retire()
        XCTAssertNil(editor.present(current))
        XCTAssertEqual(workspace.spaces.count, 1)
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
            mac(admitted: false), mac(isPrivate: true), mac(accessible: false),
            mac(opening: .init(window: window, profile: scope.profile, generation: UUID())),
            mac(opening: .init(window: UUID(), profile: scope.profile, generation: generation)),
            mac(opening: .init(window: window, profile: UUID(), generation: generation)),
            Editor.Source(scope: scope, admitted: true, availability: .windows),
        ] {
            let editor = Editor(scope: scope, macSource: store, symbol: "circle.fill")
            XCTAssertNotNil(editor.present(mac()))
            let id = try XCTUnwrap(editor.validate(revision: 1, name: "Atlas", current: mac()))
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
        let ticket = try XCTUnwrap(editor.validate(revision: 1, name: "First", current: mac()))
        let save = command(editor, "save|\(ticket)")
        XCTAssertNotNil(editor.resolve(save, current: mac()))
        XCTAssertFalse(editor.isCurrent(mac(accessible: false)))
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
        let before = owner.rawSnapshot
        let revision = owner.revision
        let (editor, current) = open(owner.primaryWindowID, scope.profile)
        let data = try XCTUnwrap(editor.present(current))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? NSDictionary)?["style"] as? String, "windows")
        XCTAssertNil(editor.validate(revision: 1, name: String(repeating: "🐛", count: 2049), current: current))
        let ticket = try XCTUnwrap(editor.validate(revision: 1, name: " Atlas ", current: current))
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
        let fresh = try XCTUnwrap(other.validate(revision: 1, name: "Atlas", current: childSource))
        child = nil
        XCTAssertNil(other.resolve(command(other, "save|\(fresh)"), current: childSource))

        let (stale, source) = open(owner.primaryWindowID, scope.profile)
        XCTAssertNotNil(stale.present(source))
        owner.protectedAccessChanged()
        XCTAssertNil(stale.validate(revision: 0, name: "Late", current: source))
        XCTAssertFalse(stale.isCurrent(source))
        XCTAssertNil(stale.present(source))
    }
}
