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
    func testRenderedDropDepthChangesOnlyTheLeadingEdge() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for animationsDisabled in [false, true] {
            let drag = TabDragSession(), moving = UUID(), destination = UUID()
            let host = NSHostingView(
                rootView: TabDragOverlay(store: store).environmentObject(drag)
                    .transaction { $0.disablesAnimations = animationsDisabled }
                    .tint(.red).background(.white))
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 320, height: 120), styleMask: .borderless,
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { drag.cancel(); window.contentView = nil; window.close() }
            for width: CGFloat in [260, 380] {
                host.frame = CGRect(x: 0, y: 0, width: width, height: 120)
                for indent: CGFloat in [0, 16, 0] {
                    let line = CGRect(x: 8 + indent, y: 70, width: width - 16 - indent, height: 2)
                    drag.register(
                        destination, frame: host.bounds, priority: 1, insertion: { _, _ in line }, receive: { _, _ in })
                    drag.update(moving, at: CGPoint(x: 20, y: 20), startingAt: .zero, sourceFrame: .zero)
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(300))
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    var left = bitmap.pixelsWide, right = -1
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                                color.redComponent > 0.8, color.greenComponent < 0.5, color.blueComponent < 0.5
                            else { continue }
                            left = min(left, x); right = max(right, x)
                        }
                    }
                    let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                    XCTAssertGreaterThanOrEqual(right, left)
                    XCTAssertEqual(CGFloat(left) / scale, line.minX, accuracy: 1)
                    XCTAssertEqual(CGFloat(right + 1) / scale, width - 8, accuracy: 1)
                    if let renders = ProcessInfo.processInfo.environment["AVEN_SELECTION_RENDERS"] {
                        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        try data.write(
                            to: URL(fileURLWithPath: renders).appendingPathComponent(
                                "indicator-\(Int(width))-\(Int(indent))-immediate-\(animationsDisabled).png"))
                    }
                }
            }
        }
    }

    @MainActor
    func testDroppingBackOnTheRetainedSourceKeepsItsOrder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let first = AvenTab(url: URL(string: "https://example.test/first")!)
        let second = AvenTab(url: URL(string: "https://example.test/second")!)
        store.workspace.spaces[0].tabs = [first, second]
        let before = store.workspace
        let drag = TabDragSession()
        let host = NSHostingView(
            rootView: TabList(store: store, edit: { _ in }).environmentObject(drag)
                .transaction { $0.disablesAnimations = true })
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { drag.cancel(); window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        let source = try XCTUnwrap(
            drag.destinations.values.filter { $0.priority == 2 }.min { $0.frame.minY < $1.frame.minY }
        ).frame
        drag.update(
            first.id, at: CGPoint(x: source.midX + 8, y: source.midY),
            startingAt: CGPoint(x: source.midX, y: source.midY), sourceFrame: source)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        drag.finish()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(store.workspace.spaces[0].tabs.map(\.id), before.spaces[0].tabs.map(\.id))
    }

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
        XCTAssertEqual(try XCTUnwrap(drag.insertionFrame).midY, frame.minY - 1.5, accuracy: 0.1)
        drag.finish()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(try XCTUnwrap(store.tab(regular.id)).pinned)
        XCTAssertNil(store.tab(regular.id)?.folderID)
        XCTAssertEqual(store.space.pinnedItems, [.tab(regular.id), .folder(store.space.folders[0].id)])
    }

    @MainActor
    func testFollowingRowKeepsItsFrameWhileTheSourceSlotIsRetained() async throws {
        let drag = TabDragSession(), source = UUID(), row = UUID(), sample = DropFrameSample()
        let host = NSHostingView(
            rootView: DropFrameProbe(id: row, sample: sample)
                .environmentObject(drag)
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
        XCTAssertEqual(try XCTUnwrap(sample.frame), initial)
        drag.cancel()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(try XCTUnwrap(sample.frame), initial)
    }
}
