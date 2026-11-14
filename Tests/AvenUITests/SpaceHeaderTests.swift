import AvenBrowser
import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SpaceHeaderTests: XCTestCase {
    @MainActor
    func testLongSpaceTitlesKeepTheSameHeaderHeightInBothStates() {
        var space = AvenSpace(name: String(repeating: "A long Space name ", count: 8), profileID: UUID())
        for collapsed in [false, true] {
            space.pinsCollapsed = collapsed
            let header = SpaceHeader(space: space, toggle: {}).frame(width: 260)
            XCTAssertEqual(NSHostingView(rootView: header).fittingSize, NSSize(width: 260, height: 28))
        }
    }
}
