import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class QuickViewTabButtonTests: XCTestCase {
    @MainActor
    func testButtonAppearsOnlyOnTheSelectedTabWhileItsQuickViewIsOpen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store)
        defer { coordinator.shutdown() }

        func width(selected: Bool) -> CGFloat {
            let host = NSHostingView(rootView: QuickViewTabButton(coordinator: coordinator, selected: selected))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.width
        }

        XCTAssertEqual(width(selected: true), 0)
        coordinator.open(URL(string: "https://example.com/preview")!, asQuickView: true)
        XCTAssertGreaterThan(width(selected: true), 0)
        XCTAssertEqual(width(selected: false), 0)
        let session = try XCTUnwrap(coordinator.quickView)
        coordinator.close(session.id)
        for _ in 0..<50 where coordinator.quickView != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(coordinator.quickView)
        XCTAssertEqual(width(selected: true), 0)

        coordinator.open(URL(string: "https://example.com/glance")!, asQuickView: true, sourceID: UUID())
        XCTAssertEqual(width(selected: true), 0)
    }
}
