import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPinnedURLEditorTests: XCTestCase {
    private typealias Editor = DesktopPinnedURLEditor
    private let store = UUID()
    private let saved = "https://saved.invalid/start"
    private let edited = "https://edited.invalid/path"
    private let current = "https://current.invalid/"
    private let window = UUID()
    private let generation = UUID()
    private let tab = UUID()

    private func fixture() throws -> Workspace {
        var sample = Workspace()
        var space = AvenSpace(name: "Inactive", profileID: sample.profiles[0].id)
        var pin = AvenTab(id: tab, url: try XCTUnwrap(URL(string: saved)), pinned: true)
        pin.url = try XCTUnwrap(URL(string: current))
        space.tabs = [pin]
        sample.spaces.append(space)
        return sample
    }

    private func source(_ model: Workspace, grants: Set<UUID>? = nil, revision: UInt64 = 1) -> Editor.Source {
        .init(
            scope: .init(window: window, space: model.spaces[1].id, generation: generation),
            admitted: true,
            availability: .macOS(
                source: store, revision: revision, workspace: model,
                isPrivate: false, accessible: grants ?? Set(model.profiles.map(\.id))))
    }

    private func command(_ editor: Editor, _ suffix: String) -> Data {
        Data("1|\(editor.session.uuidString)|\(editor.revision)|\(suffix)".utf8)
    }

    private func check(
        _ editor: Editor, _ context: Editor.Source, _ address: String, style: String = "mac",
        failed: Data? = nil
    ) throws {
        let frame = try XCTUnwrap(editor.present(context, failedSave: failed))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": editor.session.uuidString, "style": style, "mode": "edit",
                "revision": failed == nil ? 1 : 2, "name": address, "failed": failed != nil,
            ])
    }

    private func save(_ editor: Editor, _ context: Editor.Source, _ address: String) throws -> Data {
        let ticket = try XCTUnwrap(editor.validate(revision: editor.revision, name: address, current: context))
        return command(editor, "save|\(ticket)")
    }

    func testMacAddressAndFallbackPreservePageAndClose() throws {
        var model = try fixture()
        for (initial, destination) in [(saved, edited), (current, "about:blank")] {
            let context = source(model)
            let editor = Editor(scope: context.scope, macSource: store, tab: tab)
            try check(editor, context, initial)
            for bad in [
                "", "not a URL", "javascript:void(0)", edited + "\n", edited + String(repeating: "a", count: 16384),
            ] {
                let previous = try save(editor, context, initial)
                XCTAssertNil(editor.validate(revision: 1, name: bad, current: context))
                XCTAssertNil(editor.resolve(previous, current: context))
            }
            let old = try save(editor, context, saved)
            let bytes = try save(editor, context, "  \(destination) ")
            XCTAssertNil(editor.resolve(old, current: context))
            XCTAssertNil(editor.validate(revision: 0, name: "stale", current: context))
            XCTAssertEqual(
                editor.resolve(bytes, current: context),
                .save(space: context.scope.space, tab: tab, address: destination))
            XCTAssertNil(editor.resolve(bytes, current: context))
            XCTAssertNil(editor.present(context, failedSave: bytes))
            XCTAssertEqual(model.spaces[1].tabs[0].url.absoluteString, current)
            model.spaces[1].tabs[0].pinnedURL = nil
        }
    }

    func testReplacementRemovalAndEligibilityLossRetireTheEditor() throws {
        var model = try fixture()
        let website = AvenProfile(name: "Other")
        model.profiles.append(website)
        model.spaces[1].tabs[0].profileID = website.id
        let context = source(model)
        var changes = [
            source(model, grants: [website.id]), source(model, grants: [model.profiles[0].id]),
            source(model, revision: 2),
        ]
        var replaced = context
        replaced.scope = .init(window: window, space: context.scope.space, generation: UUID())
        changes.append(replaced)
        var denied = context
        denied.admitted = false
        changes.append(denied)
        var protected = model
        protected.spaces[1].protection = .init(method: .password)
        changes.append(source(protected))
        var duplicate = model
        duplicate.spaces[0].tabs.append(model.spaces[1].tabs[0])
        changes.append(source(duplicate))
        var removed = model
        removed.spaces[1].tabs.removeAll()
        changes.append(source(removed))
        let changed = try XCTUnwrap(URL(string: "https://changed.invalid/"))
        let edits: [(inout AvenTab) -> Void] = [
            { $0.pinned = false }, { $0.essential = true }, { $0.folioID = UUID() },
            { $0.profileID = nil }, { $0.folderID = UUID() }, { $0.id = UUID() },
            { $0.pinnedURL = nil }, { $0.pinnedURL = $0.url },
            { $0.url = changed },
            { $0.liveItem = .init(key: "managed", url: $0.url, title: "Managed") },
        ]
        for edit in edits {
            var sample = model
            edit(&sample.spaces[1].tabs[0])
            changes.append(source(sample))
        }
        for change in changes {
            let menu = DesktopPinnedURLMenu(scope: context.scope, macSource: store, tab: tab)
            XCTAssertNotNil(menu.present(context))
            let replace = Data("1|\(menu.session.uuidString)|1|replace".utf8)
            XCTAssertNil(menu.resolve(replace, current: change))
            XCTAssertNil(menu.resolve(replace, current: context))
            let editor = Editor(scope: context.scope, macSource: store, tab: tab)
            try check(editor, context, saved)
            let bytes = try save(editor, context, edited)
            XCTAssertNil(editor.resolve(bytes, current: change))
            XCTAssertNil(editor.resolve(bytes, current: context))
            XCTAssertNil(editor.present(context))
        }
    }

    func testWindowsWebOnlyAndExactRetryWithoutMutation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let sample = try fixture()
        let owner = try settingsProfileFixture(sample, locked: AvenProfile(name: "Locked"), file: file)
        let before = owner.rawSnapshot
        let target = Editor.Scope(window: owner.primaryWindowID, space: sample.spaces[1].id, generation: generation)
        let context = Editor.Source(scope: target, admitted: true, availability: .windows)
        let editor = Editor(scope: target, owner: owner, tab: tab)
        try check(editor, context, saved, style: "windows")
        for bad in [
            "about:blank", "chrome://settings/", "https://name@example.invalid/",
            edited + String(repeating: "a", count: 4096),
        ] {
            XCTAssertNil(editor.validate(revision: 1, name: bad, current: context))
        }
        let raw = "  \(edited) "
        let bytes = try save(editor, context, raw)
        XCTAssertEqual(editor.resolve(bytes, current: context), .save(space: target.space, tab: tab, address: edited))
        XCTAssertNil(editor.present(context))
        XCTAssertNil(editor.present(context, failedSave: command(editor, "cancel")))
        try check(editor, context, raw, style: "windows", failed: bytes)
        XCTAssertNil(editor.resolve(bytes, current: context))
        let retry = try save(editor, context, raw)
        XCTAssertEqual(editor.resolve(command(editor, "cancel"), current: context), .cancel)
        XCTAssertNil(editor.resolve(retry, current: context))
        XCTAssertEqual(owner.rawSnapshot, before)

        let stale = Editor(scope: target, owner: owner, tab: tab)
        try check(stale, context, saved, style: "windows")
        let submit = try save(stale, context, raw)
        XCTAssertNotNil(stale.resolve(submit, current: context))
        owner.protectedAccessChanged()
        XCTAssertNil(stale.present(context, failedSave: submit))
    }
}
