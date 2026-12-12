import XCTest

@testable import AvenUI

final class WebAuthenticationInputTests: XCTestCase {
    @MainActor
    func testSavedCredentialsDoNotOverwriteTypingAndAreClearedOnCompletion() {
        let input = WebAuthenticationInput()
        input.fill(username: "saved", password: "fixture-password")
        XCTAssertEqual(input.username, "saved")
        XCTAssertEqual(input.password, "fixture-password")
        input.edited = true
        input.username = "typed"
        input.fill(username: "late", password: "late-password")
        XCTAssertEqual(input.username, "typed")
        XCTAssertEqual(input.password, "fixture-password")
        input.clear()
        XCTAssertTrue(input.username.isEmpty)
        XCTAssertTrue(input.password.isEmpty)
    }
}
