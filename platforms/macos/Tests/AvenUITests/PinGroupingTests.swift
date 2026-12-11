import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class PinGroupingTests: XCTestCase {
    @MainActor
    func testDropCreatesFolderAndFocusesInlineNameWhileOptionCreatesSplit() async throws {
        for split in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let state = directory.appendingPathComponent("workspace.json")
            let store = AvenStore(engine: nil, stateURL: state)
            defer { store.shutdown() }
            for name in ["target", "moving"] {
                store.navigate("https://example.test/" + name)
                store.placeTab(try XCTUnwrap(store.selectedTab?.id), in: .pins)
            }
            let target = store.space.tabs[0].id, moving = store.space.tabs[1].id
            let drag = TabDragSession()
            drag.joinSplit = { id, plan in
                store.applySplit(plan.ids, layout: plan.layout, focus: id, beside: plan.anchor)
            }
            var modalEdits = 0
            let host = NSHostingView(
                rootView: TabList(store: store, edit: { _ in modalEdits += 1 })
                    .environmentObject(drag)
                    .transaction { $0.disablesAnimations = true })
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 300, height: 500),
                styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            defer { drag.cancel(); window.contentView = nil; window.close() }
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            let destination = try XCTUnwrap(
                drag.destinations.values.first {
                    if case .insertion(_, _, _, let grouped) = $0.cue?(
                        moving, CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                    {
                        return grouped == target
                    }
                    return false
                })
            let point = CGPoint(x: destination.frame.midX, y: destination.frame.midY)
            drag.update(moving, at: point, startingAt: .zero, sourceFrame: .zero, modifiers: [])
            XCTAssertNil(drag.sidebarSplit)
            if split {
                drag.update(moving, at: point, startingAt: .zero, sourceFrame: .zero, modifiers: .option)
                XCTAssertEqual(Set(try XCTUnwrap(drag.sidebarSplit).ids), Set([target, moving]))
            }
            drag.finish()
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(modalEdits, 0)
            if split {
                XCTAssertTrue(store.space.folders.isEmpty)
                XCTAssertEqual(Set(try XCTUnwrap(store.space.splits.first).tabIDs), Set([target, moving]))
                XCTAssertTrue(store.space.tabs.allSatisfy(\.pinned))
            } else {
                let folder = try XCTUnwrap(store.space.folders.first)
                XCTAssertEqual(folder.name, "New Folder")
                XCTAssertFalse(folder.collapsed)
                XCTAssertTrue(store.space.tabs.allSatisfy { $0.pinned && $0.folderID == folder.id })
                XCTAssertTrue(store.space.splits.isEmpty)
                let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
                XCTAssertTrue(editor.isFieldEditor)
                XCTAssertEqual(editor.string, "New Folder")
                editor.insertText("Research", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                let enter = try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: "\r",
                        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
                window.sendEvent(enter)
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(store.space.folders.first?.name, "Research")
            }
            XCTAssertEqual(try Workspace.load(from: state), store.workspace)
            try store.workspace.validate()
        }
    }
}
