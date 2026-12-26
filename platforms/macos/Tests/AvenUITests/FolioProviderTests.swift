#if AVEN_FOLIO
    import XCTest
    @testable import AvenUI

    final class FolioProviderTests: XCTestCase {
        func testStoredProvidersMustMatchTheirSource() throws {
            let item = try XCTUnwrap(FolioMedia.link("https://music.apple.com/fr/album/café-mix/123?i=45&at=x"))
            XCTAssertEqual(item.source, "https://music.apple.com/fr/album/caf%C3%A9-mix/123?i=45")
            XCTAssertEqual(item.name, "Café Mix")
            XCTAssertEqual(item.height, 223)
            XCTAssertEqual(item.provider?.bar, 48)
            XCTAssertEqual(
                item.playerURL?.absoluteString, "https://embed.music.apple.com/fr/album/caf%C3%A9-mix/123?i=45")
            for path in ["u1/song/12", "us/album/extra/title/123", "u_/playlist/pl.123", "us/album/a%2Fb/123"] {
                let source = "https://music.apple.com/" + path
                XCTAssertNil(FolioMedia.link(source))
                XCTAssertNil(FolioMedia(kind: .apple, source: source, name: "Saved", width: 400, height: 223).playerURL)
            }
            XCTAssertNil(
                FolioMedia(kind: .spotify, source: item.source, name: "Saved", width: 400, height: 223).playerURL)
        }
    }
#endif
