import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class FolderIconAppearanceTests: XCTestCase {
    func testOpenFaceLowersItsRimAndRetainsItsBase() {
        let rect = CGRect(x: 0, y: 0, width: 22, height: 24)
        let closed = FolderFront(open: 0).path(in: rect).boundingRect
        let half = FolderFront(open: 0.5).path(in: rect).boundingRect
        let opened = FolderFront(open: 1).path(in: rect).boundingRect
        XCTAssertEqual(opened.minX, closed.minX, accuracy: 0.01)
        XCTAssertEqual(opened.maxY, closed.maxY, accuracy: 0.01)
        XCTAssertGreaterThan(opened.minY, closed.minY + 2)
        XCTAssertGreaterThan(opened.maxX, closed.maxX)
        XCTAssertGreaterThan(half.minY, closed.minY)
        XCTAssertLessThan(half.minY, opened.minY)
        for progress: CGFloat in [0, 0.5, 1] {
            let front = FolderFront(open: progress).path(in: rect)
            let back = FolderBack(open: progress).path(in: rect)
            XCTAssertEqual(back.boundingRect.maxY, front.boundingRect.maxY, accuracy: 0.01)
            XCTAssertLessThan(back.boundingRect.minY, front.boundingRect.minY)
            // Probe the common base inside the rounded corners.
            for x in [rect.width * 0.06 + 3.5, rect.width * (0.94 - 0.07 * progress) - 3.5] {
                let hinge = CGPoint(x: x, y: rect.height * 0.92 - 0.1)
                XCTAssertTrue(front.contains(hinge), "Front base at opening \(progress)")
                XCTAssertTrue(back.contains(hinge), "Back base at opening \(progress)")
            }
        }
        XCTAssertLessThan(
            FolderBack(open: 1).path(in: rect).boundingRect.minX,
            FolderBack(open: 0).path(in: rect).boundingRect.minX - 2)
    }

    func testBadgeFollowsTheFrontPlaneWithoutMovingItsHinge() {
        let size = CGSize(width: 22, height: 24)
        let closed = FolderMarkOpening(progress: 0).effectValue(size: size)
        let opened = FolderMarkOpening(progress: 1).effectValue(size: size)
        XCTAssertEqual(closed.m11, 1)
        XCTAssertEqual(closed.m22, 1)
        XCTAssertEqual(closed.m21, 0)
        XCTAssertLessThan(opened.m21, 0)
        XCTAssertLessThan(opened.m22, 1)
        let hinge = CGPoint(x: 1.32, y: 22.08)
        XCTAssertEqual(opened.m11 * hinge.x + opened.m21 * hinge.y + opened.m31, hinge.x, accuracy: 0.001)
        XCTAssertEqual(opened.m22 * hinge.y + opened.m32, hinge.y, accuracy: 0.001)
    }

    @MainActor
    func testRenderedFolderAlignsWithTitleAndFansWithinRowPadding() throws {
        func bounds(_ content: some View) throws -> CGRect {
            let renderer = ImageRenderer(
                content:
                    content
                    .environment(\.colorScheme, .dark)
                    .foregroundStyle(.white).frame(width: 44, height: 44).background(Color.black))
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            var pixels: [CGPoint] = []
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                    if color.redComponent > 0.4, color.greenComponent > 0.4, color.blueComponent > 0.4 {
                        pixels.append(CGPoint(x: CGFloat(x) / 2, y: CGFloat(y) / 2))
                    }
                }
            }
            XCTAssertFalse(pixels.isEmpty)
            let left = try XCTUnwrap(pixels.map(\.x).min()), right = try XCTUnwrap(pixels.map(\.x).max())
            let top = try XCTUnwrap(pixels.map(\.y).min()), bottom = try XCTUnwrap(pixels.map(\.y).max())
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        let title = try bounds(Text("Folder").font(.system(size: 13, weight: .semibold)))
        for icon in ["folder", "house.fill", "code", "github", "🧪"] {
            let closed = try bounds(FolderIcon(icon: icon, expanded: false))
            let opened = try bounds(FolderIcon(icon: icon, expanded: true))
            XCTAssertLessThan(opened.minX, closed.minX, icon)
            XCTAssertGreaterThanOrEqual(opened.minX, closed.minX - 4, icon)
            XCTAssertLessThanOrEqual(opened.maxX, closed.maxX + 4, icon)
            XCTAssertEqual(opened.maxY, closed.maxY, accuracy: 0.5, icon)
            XCTAssertEqual(closed.midY, title.midY, accuracy: 0.75, "Closed \(icon) beside title")
            XCTAssertEqual(opened.midY, title.midY, accuracy: 0.75, "Open \(icon) beside title")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        for service in LiveFolderService.allCases {
            let source = LiveFolderSource(service: service)
            for expanded in [false, true] {
                let ordinary = try bounds(FolderIcon(icon: "folder", expanded: expanded))
                let live = try bounds(LiveFolderIcon(source: source, expanded: expanded, store: store))
                XCTAssertEqual(live.minX, ordinary.minX, accuracy: 0.5, service.rawValue)
                XCTAssertEqual(live.maxX, ordinary.maxX, accuracy: 0.5, service.rawValue)
                XCTAssertEqual(live.minY, ordinary.minY, accuracy: 0.5, service.rawValue)
                XCTAssertEqual(live.maxY, ordinary.maxY, accuracy: 0.5, service.rawValue)
            }
        }
        if let output = ProcessInfo.processInfo.environment["AVEN_FOLDER_OPEN_RENDERS"] {
            for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let renderer = ImageRenderer(
                    content: VStack(alignment: .leading, spacing: 12) {
                        ForEach(["folder", "house.fill", "code", "github"], id: \.self) { icon in
                            HStack(spacing: 28) {
                                HStack(spacing: 9) {
                                    FolderIcon(icon: icon, expanded: false)
                                    Text("Closed").font(.system(size: 13, weight: .semibold))
                                }
                                HStack(spacing: 9) {
                                    FolderIcon(icon: icon, expanded: true)
                                    Text("Open").font(.system(size: 13, weight: .semibold))
                                }
                            }.frame(height: 37)
                        }
                        ForEach(LiveFolderService.allCases) { service in
                            HStack(spacing: 28) {
                                HStack(spacing: 9) {
                                    LiveFolderIcon(
                                        source: LiveFolderSource(service: service), expanded: false, store: store)
                                    Text(service.rawValue).font(.system(size: 13, weight: .semibold))
                                }
                                HStack(spacing: 9) {
                                    LiveFolderIcon(
                                        source: LiveFolderSource(service: service), expanded: true, store: store)
                                    Text("Open").font(.system(size: 13, weight: .semibold))
                                }
                            }.frame(height: 37)
                        }
                    }.padding(16).background(.background)
                        .environment(\.colorScheme, scheme))
                renderer.scale = 2
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                let url = URL(fileURLWithPath: output).appendingPathComponent("folder-opening-\(name).png")
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
            }
        }
    }
}
