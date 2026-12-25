import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SharedEssentialSettingsTests: XCTestCase {
    @MainActor
    func testSharingRowFitsAndPreservesSetting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        for enabled in [false, true] {
            store.setSharedEssentials(enabled)
            for scheme in [ColorScheme.light, .dark] {
                let host = NSHostingView(
                    rootView: EssentialSharingSettings(store: store)
                        .padding(16).frame(width: 420).fixedSize(horizontal: false, vertical: true)
                        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme))
                XCTAssertNil(host.window)
                host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                host.setFrameSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.width, 420, accuracy: 1)
                XCTAssertGreaterThan(host.bounds.height, 80)
                XCTAssertLessThan(host.bounds.height, 225)
                XCTAssertEqual(store.preferences.shareEssentials, enabled)
                if let path = ProcessInfo.processInfo.environment["AVEN_ESSENTIAL_RENDER"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let name = "essentials-\(enabled ? "on" : "off")-\(scheme).png"
                    let file = URL(fileURLWithPath: path).appendingPathComponent(name)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
                }
            }
        }
    }
}
