#if AVEN_FOLIO
    import AppKit
    import CAvenFolio
    import SwiftUI
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioVisualTests: XCTestCase {
        private let video = "https://youtu.be/abcdefghijk"
        private let track = "https://open.spotify.com/track/0123456789012345678901"

        func testCardNamesAndPreview() throws {
            let session = try XCTUnwrap(FolioSession())
            var media = try XCTUnwrap(FolioMedia.namedLink(video, title: "  Visiting Kyoto  "))
            session.applyMedia(media)
            XCTAssertEqual(
                try XCTUnwrap(FolioSession(session.drawing)).status.media.values.first?.displayName, "Visiting Kyoto")
            XCTAssertEqual(media.playerURL, FolioMedia.link(video)?.playerURL)
            media.name = "Video · abcdefghijk"
            XCTAssertEqual(media.displayName, "Video")
            XCTAssertNil(FolioMedia.namedLink(track, title: String(repeating: "界", count: 342)))
            for url in [track, video, "https://music.youtube.com/watch?v=abcdefghijk"] {
                let item = try XCTUnwrap(FolioMedia.namedLink(url, title: "   "))
                XCTAssertFalse(item.displayName.isEmpty)
                let pixels = try XCTUnwrap(FolioPixels.poster(item, missing: false))
                XCTAssertEqual(pixels.width, item.width * 2)
                XCTAssertEqual(pixels.height, item.height * 2)
                let center = item.playCenter
                let offset = (Int(center.y * 2) * pixels.width + Int(center.x * 2) - 30) * 4
                XCTAssertTrue(pixels.bytes[offset..<(offset + 4)].allSatisfy { $0 > 240 })
            }
        }

        #if AVEN_FOLIO_EIDOS
            func testSelectionHover() async throws {
                let session = try XCTUnwrap(FolioSession())
                for x in [50.0, 250.0] {
                    session.send(FolioRectangle, at: CGPoint(x: x, y: 60))
                    session.send(FolioMove, at: CGPoint(x: x + 100, y: 145))
                    session.send(FolioCommit)
                }
                session.send(FolioSelect, at: .zero, scale: 0)
                session.send(FolioMove, at: CGPoint(x: 315, y: 115))
                session.send(FolioCommit)
                XCTAssertTrue(session.available(.group))
                func find(_ view: NSView) -> FolioPaletteView? {
                    if let palette = view as? FolioPaletteView { return palette }
                    for child in view.subviews { if let result = find(child) { return result } }
                    return nil
                }
                for (dark, width, group, capture) in [
                    (false, 530.0, FolioGroup.shapes, "selection-hover"),
                    (true, 530.0, .shapes, "selection-hover"),
                    (false, 320.0, .pointer, "wrapped-hover"),
                    (true, 320.0, .redo, "wrapped-hover"),
                ] {
                    let content = FolioTools(session: session, activate: {}).frame(width: width, height: 410)
                        .background(Color(nsColor: .white)).environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: content)
                    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    host.frame = NSRect(origin: .zero, size: host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    let palette = try XCTUnwrap(find(host))
                    let button = try XCTUnwrap(palette.control(group))
                    let frame = button.convert(button.bounds, to: palette)
                    palette.trackPointer(CGPoint(x: frame.midX, y: frame.midY))
                    try await Task.sleep(for: .milliseconds(510))
                    host.layoutSubtreeIfNeeded()
                    XCTAssertTrue(button.hover)
                    try save(host, capture, dark)
                }
            }
        #endif

        func testNavigation() throws {
            let s = try XCTUnwrap(FolioSession())
            let size = CGSize(width: 320, height: 320)
            s.send(FolioSize, at: CGPoint(x: 320, y: 216))
            s.send(FolioNote)
            s.send(FolioSetZoom, scale: 1.25)
            s.send(FolioPan, at: CGPoint(x: -600, y: -240))
            XCTAssertNil(FolioNavigation.edge(.zero, in: size, toolsHeight: 104))
            let left = try XCTUnwrap(FolioNavigation.edge(s.navigation.viewport.direction, in: size, toolsHeight: 104))
            XCTAssertEqual(left.x, 32, accuracy: 1)
            XCTAssertLessThan(left.y, 160)
            let bottom = try XCTUnwrap(FolioNavigation.edge(CGPoint(x: 0, y: 1), in: size, toolsHeight: 104))
            XCTAssertLessThan(bottom.y + 20, 216)
            let top = try XCTUnwrap(FolioNavigation.edge(CGPoint(x: 1, y: -1), in: size, toolsHeight: 104))
            XCTAssertGreaterThan(top.y - 20, 54)
            for dark in [false, true] {
                try capture(
                    FolioNavigation(session: s, state: s.navigation, toolsHeight: 104, activate: {})
                        .overlay(alignment: .bottom) {
                            FolioToolbar(session: s, activate: {}).modifier(FolioControlPlate()).padding(12)
                        }
                        .frame(width: size.width, height: size.height)
                        .background(Color(nsColor: .white)).tint(.blue), "navigation", dark, size.width)
            }
        }

        func testPresetFramingAndPaletteWidths() {
            for image: CGFloat in [0.5, 1, 1.5, 2] {
                let ratios: [CGFloat] = [image, 1, 4 / 3, 16 / 9, 0.8, 0.5625]
                for target in ratios {
                    let rect = FolioImageEditor.preset(target, imageAspect: image)
                    XCTAssertEqual(rect.midX, 0.5, accuracy: 0.0001)
                    XCTAssertEqual(rect.midY, 0.5, accuracy: 0.0001)
                    XCTAssertEqual(rect.width * image / rect.height, target, accuracy: 0.0001)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(rect))
                }
            }
            XCTAssertEqual(FolioToolbar.paletteSize(width: 480 - 38), CGSize(width: 432, height: 36))
            XCTAssertEqual(FolioToolbar.paletteSize(width: 320 - 38), CGSize(width: 216, height: 72))
        }

        func testConnectionControls() throws {
            let session = try FolioConnectionTests.fixture()
            session.perform(.connect)
            let prompt = try FolioConnectionTests.fixture()
            prompt.perform(.connect)
            session.send(FolioConnect, at: CGPoint(x: 140, y: 140))
            let id = try XCTUnwrap(session.status.selection)
            let link = try XCTUnwrap(session.status.link)
            for dark in [false, true] {
                try capture(
                    VStack(spacing: 18) {
                        FolioConnectionPrompt(session: prompt)
                        FolioConnectionBar(session: session, id: id, link: link)
                        FolioConnectionBar(session: session, id: id, link: link).frame(width: 280)
                        FolioConnectionLabel(session: session, id: id, style: link.style) {}
                    }.tint(.blue).padding(.vertical, 14).frame(width: 480).background(
                        Color(nsColor: .windowBackgroundColor)),
                    "connection", dark, 480)
            }
        }

        func testShapeAlignmentControls() throws {
            let session = try XCTUnwrap(FolioSession())
            session.send(FolioRectangle, at: CGPoint(x: 40, y: 40))
            session.send(FolioCommit)
            session.send(FolioInline, scale: 1)
            let target = try XCTUnwrap(session.styleTarget)
            for (vertical, width) in [(FolioVerticalAlignment.top, 680), (.middle, 420), (.bottom, 260)] {
                session.changeStyle(\.vertical, to: vertical, for: target)
                let style = try XCTUnwrap(session.status.style)
                for dark in [false, true] {
                    try capture(
                        FolioInspector(session: session, target: target, style: style)
                            .frame(width: CGFloat(width), height: 150).background(.gray.opacity(0.16)),
                        "shape-" + vertical.rawValue, dark, CGFloat(width))
                }
            }
        }

        func testMeasureSliders() throws {
            let stroke = FolioSlider(label: "Thickness", value: 3, range: 1...32, unit: " pt") { _ in }
            let opacity = FolioSlider(label: "Opacity", value: 65, range: 0...100, unit: "%") { _ in }
            XCTAssertEqual(stroke.measure(start: 16, x: 16, width: 188), 3)
            // Even when a preview is echoed into the inspector, keep the original grab offset.
            let preview = FolioSlider(label: "Thickness", value: 23, range: 1...32, unit: " pt") { _ in }
            XCTAssertEqual(preview.measure(start: 13, x: 13, width: 188, original: 3), 3)
            XCTAssertEqual(stroke.measure(start: 16, x: 190, width: 188), 32)
            XCTAssertEqual(stroke.measure(start: 16, x: -10, width: 188), 1)
            XCTAssertEqual(opacity.measure(start: 94, x: 94, width: 188), 50)
            XCTAssertEqual(opacity.measure(start: 0, x: 0, width: 188), 0)
            XCTAssertEqual(opacity.measure(start: 188, x: 188, width: 188), 100)
            for dark in [false, true] {
                try capture(
                    VStack(spacing: 8) {
                        stroke
                        opacity
                        FolioSlider(label: "Border width", value: 1, range: 1...32, unit: " pt") { _ in }
                        FolioSlider(label: "Corners", value: 100, range: 0...100, unit: " pt") { _ in }
                    }.background(Color(nsColor: .windowBackgroundColor)), "sliders", dark, 220)
            }
        }

        func testMediaPanels() throws {
            let session = try XCTUnwrap(FolioSession())
            let fixture = ProcessInfo.processInfo.environment["AVEN_FOLIO_PHOTO"]
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            let path = fixture ?? root.appendingPathComponent("assets/aven-icon/fold/ivory.png").path
            let image = try XCTUnwrap(FolioMedia.readImage(URL(fileURLWithPath: path)))
            var item = FolioMedia(
                kind: .image, source: "test", name: "Courtyard in Kyoto.webp", width: 420, height: 315)
            item.cropRect = FolioImageEditor.preset(4 / 3, imageAspect: item.aspect(image))
            let song = try XCTUnwrap(FolioMedia.namedLink(track, title: "Morning train"))
            for dark in [false, true] {
                try capture(FolioImageEditor(session: session, id: 1, item: item, image: image), "edit", dark, 760)
                try capture(FolioLinkForm(session: session), "empty", dark, 476)
                try capture(FolioLinkForm(session: session, url: "example.org"), "invalid", dark, 476)
                try capture(
                    FolioLinkForm(session: session, url: video, title: "Kyoto in September"), "video", dark, 476)
                try capture(FolioLinkForm(session: session, url: track, title: song.name), "song", dark, 476)
                try capture(
                    VStack(spacing: 10) {
                        FolioMediaActions(session: session, media: item)
                        FolioToolbar(session: session, activate: {}).padding(7)
                            .background(.background, in: RoundedRectangle(cornerRadius: 17))
                    }.padding(.horizontal, 12).frame(width: 320, height: 175).background(.gray.opacity(0.16)), "narrow",
                    dark, 320)
            }
        }

        private func capture(_ content: some View, _ name: String, _ dark: Bool, _ width: CGFloat) throws {
            let host = NSHostingView(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, width, accuracy: 1)
            XCTAssertGreaterThan(host.bounds.height, 100)
            XCTAssertLessThanOrEqual(host.bounds.height, 490)
            try save(host, name, dark)
        }

        private func save(_ host: NSView, _ name: String, _ dark: Bool) throws {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let file = name + (dark ? "-dark.png" : "-light.png")
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
            }
        }
    }
#endif
