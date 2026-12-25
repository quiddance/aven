import AvenCore
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SiteAppearanceEditorTests: XCTestCase {
    @MainActor
    func testEditorFitsWithTransparencyOffAndDoesNotCommitWhileRendering() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        var rule = SiteTransparencyRule(host: "example.test", enabled: false, css: "article { line-height: 1.6; }")
        rule.customCSSEnabled = true
        XCTAssertTrue(rule.hide(try XCTUnwrap(SiteElementPath("body>aside:nth-child(1):nth-last-child(2)"))))
        for scheme in [ColorScheme.light, .dark] {
            let host = NSHostingView(
                rootView: SiteTransparencyEditor(store: store, rule: rule).environment(\.colorScheme, scheme))
            XCTAssertNil(host.window)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, 540, accuracy: 1)
            XCTAssertGreaterThan(host.bounds.height, 300)
            XCTAssertLessThan(host.bounds.height, 680)
            if let path = ProcessInfo.processInfo.environment["AVEN_SITE_RENDER"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let url = URL(fileURLWithPath: path).appendingPathComponent("editor-\(scheme).png")
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            }
        }
        XCTAssertNil(store.siteTransparencyRule(for: rule.host))
    }
}
