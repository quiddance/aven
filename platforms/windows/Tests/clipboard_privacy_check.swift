import Foundation

@main
enum ClipboardPrivacyCheck {
    static func main() {
        for text in [
            "4111 1111 1111 1111", "+1 (415) 555-2671", "person@example.test",
            "password: yellow flower", "Authorization: Bearer example-token", "123456",
            "123-45-6789", "GB82 WEST 1234 5698 7654 32", "V3ry$ecret!Text",
        ] {
            assert(ClipboardPrivacy.looksPersonal(text))
        }
        for text in ["+1 (415) 555-2671", "Call 020 7946 0958", "12 Main Street"] {
            assert(ClipboardPrivacy.hasPortableContact(text))
        }
        for text in ["A paragraph copied for an issue report.", "https://example.test/photo.png", "notes.txt", ""] {
            assert(!ClipboardPrivacy.looksPersonal(text))
            assert(!ClipboardPrivacy.hasPortableContact(text))
        }
        assert(ClipboardPrivacy.temporaryLifetime == 120)
        print("Shared clipboard policy checks passed")
    }
}
