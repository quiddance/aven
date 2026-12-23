#if AVEN_FOLIO
    import AppKit
    import SwiftUI
    import CAvenFolio
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioColorTests: XCTestCase {
        func testRecentColorOrderAndLimit() throws {
            let suite = "FolioColorTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            for rgb in 1...9 { FolioRecentColors.record(rgb, in: defaults) }
            FolioRecentColors.record(5, in: defaults)
            XCTAssertEqual(FolioRecentColors.read(defaults), [5, 9, 8, 7, 6, 4, 3, 2])
        }

        #if !AVEN_FOLIO_EIDOS
            func testColorEntryAndConversion() {
                XCTAssertEqual(FolioPaint.parseHex("  #aF2 "), 0xaaff22)
                XCTAssertEqual(FolioPaint.parseHex("04cCeE"), 0x04ccee)
                for invalid in ["", "#", "##abc", "abcdef00", "1234", "00z", "12345+", "0x12ff"] {
                    XCTAssertNil(FolioPaint.parseHex(invalid))
                }
                for invalid in ["", "0.5", "101", "-3", "13%"] {
                    XCTAssertNil(FolioColorPicker.parseOpacity(invalid))
                }
                for value in [0, 49, 100] {
                    XCTAssertEqual(FolioColorPicker.parseOpacity(String(value)), value)
                }
                let levels = [0, 1, 3, 70, 127, 170, 241, 254, 255]
                for r in levels {
                    for g in levels {
                        for b in levels {
                            let paint = FolioPaint(rgb: r << 16 | g << 8 | b, opacity: 64)
                            XCTAssertEqual(FolioColorDraft(paint).paint, paint)
                        }
                    }
                }
                var draft = FolioColorDraft(FolioPaint(rgb: 0x0000ff, opacity: 0))
                draft.select(0xffffff)
                draft.saturation = 1
                XCTAssertEqual(draft.paint, FolioPaint(rgb: 0x0000ff, opacity: 0))
            }

        #endif

        func testPreviewCancelCommitAndUndo() throws {
            let cases: [(FolioAction, FolioColorChannel)] = [
                (.text, .text), (.note, .text), (.pen, .stroke), (.arrow, .stroke), (.rectangle, .fill),
                (.rectangle, .border), (.diamond, .fill), (.oval, .border),
            ]
            for (tool, channel) in cases {
                let s = try XCTUnwrap(FolioSession())
                s.perform(tool)
                let next = try XCTUnwrap(s.styleTarget)
                let initial = try XCTUnwrap(s.style(for: next))
                let custom = channel.applying(FolioPaint(rgb: 0xf2ece6, opacity: 67), to: initial)
                let empty = s.drawing
                s.applyStyle(custom, for: next)
                XCTAssertEqual(s.drawing, empty)
                s.send(try XCTUnwrap(tool.placement), at: CGPoint(x: 30, y: 20))
                s.send(FolioMove, at: CGPoint(x: 130, y: 120))
                s.send(FolioCommit)
                s.perform(.select)
                let target = try XCTUnwrap(s.styleTarget)
                XCTAssertEqual(s.style(for: target), custom)
                let document = s.drawing
                var saves = 0
                s.save = { _ in saves += 1 }
                for i in 0...100 {
                    let style = channel.applying(FolioPaint(rgb: 0x883310 + i, opacity: i), to: custom)
                    s.applyStyle(style, for: target, preview: true)
                    XCTAssertEqual(s.status.style, style)
                    XCTAssertEqual(s.drawing, document)
                }
                let id = try XCTUnwrap(target.id)
                s.send(FolioPreviewStyle, at: CGPoint(x: 0, y: CGFloat(id)))
                XCTAssertEqual(s.status.style, custom)
                XCTAssertEqual(saves, 0)
                let changed = channel.applying(FolioPaint(rgb: 0x124653, opacity: 29), to: custom)
                if channel == .fill {
                    XCTAssertEqual(changed.color, custom.color)
                    XCTAssertEqual(changed.opacity, custom.opacity)
                } else {
                    XCTAssertEqual(changed.fill, custom.fill)
                    XCTAssertEqual(changed.fillOpacity, custom.fillOpacity)
                }
                if channel == .text { XCTAssertEqual(changed.opacity, 100) }
                s.applyStyle(changed, for: target, preview: true)
                s.applyStyle(changed, for: target)
                let final = s.drawing
                XCTAssertNotEqual(final, document)
                XCTAssertEqual(saves, 1)
                s.perform(.undo)
                XCTAssertEqual(s.drawing, document)
                s.applyStyle(changed, for: target, preview: true)
                XCTAssertNil(s.status.style)
                s.perform(.redo)
                XCTAssertEqual(s.drawing, final)
                let reopened = try XCTUnwrap(FolioSession(final))
                XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 80, y: 70)))
                XCTAssertEqual(reopened.status.style, changed)
                XCTAssertNil(s.failure)
            }
        }

        func testNotePaperDefaultsAndPreview() throws {
            let s = try XCTUnwrap(FolioSession())
            let papers = s.status.notePapers
            XCTAssertEqual(Set(papers.map(\.fill)).count, 8)
            XCTAssertEqual(papers.first?.fill, 0xffe597)
            XCTAssertTrue(papers.allSatisfy { $0.fold != $0.fill })
            let empty = s.drawing
            s.perform(.note)
            let tool = try XCTUnwrap(s.styleTarget)
            let mint = try XCTUnwrap(papers.first { $0.name == "Mint" })
            s.adjustStyle(\.fill, for: tool, change: .commit(mint.fill))
            XCTAssertEqual(s.drawing, empty)
            XCTAssertFalse(s.status.canUndo)
            s.send(FolioPlaceNote, at: CGPoint(x: 60, y: 80))
            s.send(FolioCommit)
            s.perform(.select)
            let target = try XCTUnwrap(s.styleTarget)
            s.send(FolioInline, scale: 1)
            s.send(FolioText, text: "A note")
            s.changeStyle(\.vertical, to: .bottom, for: target)
            s.changeStyle(\.color, to: 0x183967, for: target)
            let original = try XCTUnwrap(s.status.style)
            XCTAssertEqual(original.fill, mint.fill)
            let before = s.drawing
            var saves = 0
            s.save = { _ in saves += 1 }
            for paper in papers {
                s.adjustStyle(\.fill, for: target, change: .preview(paper.fill))
                var expected = original
                expected.fill = paper.fill
                XCTAssertEqual(s.status.style, expected)
                XCTAssertEqual(s.drawing, before)
            }
            s.adjustStyle(\.fill, for: target, change: .cancel)
            XCTAssertEqual(s.status.style, original)
            XCTAssertEqual(saves, 0)
            let rose = try XCTUnwrap(papers.first { $0.name == "Rose" })
            s.adjustStyle(\.fill, for: target, change: .preview(rose.fill))
            s.adjustStyle(\.fill, for: target, change: .commit(rose.fill))
            s.send(FolioInline, scale: 0)
            XCTAssertEqual(saves, 1)
            let saved = s.drawing
            let reopened = try XCTUnwrap(FolioSession(saved))
            XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 120, y: 130)))
            var expected = original
            expected.fill = rose.fill
            XCTAssertEqual(reopened.status.style, expected)
            XCTAssertEqual(reopened.status.text, "A note")
            s.perform(.undo)
            XCTAssertEqual(s.drawing, before)
            s.perform(.redo)
            XCTAssertEqual(s.drawing, saved)
            XCTAssertNil(s.failure)
        }

        func testNotePaletteLayout() throws {
            let s = try XCTUnwrap(FolioSession())
            s.perform(.note)
            let target = try XCTUnwrap(s.styleTarget)
            let style = try XCTUnwrap(s.style(for: target))
            let papers = s.status.notePapers
            let selected = try XCTUnwrap(papers.first)
            for dark in [false, true] {
                let content = VStack(spacing: 14) {
                    FolioNotePalette(papers: papers, selected: selected) { _ in }
                        .background(.background, in: RoundedRectangle(cornerRadius: 14))
                    FolioInspector(session: s, target: target, style: style)
                }.padding(10).frame(width: 280).background(.gray.opacity(0.2))
                let host = NSHostingView(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.width, 280, accuracy: 1)
                XCTAssertGreaterThan(host.bounds.height, 240)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    let name = dark ? "paper-dark.png" : "paper-light.png"
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                }
            }
        }

        func testPickerLayout() throws {
            for dark in [true, false] {
                let paint = FolioPaint(rgb: dark ? 0x865aca : 0x188268, opacity: dark ? 65 : 100)
                let picker = FolioColorPicker(
                    channel: dark ? .fill : .text, initial: paint,
                    recent: dark
                        ? [0x427869, 0x334046, 0x91bdce, 0x733846, 0xe6ad61, 0xcf6037, 0xab85d2, 0xcde4a8] : [],
                    preview: { _ in }, complete: { _ in })
                let content = picker.background(.background).environment(\.colorScheme, dark ? .dark : .light)
                let host = NSHostingView(rootView: content)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.width, 268, accuracy: 1)
                XCTAssertTrue((300...460).contains(host.bounds.height))
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let folder = ProcessInfo.processInfo.environment["AVEN_FOLIO_CAPTURE"] {
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent(
                            dark ? "picker-dark.png" : "picker-light.png"))
                }
            }
        }
    }
#endif
