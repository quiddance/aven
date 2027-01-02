import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpaceItemEditorTests: XCTestCase {
    private typealias Editor = DesktopSpaceItemEditor
    private let kinds: [Editor.Kind] = [.assignedProfile, .folder]
    private let store = UUID()
    private let workspace: Workspace = {
        var sample = Workspace()
        let other = AvenProfile(name: "Work")
        sample.profiles.append(other)
        sample.spaces.append(AvenSpace(name: "Inactive", profileID: other.id))
        return sample
    }()

    private func mac(
        _ target: Editor.Scope, _ sample: Workspace? = nil, revision: UInt64 = 1,
        isPrivate: Bool = false, admitted: Bool = true, grants: Set<UUID>? = nil
    ) -> Editor.Source {
        let model = sample ?? workspace
        return .init(
            scope: target, admitted: admitted,
            availability: .macOS(
                source: store, revision: revision, workspace: model,
                isPrivate: isPrivate, accessible: grants ?? Set(model.profiles.map(\.id))))
    }

    private func command(_ editor: Editor, _ suffix: String) -> Data {
        Data("1|\(editor.session.uuidString)|\(editor.revision)|\(suffix)".utf8)
    }

    private func check(_ editor: Editor, _ current: Editor.Source, style: String, failed: Data? = nil) throws {
        let frame = try XCTUnwrap(editor.present(current, failedSave: failed))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": editor.session.uuidString, "style": style,
                "mode": "create", "name": failed == nil ? "" : " Work ", "failed": failed != nil,
                "revision": failed == nil ? 1 : 2,
            ])
    }

    private func save(_ editor: Editor, _ current: Editor.Source) throws -> Data {
        let ticket = try XCTUnwrap(editor.validate(revision: editor.revision, name: " Work ", current: current))
        return command(editor, "save|\(ticket)")
    }

    func testMacAddressesCurrentAndInactiveSpacesAndClosesImmediately() throws {
        for space in workspace.spaces {
            let scope = Editor.Scope(window: UUID(), space: space.id, generation: UUID())
            let source = mac(scope)
            let menu = DesktopSpaceProfileMenu(scope: scope, macSource: store)
            XCTAssertNotNil(menu.present(source))
            let request = Data("1|\(menu.session.uuidString)|1|new".utf8)
            XCTAssertEqual(menu.resolve(request, current: source), .newProfile(space: space.id))
            for kind in kinds {
                let editor = Editor(scope: scope, macSource: store, kind: kind)
                try check(editor, source, style: "mac")
                XCTAssertNotEqual(editor.session, menu.session)
                for invalid in ["", "  \u{a0}", "bad\nname", String(repeating: "é", count: 8193)] {
                    let stale = try save(editor, source)
                    XCTAssertNil(editor.validate(revision: 1, name: invalid, current: source))
                    XCTAssertNil(editor.resolve(stale, current: source))
                }
                let old = try save(editor, source)
                let bytes = try save(editor, source)
                XCTAssertNil(editor.resolve(old, current: source))
                XCTAssertNil(editor.resolve(request, current: source))
                XCTAssertNil(editor.validate(revision: 0, name: "", current: source))
                let expected: Editor.Effect =
                    kind == .folder
                    ? .folder(space: space.id, name: "Work")
                    : .assignedProfile(space: space.id, name: "Work", icon: "person.crop.circle.fill")
                XCTAssertEqual(editor.resolve(bytes, current: source), expected)
                XCTAssertNil(editor.resolve(bytes, current: source))
                XCTAssertNil(editor.present(source, failedSave: bytes))
                XCTAssertNil(editor.present(source))
            }
        }
        XCTAssertEqual(workspace.profiles.count, 2)
        XCTAssertTrue(workspace.spaces.allSatisfy { $0.folders.isEmpty })
    }

    func testLossOfAuthorityRetiresBothFormsEvenOnLateEdits() throws {
        let target = Editor.Scope(window: UUID(), space: workspace.spaces[1].id, generation: UUID())
        let source = mac(target)
        var duplicate = workspace
        duplicate.spaces.append(workspace.spaces[1])
        var missing = workspace
        missing.spaces.removeLast()
        var reassigned = workspace
        reassigned.spaces[1].profileID = workspace.profiles[0].id
        var protected = workspace
        protected.spaces[1].protection = .init(method: .password)
        var shared = workspace
        shared.spaces[0].profileID = workspace.profiles[1].id
        shared.spaces[0].protection = .init(method: .password)
        var ambiguous = workspace
        ambiguous.profiles.append(workspace.profiles[1])
        for kind in kinds {
            for change in [
                mac(target, revision: 2), mac(target, isPrivate: true), mac(target, admitted: false),
                mac(target, grants: [workspace.profiles[0].id]), mac(target, protected), mac(target, ambiguous),
                mac(target, shared), mac(target, duplicate), mac(target, missing), mac(target, reassigned),
                mac(.init(window: target.window, space: target.space, generation: UUID())),
                mac(.init(window: target.window, space: workspace.spaces[0].id, generation: target.generation)),
                mac(.init(window: UUID(), space: target.space, generation: target.generation)),
            ] {
                let editor = Editor(scope: target, macSource: store, kind: kind)
                try check(editor, source, style: "mac")
                let bytes = try save(editor, source)
                XCTAssertNil(editor.validate(revision: 0, name: "Late", current: change))
                XCTAssertNil(editor.resolve(bytes, current: source))
                XCTAssertNil(editor.present(source))
            }
        }
    }

    func testWindowsRetryRequiresExactSubmissionAndLiveWindow() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let owner = try settingsProfileFixture(workspace, locked: AvenProfile(name: "Secret"), file: file)
        let before = owner.rawSnapshot
        let target = workspace.spaces[1].id
        let locked = try XCTUnwrap(before?.spaces.first { $0.protection != nil })
        for kind in kinds {
            func open(_ window: UUID, _ space: UUID) -> (Editor, Editor.Source) {
                let scope = Editor.Scope(window: window, space: space, generation: UUID())
                return (
                    Editor(scope: scope, owner: owner, kind: kind),
                    .init(scope: scope, admitted: true, availability: .windows)
                )
            }
            let (denied, protected) = open(owner.primaryWindowID, locked.id)
            XCTAssertNil(denied.present(protected))
            let (editor, source) = open(owner.primaryWindowID, target)
            try check(editor, source, style: "windows")
            XCTAssertNil(editor.validate(revision: 1, name: String(repeating: "🐛", count: 2049), current: source))
            let bytes = try save(editor, source)
            let expected: Editor.Effect =
                kind == .folder
                ? .folder(space: target, name: "Work")
                : .assignedProfile(space: target, name: "Work", icon: nil)
            XCTAssertEqual(editor.resolve(bytes, current: source), expected)
            XCTAssertNil(editor.present(source))
            XCTAssertNil(editor.present(source, failedSave: command(editor, "cancel")))
            try check(editor, source, style: "windows", failed: bytes)
            XCTAssertNil(editor.resolve(bytes, current: source))
            let retry = try save(editor, source)
            XCTAssertEqual(editor.resolve(command(editor, "cancel"), current: source), .cancel)
            XCTAssertNil(editor.resolve(retry, current: source))
            XCTAssertNil(editor.present(source))
            var child = owner.openRegularWindow(from: nil)
            let (other, context) = open(try XCTUnwrap(child?.id), target)
            try check(other, context, style: "windows")
            let pending = try save(other, context)
            child = nil
            XCTAssertNil(other.resolve(pending, current: context))
            let (stale, current) = open(owner.primaryWindowID, target)
            try check(stale, current, style: "windows")
            let staleSave = try save(stale, current)
            XCTAssertEqual(stale.resolve(staleSave, current: current), expected)
            owner.protectedAccessChanged()
            XCTAssertNil(stale.present(current, failedSave: staleSave))
        }
        XCTAssertEqual(owner.rawSnapshot, before)
    }
}
