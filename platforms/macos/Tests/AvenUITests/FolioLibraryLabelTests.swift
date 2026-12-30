import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class FolioLibraryLabelTests: XCTestCase {
    @MainActor
    func testOnlyVisibleMessagesAddHeight() throws {
        for scheme in [ColorScheme.light, .dark] {
            for width in [140, 208] {
                @MainActor func height(_ pending: Bool, _ unsaved: Bool, _ name: String = "Untitled Folio") throws
                    -> Int
                {
                    let label = FolioLibraryLabel(title: name, approvalRequested: pending, unsaved: unsaved)
                        .frame(width: CGFloat(width)).environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: label)
                    renderer.scale = 2
                    return try XCTUnwrap(renderer.cgImage).height
                }
                let single = try height(false, false)
                let plain = ImageRenderer(content: Text("Untitled Folio").fontWeight(.medium).padding(10))
                plain.scale = 2
                XCTAssertEqual(single, try XCTUnwrap(plain.cgImage).height, accuracy: 2)
                XCTAssertEqual(single, try height(false, false, String(repeating: "Long title ", count: 12)))
                XCTAssertGreaterThan(try height(true, false), single)
                XCTAssertGreaterThan(try height(false, true), single)
                XCTAssertGreaterThan(try height(true, true), try height(true, false))
            }
        }
    }
}
