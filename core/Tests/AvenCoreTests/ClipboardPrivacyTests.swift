import XCTest
@testable import AvenCore

final class ClipboardPrivacyTests: XCTestCase {
    func testPersonalTextIsTemporaryAndOrdinaryTextIsNot() {
        for text in [
            "4111 1111 1111 1111", "+1 (415) 555-2671", "person@example.test",
            "password: yellow flower", "Authorization: Bearer example-token", "123456",
            "123-45-6789", "GB82 WEST 1234 5698 7654 32", "V3ry$ecret!Text",
        ] {
            XCTAssertTrue(ClipboardPrivacy.looksPersonal(text), text)
        }
        for text in ["A paragraph copied for an issue report.", "https://example.test/photo.png", "notes.txt", ""] {
            XCTAssertFalse(ClipboardPrivacy.looksPersonal(text), text)
        }
        XCTAssertEqual(ClipboardPrivacy.temporaryLifetime, 120)
    }

    func testPortableContactRulesKeepPhoneAndPostalTextTemporary() {
        for text in ["+1 (415) 555-2671", "Call 020 7946 0958", "12 Main Street", "Apartment 4, 123 Elm Road"] {
            XCTAssertTrue(ClipboardPrivacy.hasPortableContact(text), text)
        }
        for text in ["Ordinary copied paragraph", "notes.txt", "https://example.test/image.png"] {
            XCTAssertFalse(ClipboardPrivacy.hasPortableContact(text), text)
        }
    }
}
