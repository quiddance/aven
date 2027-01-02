import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopFolderMenuTests: XCTestCase {
    private typealias Menu = DesktopFolderMenu

    private struct Fixture {
        let owner: DesktopWorkspace
        let binding: DesktopSidebarBinding
        let state: DesktopSidebarState
        let file: URL
        var source: Menu.Source

        func open() throws -> (NSDictionary, String) {
            let bytes = try XCTUnwrap(binding.presentFolderMenu(state, current: source))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            let session = try XCTUnwrap(frame["session"] as? String)
            return (frame, "1|\(session)|1|")
        }

        func resolve(_ event: String) -> Menu.Proposal? {
            binding.resolveFolderMenu(Data(event.utf8), state: state, current: source)
        }
    }

    private func fixture(
        _ folders: [AvenFolder], _ target: UUID, host: DesktopDynamicPreview.Host = .mac, tabs: [AvenTab] = []
    ) throws -> Fixture {
        var workspace = Workspace()
        workspace.spaces[0].folders = folders
        workspace.spaces[0].tabs = tabs
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try JSONEncoder().encode(workspace).write(to: file, options: .withoutOverwriting)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let token = try XCTUnwrap(binding.present(state)?.token)
        let source = Menu.Source(
            window: state.windowID, space: state.spaceID, presentation: token, folder: target, host: host,
            ticket: 1, admitted: true, isPrivate: false, editing: false, sharing: false)
        return Fixture(owner: owner, binding: binding, state: state, file: file, source: source)
    }

    func testNativeChoicesRetainDuplicateIdentitiesAndNeverMoveContents() throws {
        let parent = AvenFolder(name: "Parent")
        var source = AvenFolder(name: "Source")
        source.parentID = parent.id
        var child = AvenFolder(name: "Child")
        child.parentID = source.id
        var pin = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/private")), pinned: true)
        pin.folderID = source.id
        let first = AvenFolder(name: "Same")
        let second = AvenFolder(name: "Same")
        let cases: [(String, Menu.Action)] = [
            ("rename", .rename), ("icon", .changeIcon), ("new", .newSubfolder), ("top", .move(under: nil)),
            ("move|0", .move(under: first.id)), ("move|1", .move(under: second.id)),
            ("remove", .removeMovingContentsUp),
        ]
        for host in [DesktopDynamicPreview.Host.mac, .windows] {
            for (command, action) in cases {
                let f = try fixture([parent, source, child, first, second], source.id, host: host, tabs: [pin])
                let original = try Data(contentsOf: f.file)
                let before = f.owner.snapshot
                let (frame, prefix) = try f.open()
                XCTAssertEqual(frame["style"] as? String, host.rawValue)
                XCTAssertEqual(frame["destinations"] as? [String], ["Same", "Same"])
                XCTAssertEqual(frame["top"] as? Bool, true)
                XCTAssertEqual(frame["create"] as? Bool, true)
                XCTAssertFalse(frame.description.contains(first.id.uuidString))
                XCTAssertFalse(frame.description.contains("private"))
                let expected = Menu.Proposal(
                    window: f.state.windowID, space: f.state.spaceID, folder: source.id, action: action)
                XCTAssertEqual(f.resolve(prefix + command), expected)
                XCTAssertNil(f.resolve(prefix + command))
                XCTAssertEqual(f.owner.snapshot, before)
                XCTAssertEqual(try Data(contentsOf: f.file), original)
            }
        }
    }

    func testWindowsOmitsEmptyMoveSubmenuButKeepsOtherCommands() throws {
        let folder = AvenFolder(name: "Only")
        let mac = try fixture([folder], folder.id)
        XCTAssertNil(mac.binding.presentFolderMenu(mac.state, current: mac.source))
        for command in ["rename", "move|0", "top"] {
            let windows = try fixture([folder], folder.id, host: .windows)
            let (frame, prefix) = try windows.open()
            XCTAssertEqual(frame["top"] as? Bool, false)
            XCTAssertEqual(frame["destinations"] as? [String], [])
            let proposal = windows.resolve(prefix + command)
            if command == "rename" {
                XCTAssertEqual(proposal?.action, .rename)
            } else {
                XCTAssertNil(proposal)
            }
            XCTAssertNil(windows.resolve(prefix + "rename"))
        }
    }

    func testDepthCycleAndUnavailableHeaders() throws {
        var chain = [AvenFolder(name: "a")]
        for _ in 1..<FolderTree.maximumLevels {
            var folder = AvenFolder(name: "a")
            folder.parentID = chain.last?.id
            chain.append(folder)
        }
        let leaf = try XCTUnwrap(chain.last)
        let deep = try fixture(chain, leaf.id)
        let (frame, prefix) = try deep.open()
        XCTAssertEqual(frame["create"] as? Bool, false)
        XCTAssertNil(deep.resolve(prefix + "new"))
        XCTAssertNil(deep.resolve(prefix + "top"))
        let root = try fixture(chain, chain[0].id)
        XCTAssertNil(root.binding.presentFolderMenu(root.state, current: root.source))
        let extra = AvenFolder(name: "Extra")
        let move = try fixture(chain + [extra], extra.id)
        let (options, movePrefix) = try move.open()
        XCTAssertEqual((options["destinations"] as? [String])?.count, chain.count - 1)
        XCTAssertNil(move.resolve(movePrefix + "move|\(chain.count - 1)"))
        chain[0].collapsed = true
        let hidden = try fixture(chain, leaf.id)
        XCTAssertNil(hidden.binding.presentFolderMenu(hidden.state, current: hidden.source))
        let token = LiveFolderSource(service: .github)
        var live = AvenFolder(name: token.service.rawValue)
        live.live = token
        let service = try fixture([live, extra], live.id)
        XCTAssertNil(service.binding.presentFolderMenu(service.state, current: service.source))
    }

    func testDelayedReplyCannotRetireANewerMenu() throws {
        let folder = AvenFolder(name: "Folder")
        var f = try fixture([folder, AvenFolder(name: "Other")], folder.id)
        let old = f
        let (_, first) = try old.open()
        f.source.presentation = try XCTUnwrap(f.binding.present(f.state)?.token)
        f.source.ticket += 1
        let (_, second) = try f.open()
        XCTAssertNil(old.resolve(first + "remove"))
        XCTAssertNil(f.resolve(first + "remove"))
        XCTAssertNil(old.resolve(second + "remove"))
        XCTAssertEqual(f.resolve(second + "rename")?.action, .rename)
        XCTAssertNil(f.resolve(second + "rename"))
    }

    func testStaleMenuAndNoncanonicalEventsCannotRetry() throws {
        let folder = AvenFolder(name: "Folder")
        let other = AvenFolder(name: "Other")
        let folders = [folder, other]
        for command in ["top", "move|00", "move|1", "move|-1", "rename|", "remove|0"] {
            let f = try fixture(folders, folder.id)
            let (_, prefix) = try f.open()
            XCTAssertNil(f.resolve(prefix + command))
            XCTAssertNil(f.resolve(prefix + "rename"))
        }
        for change in 0...8 {
            var f = try fixture(folders, folder.id)
            let (_, prefix) = try f.open()
            let original = f.source
            switch change {
            case 0: f.source.ticket += 1
            case 1: f.source.admitted = false
            case 2: f.source.editing = true
            case 3: f.source.sharing = true
            case 4: f.source.folder = other.id
            case 5: f.source.host = .windows
            case 6: XCTAssertNotNil(f.binding.present(f.state))
            case 7: f.source.isPrivate = true
            default:
                let wire = "1|\(f.state.windowID)|\(f.state.spaceID)|\(original.presentation)|folder|\(folder.id)"
                XCTAssertNotNil(f.binding.resolve(Data(wire.utf8), state: f.state))
            }
            XCTAssertNil(f.resolve(prefix + "remove"))
            f.source = original
            XCTAssertNil(f.resolve(prefix + "remove"))
        }
    }
}
