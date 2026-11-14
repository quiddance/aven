import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

@MainActor
private final class DropFrameSample {
    var frame: CGRect?
}

private struct DropFrameProbe: View {
    let id: UUID
    let sample: DropFrameSample
    var body: some View {
        Color.clear.frame(width: 300, height: 37)
            .background(
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .global)
                    Color.clear.onAppear { sample.frame = frame }.onChange(of: frame) { _, value in sample.frame = value
                    }
                }
            )
            .modifier(TabRowMotion(item: .tab(id)))
    }
}

final class TabDropGeometryTests: XCTestCase {
    @MainActor
    func testRootPinDropBeforeTheFirstFolderDoesNotReserveASpacer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let regular = AvenTab(url: URL(string: "https://example.com/regular")!)
        store.workspace.spaces[0].tabs = [regular]
        store.workspace.spaces[0].folders = [AvenFolder(name: "Projects")]
        let drag = TabDragSession(), sample = DropFrameSample()
        let host = NSHostingView(
            rootView: TabList(store: store, edit: { _ in })
                .environmentObject(drag)
                .background {
                    GeometryReader { geometry in
                        Color.clear.onAppear { sample.frame = geometry.frame(in: .global) }
                    }
                }
                .transaction { $0.disablesAnimations = true })
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 500)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { drag.cancel(); window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        let frame = try XCTUnwrap(sample.frame)
        drag.update(
            regular.id, at: CGPoint(x: frame.midX, y: frame.minY + 0.5), startingAt: .zero, sourceFrame: frame)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(try XCTUnwrap(drag.insertionFrame).midY, frame.minY, accuracy: 0.1)
        drag.finish()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(try XCTUnwrap(store.tab(regular.id)).pinned)
        XCTAssertNil(store.tab(regular.id)?.folderID)
    }

    @MainActor
    func testGlobalRowFrameAlreadyIncludesTheSourceRemovalOffset() async throws {
        let drag = TabDragSession(), source = UUID(), row = UUID(), sample = DropFrameSample()
        let host = NSHostingView(
            rootView: DropFrameProbe(id: row, sample: sample)
                .environmentObject(drag)
                .environment(\.tabStackOrder, TabStackOrder(items: [.tab(source), .tab(row)]))
                .transaction { $0.disablesAnimations = true })
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close(); drag.finish() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        let initial = try XCTUnwrap(sample.frame)
        drag.update(source, at: .zero, startingAt: .zero, sourceFrame: initial)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(try XCTUnwrap(sample.frame).minY, initial.minY - 40)
    }
}
