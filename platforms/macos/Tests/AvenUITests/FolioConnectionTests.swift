#if AVEN_FOLIO
    import AppKit
    import CAvenFolio
    import XCTest
    @testable import AvenUI

    @MainActor final class FolioConnectionTests: XCTestCase {
        static func fixture() throws -> FolioSession {
            let session = try XCTUnwrap(FolioSession())
            XCTAssertFalse(session.available(.connect))
            for x in [60, 500] {
                XCTAssertTrue(session.send(FolioRectangle, at: CGPoint(x: x, y: 80)))
                session.send(FolioCommit)
            }
            return session
        }

        func testPickBothObjectsAndCancel() throws {
            let session = try Self.fixture()
            let before = session.drawing
            session.send(FolioBegin, at: .zero)
            XCTAssertNil(session.status.selection)
            XCTAssertTrue(session.available(.connect))
            session.perform(.connect)
            XCTAssertTrue(session.status.connecting)
            session.send(FolioConnect, at: .zero)
            XCTAssertEqual(session.tool, .connect)
            let start = CGPoint(x: 228, y: 110)
            session.send(FolioConnect, at: start)
            XCTAssertEqual(session.status.selection, 1)
            session.send(FolioConnect, at: start)
            XCTAssertEqual(session.tool, .connect)
            session.perform(.select)
            XCTAssertFalse(session.status.connecting)
            XCTAssertEqual(session.drawing, before)
            session.send(FolioBegin)
            session.perform(.connect)
            session.send(FolioConnect, at: start)
            session.send(FolioArmConnection, scale: 1)
            session.send(FolioConnectionHover, at: CGPoint(x: 500, y: 170))
            XCTAssertEqual(session.drawing, before)
            session.send(FolioConnect, at: CGPoint(x: 500, y: 170))
            XCTAssertEqual(session.tool, .select)
            let line = try XCTUnwrap(session.status.link)
            XCTAssertTrue(line.style.smooth)
            XCTAssertEqual(line.slots, [0, 2])
            session.perform(.undo)
            XCTAssertEqual(session.drawing, before)
            session.perform(.redo)
            XCTAssertEqual(session.status.count, 2)
            XCTAssertNil(session.failure)
        }

        func testCanvasDragBendDoubleClickAndCancel() throws {
            let session = try Self.fixture()
            let canvas = FolioMetalView(session: session, activate: {})
            canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            defer { canvas.detach() }
            func mouse(
                _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1,
                flags: NSEvent.ModifierFlags = []
            ) throws {
                let location = canvas.convert(CGPoint(x: x, y: y), to: nil)
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                        context: nil,
                        eventNumber: 1, clickCount: clicks, pressure: 1))
                switch type {
                case .leftMouseDown: canvas.mouseDown(with: event)
                case .leftMouseDragged: canvas.mouseDragged(with: event)
                case .mouseMoved: canvas.mouseMoved(with: event)
                default: canvas.mouseUp(with: event)
                }
            }
            session.perform(.connect)
            try mouse(.mouseMoved, 140, 140)
            try mouse(.leftMouseDown, 140, 140)
            try mouse(.leftMouseUp, 140, 140)
            XCTAssertNotNil(session.status.link)
            let saved = session.drawing
            try mouse(.leftMouseDown, 350, 140)
            try mouse(.leftMouseDragged, 360, 210)
            XCTAssertEqual(saved, session.drawing)
            XCTAssertTrue(canvas.cancelGesture())
            XCTAssertEqual(saved, session.drawing)
            try mouse(.leftMouseDown, 350, 140)
            try mouse(.leftMouseDragged, 360, 210)
            try mouse(.leftMouseUp, 360, 210)
            XCTAssertEqual(session.status.link?.slots, [2, 2])
            XCTAssertEqual(session.status.link?.bends, [])
            XCTAssertNil(session.status.link?.corners)
            session.perform(.undo)
            XCTAssertEqual(session.drawing, saved)
            try mouse(.leftMouseDown, 350, 140, clicks: 2)
            try mouse(.leftMouseUp, 350, 140, clicks: 2)
            let added = try XCTUnwrap(session.status.link?.bends.first)
            XCTAssertEqual(added[0], 350, accuracy: 0.01)
            XCTAssertEqual(abs(added[1] - 140), 36, accuracy: 0.01)
            let point = session.drawing
            try mouse(.leftMouseDown, added[0], added[1], clicks: 2)
            try mouse(.leftMouseUp, added[0], added[1], clicks: 2)
            XCTAssertEqual(session.drawing, point)
            try mouse(.leftMouseDown, added[0], added[1], flags: .option)
            try mouse(.leftMouseUp, added[0], added[1], flags: .option)
            XCTAssertEqual(session.drawing, saved)
            session.perform(.undo)
            XCTAssertEqual(session.drawing, point)
            try mouse(.leftMouseDown, 353, 137, flags: .option)
            try mouse(.leftMouseUp, 353, 137, flags: .option)
            XCTAssertEqual(session.drawing, saved)
            XCTAssertNil(session.failure)
        }

        func testLiveThicknessDoesNotSaveIntermediateWidths() throws {
            let session = try Self.fixture()
            session.perform(.connect)
            session.send(FolioConnect, at: CGPoint(x: 130, y: 140))
            let id = try XCTUnwrap(session.status.selection)
            let original = session.drawing
            let line = try XCTUnwrap(session.status.link)
            var saves = 0
            session.save = { _ in saves += 1 }
            for width in [3, 12, 23, 32] {
                session.adjustConnectionWidth(.preview(width), id: id)
                XCTAssertEqual(session.drawing, original)
            }
            session.adjustConnectionWidth(.cancel, id: id)
            XCTAssertEqual(session.status.link, line)
            XCTAssertEqual(saves, 0)
            session.adjustConnectionWidth(.preview(23), id: id)
            session.adjustConnectionWidth(.commit(23), id: id)
            XCTAssertEqual(session.status.link?.style.width, 23)
            XCTAssertEqual(saves, 1)
            session.perform(.undo)
            XCTAssertEqual(session.drawing, original)
            XCTAssertNil(session.failure)
        }

        func testDragStyleAndReopen() throws {
            let session = try Self.fixture()
            var saves = 0
            session.save = { _ in saves += 1 }
            session.perform(.connect)
            XCTAssertEqual(session.status.selection, 2)
            session.send(FolioConnect, at: CGPoint(x: 130, y: 140))
            let link = try XCTUnwrap(session.status.link)
            let id = try XCTUnwrap(session.status.selection)
            XCTAssertFalse(link.style.smooth)
            XCTAssertEqual(saves, 1)
            let original = session.drawing
            let start = CGPoint(x: 500, y: 140)
            XCTAssertTrue(session.send(FolioBegin, at: start))
            session.send(FolioMove, at: CGPoint(x: 500, y: 110))
            session.send(FolioCancel)
            XCTAssertEqual(original, session.drawing)
            XCTAssertTrue(session.send(FolioBegin, at: start))
            session.send(FolioMove, at: CGPoint(x: 500, y: 110))
            session.send(FolioCommit)
            XCTAssertEqual(session.status.link?.slots, [0, 1])
            XCTAssertEqual(saves, 2)
            var style = link.style
            style.color = 0x6348ad
            style.width = 5
            style.opacity = 63
            style.pattern = .dotted
            style.start = .diamond
            style.end = .arrow
            style.label = "Decision"
            style.follow = true
            session.setConnection(style, id: id, preview: true)
            XCTAssertEqual(session.status.link?.style, link.style)
            XCTAssertEqual(saves, 2)
            session.setConnection(style, id: id)
            XCTAssertEqual(saves, 3)
            XCTAssertEqual(session.status.link?.style, style)
            let saved = session.drawing
            session.send(FolioBend, scale: 1)
            XCTAssertEqual(session.status.link?.bends.count, 1)
            session.send(FolioBend, scale: -1)
            XCTAssertEqual(session.drawing, saved)
            let reopened = try XCTUnwrap(FolioSession(saved))
            XCTAssertTrue(reopened.send(FolioBegin, at: CGPoint(x: 430, y: 110)))
            reopened.send(FolioCommit)
            XCTAssertEqual(reopened.status.link?.style, style)
            XCTAssertNil(reopened.failure)
            XCTAssertNil(session.failure)
        }
    }
#endif
