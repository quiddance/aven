#if AVEN_FOLIO_SHARING && DEBUG
    import AvenCore
    import SwiftUI
    import XCTest
    @testable import AvenUI

    @MainActor
    final class CollectionSharingTests: XCTestCase {
        func testOnlyCanonicalViewerLinksStartImport() throws {
            let origin = try XCTUnwrap(URL(string: "https://viewer.test"))
            let id = Data.shareRandom().folioToken
            let page = origin.appendingPathComponent("collection").appendingPathComponent(id)
            XCTAssertEqual(CollectionDocument.collectionID(page, origin: origin), id)
            for address in [
                page.absoluteString + "/extra", page.absoluteString + "?add", page.absoluteString + "#add",
                origin.absoluteString + "/view/" + id, "https://example.test/collection/" + id,
                origin.absoluteString + "/collection/a",
            ] {
                XCTAssertNil(CollectionDocument.collectionID(try XCTUnwrap(URL(string: address)), origin: origin))
            }
        }

        func testShareDisclosureFitsWithoutAnItemPicker() throws {
            _ = NSApplication.shared
            var source = AvenSpace(name: "Field notes", profileID: UUID())
            let guide = try XCTUnwrap(URL(string: "https://guide.test/"))
            let route = try XCTUnwrap(URL(string: "https://map.test/?region=hills"))
            source.tabs = [AvenTab(url: guide), AvenTab(url: guide), AvenTab(url: route)]
            let doc = try XCTUnwrap(LinkCollection(space: source, scope: .space, isPrivate: false)).document
            let prompt = CollectionSharing.prompt(doc, origin: try XCTUnwrap(URL(string: "http://127.0.0.1:29480")))
            let hosted = CollectionSharing.prompt(doc, origin: try XCTUnwrap(URL(string: "https://viewer.test")))
            XCTAssertFalse(hosted.message.contains("this Mac only"))
            XCTAssertTrue(prompt.message.contains("this Mac only"))
            XCTAssertEqual(prompt.accept, "Copy Link")
            XCTAssertNil(prompt.accessory)
            XCTAssertTrue(prompt.message.contains("3 pages"))
            XCTAssertTrue(prompt.message.contains("sensitive"))
            for scheme in [ColorScheme.light, .dark] {
                let card = AvenPromptCard(
                    prompt: prompt, width: 408, alternateTitle: nil, chooseAlternate: {}, respond: { _ in }
                ).frame(width: 408).environment(\.colorScheme, scheme)
                let image = try XCTUnwrap(ImageRenderer(content: card).cgImage)
                XCTAssertEqual(image.width, 408)
                XCTAssertLessThan(image.height, 380)
                if let path = ProcessInfo.processInfo.environment["COLLECTION_RENDER"] {
                    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(
                        to: URL(fileURLWithPath: path + "/collection-\(scheme).png"))
                }
            }
        }
    }
#endif
