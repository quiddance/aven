import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
private final class ConnectedRowFrames {
    var frames: [UUID: CGRect] = [:]
}

final class ConnectedTabAppearanceTests: XCTestCase {
    @MainActor
    func testConnectionsDoNotChangeRowGeometry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let tabs = (0..<5).map { AvenTab(url: url, title: "Tab \($0)") }
        let source = tabs[1].id
        store.workspace.spaces[0].tabs = tabs
        store.workspace.spaces[0].selectedTabID = source
        let sample = ConnectedRowFrames()
        let list = TabList(store: store, edit: { _ in })
            .environmentObject(TabDragSession())
            .environment(\.sidebarDropEnabled, false)
            .overlayPreferenceValue(SidebarRowBounds.self) { anchors in
                GeometryReader { proxy in
                    let frames = Dictionary(
                        uniqueKeysWithValues: tabs.compactMap { tab in
                            anchors[.row(.tab(tab.id))].map { (tab.id, proxy[$0]) }
                        })
                    Color.clear.onChange(of: frames, initial: true) { _, value in sample.frames = value }
                }
            }
        let host = NSHostingView(rootView: list)
        host.frame = CGRect(x: 0, y: 0, width: 270, height: 420)
        func measure() async throws -> [CGRect] {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
            XCTAssertNil(host.window)
            return try tabs.map { try XCTUnwrap(sample.frames[$0.id]) }
        }
        let original = try await measure()
        let pitch = original[2].minY - original[1].minY
        XCTAssertEqual(pitch, 40)
        let connection = UUID()
        store.workspace.spaces[0].tabs[1].connectionID = connection
        store.workspace.spaces[0].tabs[2].connectionID = connection
        let grouped = try await measure()
        XCTAssertEqual(grouped, original)
        store.workspace.spaces[0].tabs[2].connectionID = nil
        let separated = try await measure()
        XCTAssertEqual(separated, original)
        let copy = try XCTUnwrap(store.duplicateTab(source))
        let inserted = try await measure()
        for index in original.indices {
            XCTAssertEqual(inserted[index], original[index].offsetBy(dx: 0, dy: index > 1 ? pitch : 0))
        }
        store.closeTab(copy)
        let restored = try await measure()
        XCTAssertEqual(restored, original)
    }

    @MainActor
    func testConnectedRowsInBothAppearances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let source = AvenTab(url: url, title: "Field notes")
        let last = AvenTab(url: url, title: "Reading list")
        var workspace = store.workspace
        workspace.spaces[0].tabs = [AvenTab(url: url, title: "Inbox"), source, last]
        workspace.spaces[0].selectedTabID = source.id
        for title in ["Walking routes", "Trail map"] {
            let adoption = workspace.adoptRendererTab(
                UUID(), opener: source.id, profile: workspace.spaces[0].profileID, url: url, title: title)
            guard case .adopted = adoption else { return XCTFail("Missing tab") }
        }
        let duplicate = try XCTUnwrap(workspace.duplicateTab(last.id, websiteProfile: nil))
        for dark in [false, true] {
            for paired in [false, true] {
                var snapshot = workspace
                if paired {
                    snapshot.spaces[0].selectedTabID = duplicate
                } else {
                    snapshot.spaces[0].tabs.removeLast()
                }
                store.workspace = snapshot
                let size = CGSize(width: 270, height: paired ? 370 : 320)
                let view = TabList(store: store, edit: { _ in })
                    .environmentObject(TabDragSession())
                    .frame(width: size.width, height: size.height)
                    .background(Color(white: dark ? 0.15 : 0.95))
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .transaction { $0.animation = nil }
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                XCTAssertNil(host.window)
                if let path = ProcessInfo.processInfo.environment["AVEN_CONNECTED_TAB_EVIDENCE"] {
                    let name = (paired ? "paired-" : "") + (dark ? "dark.png" : "light.png")
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: path).appendingPathComponent(name))
                }
                // The outer gutter contains only the group surface, even for the selected row.
                let scale = CGFloat(bitmap.pixelsWide) / size.width
                func intensity(_ x: Int, _ y: Int) throws -> CGFloat {
                    let color = bitmap.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))
                    return try XCTUnwrap(color?.usingColorSpace(.sRGB)).redComponent
                }
                let outside = try intensity(2, 200)
                let inside = try intensity(6, 200)
                XCTAssertGreaterThan((inside - outside) * (dark ? 1 : -1), 0.03)
                for y in 160...240 {
                    XCTAssertEqual(try intensity(6, y), inside, accuracy: 0.01, "Group seam at \(y)")
                }
                XCTAssertEqual(try intensity(6, 120), outside, accuracy: 0.01)
                let center = 135
                XCTAssertEqual(try intensity(center, 143), inside, accuracy: 0.01)
                XCTAssertEqual(try intensity(center, 257), inside, accuracy: 0.01)
                XCTAssertEqual(try intensity(center, 260), outside, accuracy: 0.01)
                if paired {
                    XCTAssertEqual(try intensity(center, 263), inside, accuracy: 0.01)
                    XCTAssertEqual(try intensity(center, 337), inside, accuracy: 0.01)
                    XCTAssertNotEqual(try intensity(center, 330), inside, accuracy: 0.01)
                } else {
                    XCTAssertEqual(try intensity(6, 280), outside, accuracy: 0.01)
                }
            }
        }
    }
}
