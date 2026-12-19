import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

extension TabDragSession {
    func folderHeaderDestination(for folder: UUID, moving: UUID) -> (UUID, Destination)? {
        destinations.first { id, destination in
            let frame = destination.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let top = CGPoint(x: frame.midX, y: frame.minY + 3)
            // The title highlights the folder. Its upper edge identifies which folder it precedes.
            guard destination.cue?(moving, center) == .area(id),
                case .insertion(_, .pins, let before, _) = destination.cue?(moving, top)
            else { return false }
            return before == folder
        }
    }
}

final class FolderDropTests: XCTestCase {
    @MainActor
    func testFolderHeaderAcceptsSingleAndMultipleTabsWithoutChangingDisclosure() async throws {
        for collapsed in [false, true] {
            for multiple in [false, true] {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: directory) }
                let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
                defer { store.shutdown() }
                store.addFolder(name: "Projects")
                let folder = store.space.folders[0].id
                if collapsed { store.toggleFolder(folder) }
                store.navigate("https://example.test/existing")
                let existing = try XCTUnwrap(store.selectedTab?.id)
                store.placeTab(existing, in: .folder(folder))
                for name in ["first", "second"] { store.navigate("https://example.test/" + name) }
                let ids = store.space.tabs.filter { $0.id != existing }.map(\.id), moving = try XCTUnwrap(ids.first)
                let selected = multiple ? ids : [moving]
                let drag = TabDragSession()
                let host = NSHostingView(
                    rootView: HStack {
                        TabList(store: store, edit: { _ in }).frame(width: 280)
                        Spacer()
                    }
                    .environmentObject(drag)
                    .transaction { $0.disablesAnimations = true })
                let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
                host.frame = bounds
                defer { drag.cancel() }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                let (id, target) = try XCTUnwrap(drag.folderHeaderDestination(for: folder, moving: moving))
                let point = CGPoint(x: target.frame.midX, y: target.frame.midY)
                let edge = CGPoint(x: point.x, y: target.frame.minY + 3)
                let title = TabDropTarget.folderHeader(folder)
                for position in [point, edge, point] {
                    drag.update(moving, at: position, startingAt: .zero, sourceFrame: .zero, tabs: selected)
                    XCTAssertEqual(drag.targetID, id)
                    XCTAssertEqual(title.showsHighlight(insertionFrame: drag.insertionFrame), position == point)
                    XCTAssertEqual(drag.insertionFrame == nil, position == point)
                }
                drag.finish()
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertNil(drag.targetID)
                XCTAssertNil(drag.insertionFrame)
                XCTAssertEqual(store.space.tabs.filter { $0.folderID == folder }.map(\.id), selected + [existing])
                XCTAssertEqual(store.space.folders[0].collapsed, collapsed)
            }
        }
    }

}
