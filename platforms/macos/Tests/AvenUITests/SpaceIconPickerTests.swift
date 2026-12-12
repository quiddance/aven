import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SpaceIconPickerTests: XCTestCase {
    @MainActor
    func testExpandedPresetsRenderAndTheEditorStaysCompact() async throws {
        for preset in SpaceSymbols.presets {
            XCTAssertNotNil(AvenIconCatalog.commands(for: preset.symbol), preset.name)
        }
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for symbol in ["house.fill", "skull"] {
                let draft = SpaceEditorDraft(name: "Imported Space", symbol: symbol)
                let view = SpaceEditor(draft: .constant(draft), defaultOpacity: 0.8, defaultGrain: 0, dismiss: {})
                    .frame(width: 354, height: 440).environment(\.colorScheme, scheme)
                    .background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
                host.frame = NSRect(x: 0, y: 0, width: 354, height: 440)
                try await Task.sleep(for: .milliseconds(100))
                host.layoutSubtreeIfNeeded()
                XCTAssertNil(host.window)
                XCTAssertEqual(host.fittingSize.width, 354, accuracy: 1)
                XCTAssertLessThanOrEqual(host.fittingSize.height, 440)
                if let directory = ProcessInfo.processInfo.environment["AVEN_SPACE_ICON_RENDERS"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let url = URL(fileURLWithPath: directory).appendingPathComponent(
                        "space-icons-\(name)-\(symbol).png")
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
                }
            }
        }
    }
}
