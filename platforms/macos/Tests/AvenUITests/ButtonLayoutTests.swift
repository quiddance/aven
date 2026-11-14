import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class ButtonLayoutTests: XCTestCase {
    @MainActor
    func testSpaceMenuKeepsASquareControlAroundItsWideSymbol() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let menu = SpaceMenu(store: store, space: store.space, edit: { _, _ in }, remove: { _ in })
        let host = NSHostingView(rootView: menu)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, 28)
        XCTAssertEqual(host.fittingSize.height, 28)
    }

    @MainActor
    func testLabelPaddingAndIconBoundsDoNotDependOnTheSymbol() {
        @MainActor func size<Content: View>(_ content: Content) -> NSSize {
            let host = NSHostingView(rootView: content.font(.system(size: 13)))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        let text = size(Text("Action"))
        let plain = size(Button("Action") {}.buttonStyle(AvenButtonStyle()))
        let labeled = size(
            Button {
            } label: {
                Label("Action", systemImage: "plus")
            }.buttonStyle(AvenButtonStyle()))
        XCTAssertEqual(plain.width, text.width + 20, accuracy: 0.5)
        XCTAssertEqual(plain.height, max(28, text.height + 12), accuracy: 0.5)
        XCTAssertEqual(labeled.height, plain.height)
        for symbol in ["ellipsis", "xmark", "rectangle.on.rectangle"] {
            let button = Button {
            } label: {
                Image(systemName: symbol)
            }.buttonStyle(AvenButtonStyle(layout: .icon(28)))
            XCTAssertEqual(size(button), NSSize(width: 28, height: 28))
            XCTAssertEqual(size(button.disabled(true)), NSSize(width: 28, height: 28))
        }
    }
}
