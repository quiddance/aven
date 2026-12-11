import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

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
                let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host; host.frame = bounds
                defer { drag.cancel(); window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                let target = try XCTUnwrap(
                    drag.destinations.values.first {
                        if case .insertion(_, .folder(let id), _, _) = $0.cue?(
                            moving, CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                        {
                            return id == folder
                        }
                        return false
                    })
                let point = CGPoint(x: target.frame.midX, y: target.frame.midY)
                drag.update(moving, at: point, startingAt: .zero, sourceFrame: .zero, tabs: selected)
                XCTAssertNotNil(drag.targetID)
                XCTAssertEqual(try XCTUnwrap(drag.insertionFrame).minX, target.frame.minX + 16, accuracy: 0.5)
                drag.finish()
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(store.space.tabs.filter { $0.folderID == folder }.map(\.id), selected + [existing])
                XCTAssertEqual(store.space.folders[0].collapsed, collapsed)
            }
        }
    }

}
