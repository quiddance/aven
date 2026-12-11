import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class FolderIconPickerTests: XCTestCase {
    @MainActor
    func testFolderPresetsRenderInCompactLightAndDarkEditors() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.addFolder(name: "Reference")
        let folder = try XCTUnwrap(store.space.folders.first?.id)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for symbol in ["circle.fill", "skull", "🛠️"] {
                store.setFolderIcon(folder, icon: symbol)
                let original = store.workspace
                let view = TabEditor(edit: .folderIcon(folder), store: store)
                    .environment(\.colorScheme, scheme).background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 350, height: 400), styleMask: .titled, backing: .buffered,
                    defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.setContentSize(host.fittingSize)
                window.makeKeyAndOrderFront(nil)
                defer { window.contentView = nil; window.close() }
                try await Task.sleep(for: .milliseconds(100))
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.fittingSize.width, 350, accuracy: 1)
                XCTAssertLessThanOrEqual(host.fittingSize.height, 440)
                XCTAssertEqual(store.workspace, original, "Opening the editor must not change the folder icon")
                func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
                let scroll = try XCTUnwrap(descendants(host).compactMap { $0 as? NSScrollView }.first)
                XCTAssertEqual(scroll.bounds.height, 194, accuracy: 1)
                XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).bounds.height, scroll.bounds.height)
                if let output = ProcessInfo.processInfo.environment["AVEN_FOLDER_ICON_RENDERS"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let url = URL(fileURLWithPath: output).appendingPathComponent("folder-\(name)-\(symbol).png")
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
                }
                var expected = symbol
                if name == "light", symbol == "circle.fill" {
                    let point = host.convert(CGPoint(x: 99, y: host.isFlipped ? 87 : host.bounds.height - 87), to: nil)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try XCTUnwrap(
                            NSEvent.mouseEvent(
                                with: type, location: point, modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                        window.sendEvent(event)
                    }
                    try await Task.sleep(for: .milliseconds(100))
                    expected = "house.fill"
                }
                let save = try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                        keyCode: 36))
                XCTAssertTrue(window.performKeyEquivalent(with: save))
                XCTAssertEqual(store.space.folders.first?.icon, expected)
                let saved = try WorkspaceSnapshot.decode(Data(contentsOf: store.workspaceURL)).workspace
                XCTAssertEqual(saved.spaces[0].folders.first?.icon, expected)
            }
        }
    }
}
