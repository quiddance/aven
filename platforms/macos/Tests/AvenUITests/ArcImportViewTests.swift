import AppKit
import SwiftUI
import XCTest

@testable import AvenUI
@testable import AvenKit

final class ArcImportViewTests: XCTestCase {
    @MainActor
    func testArcReviewOffersOrganizationAndOptionalSignInsWithoutClipping() async throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let root = library.appendingPathComponent("Application Support/Arc")
        let profile = root.appendingPathComponent("User Data/Default")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../tools/fixtures/arc-import-sidebar.json").standardizedFileURL
        try Data(contentsOf: fixture).write(to: root.appendingPathComponent("StorableSidebar.json"))
        for name in ["History", "Login Data", "Cookies"] {
            try Data([1]).write(to: profile.appendingPathComponent(name))
        }
        // This initializer only detects available files; the test never asks for Keychain access or reads sign-ins.
        let importer = LocalBrowserImport(source: .arc, library: library, includeProfileData: true)
        XCTAssertEqual(importer.categories, [.spaces, .history, .passwords, .cookies])
        XCTAssertEqual(importer.defaultCategories, [.spaces, .history])
        let host = NSHostingView(
            rootView: BrowserImportReview(
                importer: importer, preview: importer.preview(), destination: "Personal",
                checkedCategories: .constant(Set(importer.defaultCategories)), checkedExtensions: .constant([]),
                extensionSettings: .constant(false), diaPins: .constant([]), onBack: {}, onCancel: {}, onImport: {}
            )
            .frame(width: OnboardingView.windowSize.width, height: OnboardingView.windowSize.height)
            .environment(\.colorScheme, .dark).background(Color(red: 0.055, green: 0.075, blue: 0.095)))
        host.frame = CGRect(origin: .zero, size: OnboardingView.windowSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.size, OnboardingView.windowSize)
        if let output = ProcessInfo.processInfo.environment["AVEN_ARC_IMPORT_RENDERS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let path = URL(fileURLWithPath: output).appendingPathComponent("arc-import-review.png")
            try FileManager.default.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: path)
        }
    }
}
