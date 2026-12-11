import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class LiveFolderViewsTests: XCTestCase {
    @MainActor
    func testIntegrationSettingsAndEditorsFitAndRenderWithoutLoadingPins() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        for service in LiveFolderService.allCases {
            var source = LiveFolderSource(service: service)
            if service == .github { source.activityPeriod = .week }
            if service == .feeds { source.feeds = [try XCTUnwrap(URL(string: "https://example.test/feed.xml"))] }
            if service == .jira { source.site = URL(string: "https://example.atlassian.net") }
            var workspace = store.workspace
            _ = workspace.configureLiveFolder(source, inSpace: store.space.id)
            store.workspace = workspace
        }
        try store.workspace.validate()
        for scheme in [ColorScheme.light, .dark] {
            try await render(
                LiveFolderSettings(store: store).environment(\.colorScheme, scheme),
                size: NSSize(width: 640, height: 550), name: "settings-\(scheme)")
        }
        let shared = AvenSpace(name: "Another Space", profileID: store.space.profileID)
        store.workspace.spaces.append(shared)
        try await render(
            LiveFolderSettings(store: store, spaceID: shared.id).environment(\.colorScheme, .dark),
            size: NSSize(width: 640, height: 550), name: "shared-profile")
        for service in LiveFolderService.allCases where service != .feeds {
            try await render(
                LiveFolderConnectionEditor(store: store, spaceID: shared.id, service: service)
                    .environment(\.colorScheme, .dark), size: NSSize(width: 482, height: 622),
                name: "website-\(service.rawValue)")
        }
        for service in LiveFolderService.allCases {
            try await render(
                LiveFolderConnectionEditor(store: store, spaceID: store.space.id, service: service)
                    .environment(\.colorScheme, .dark), size: NSSize(width: 482, height: 622),
                name: "editor-\(service.rawValue)")
        }
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    private func render<V: View>(_ view: V, size: NSSize, name: String) async throws {
        let host = NSHostingView(
            rootView: view.frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.appearance = NSAppearance(named: name.contains("light") ? .aqua : .darkAqua)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(NSApplication.shared.isActive)
        if let path = ProcessInfo.processInfo.environment["AVEN_LIVE_FOLDER_RENDERS"] {
            let directory = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent(name + ".png"))
        }
    }
}
