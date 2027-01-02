import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class AvenIconTests: XCTestCase {
    func testArmourHasDedicatedArtworkInBothWeightsAndSetup() throws {
        let mark = try XCTUnwrap(AvenIconCatalog.commands(for: "aven.armour"))
        XCTAssertEqual(mark, AvenIconCatalog.commands(for: "aven.armour", bold: true))
        XCTAssertNotEqual(mark, AvenIconCatalog.commands(for: "lock.shield"))
        let setup = try XCTUnwrap(OnboardingResources.image("Armour"))
        XCTAssertNotEqual(setup, OnboardingResources.image("Shield"))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: setup)))
        XCTAssertEqual(bitmap.pixelsWide, 1024)
        XCTAssertTrue(bitmap.hasAlpha)
    }

    func testLiveFolderFallbackIconsAreBundledAndDrawableWithoutNetwork() throws {
        for service in LiveFolderService.allCases {
            let commands = try XCTUnwrap(AvenIconCatalog.commands(for: service.iconSymbol, bold: false))
            XCTAssertFalse(
                AvenIconShape(commands: commands).path(in: CGRect(x: 0, y: 0, width: 18, height: 18)).isEmpty)
        }
    }

    @MainActor
    func testEverySharedIconRendersAndTheCatalogHasBothWeights() throws {
        XCTAssertGreaterThan(AvenIconCatalog.names.count, 100)
        for name in AvenIconCatalog.names {
            for bold in [false, true] {
                XCTAssertFalse(try XCTUnwrap(AvenIconCatalog.commands(for: name, bold: bold)).isEmpty, name)
                let image = AvenIcon.image(name, size: 32, bold: bold, color: .white)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
                var painted = false
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 {
                        painted = true
                    }
                }
                XCTAssertTrue(painted, name)
            }
        }
        XCTAssertNil(AvenIconCatalog.commands(for: "not-an-icon"))
        XCTAssertTrue(AvenIcon.image("plus", size: 16) === AvenIcon.image("plus", size: 16))
    }

    @MainActor
    func testSharedIconsRenderAtSmallSizesInBothAppearances() throws {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let view = LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: 8), spacing: 18) {
                ForEach(AvenIconCatalog.names, id: \.self) { symbol in
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Image(avenSymbol: symbol, size: 12)
                            Image(avenSymbol: symbol, size: 20, weight: .semibold)
                            Image(avenSymbol: symbol, size: 28)
                        }
                        Text(symbol).font(.system(size: 9)).lineLimit(2).frame(height: 24)
                    }.frame(width: 96, height: 64)
                }
            }.padding(20).environment(\.colorScheme, scheme)
                .background(scheme == .light ? Color.white : Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 1600)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            XCTAssertGreaterThan(bitmap.pixelsWide, 0)
            if let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] {
                let url = URL(fileURLWithPath: directory).appendingPathComponent("shared-icons-\(name).png")
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            }
        }
    }
}
