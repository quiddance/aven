import AvenCore
import CoreGraphics
import ImageIO
import XCTest

@testable import AvenKit

final class BrowserImportPreviewTests: XCTestCase {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ value: Any, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: value).write(to: file)
    }

    private func png(size: Int) throws -> Data {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    func testExtensionIconsUseTheRecordedVersionAndSourceProfile() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let root = library.appendingPathComponent("Application Support/Google/Chrome")
        let id = String(repeating: "a", count: 32)
        for (profileID, size) in [("Default", 48), ("Profile 2", 128)] {
            let profile = root.appendingPathComponent(profileID)
            let installed = profile.appendingPathComponent("Extensions/\(id)/1.0_0")
            try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
            try png(size: size).write(to: installed.appendingPathComponent("icon.png"))
            try png(size: 16).write(to: installed.appendingPathComponent("small.png"))
            try write(
                [
                    "extensions": [
                        "settings": [
                            id: [
                                "path": profileID == "Default" ? "\(id)/1.0_0" : installed.path,
                                "manifest": ["name": "Fixture", "icons": ["\(size)": "/icon.png", "16": "small.png"]],
                                "location": 1, "from_webstore": true,
                            ]
                        ]
                    ]
                ], to: profile.appendingPathComponent("Secure Preferences"))
        }
        let preview = LocalBrowserImport(source: .chrome, library: library, includeProfileData: true).preview()
        XCTAssertEqual(preview.extensions.count, 2)
        for item in preview.extensions {
            let data = try XCTUnwrap(item.icon)
            let image = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, item.profileID == "Default" ? 48 : 64)
            XCTAssertEqual(CGImageSourceGetType(image) as String?, "public.png")
        }
        let item = try XCTUnwrap(ChromiumExtensionImport.discover(in: root.appendingPathComponent("Default")).first)
        XCTAssertNil(item.previewIcon(byteLimit: 1))
        XCTAssertNil(item.previewIcon(byteLimit: 0))
        let current = root.appendingPathComponent("Default/Extensions/\(id)/1.0_0")
        try FileManager.default.removeItem(at: current)
        let old = current.deletingLastPathComponent().appendingPathComponent("0.9_0")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try png(size: 48).write(to: old.appendingPathComponent("icon.png"))
        XCTAssertNil(item.previewIcon(byteLimit: 32_768))
    }

    func testExtensionIconsFallBackForUnsafeMissingAndMalformedImages() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let profile = library.appendingPathComponent("profile")
        let id = String(repeating: "a", count: 32)
        let installed = profile.appendingPathComponent("Extensions/\(id)/1.0_0")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        let valid = try png(size: 48)
        try valid.write(to: installed.appendingPathComponent("valid.png"))
        try valid.write(to: library.appendingPathComponent("outside.png"))
        try Data("not an image".utf8).write(to: installed.appendingPathComponent("broken.png"))
        try png(size: 1025).write(to: installed.appendingPathComponent("large.png"))
        try Data(repeating: 0, count: 1024 * 1024 + 1).write(to: installed.appendingPathComponent("oversized.png"))
        try FileManager.default.createSymbolicLink(
            at: installed.appendingPathComponent("linked.png"),
            withDestinationURL: library.appendingPathComponent("outside.png"))
        for (path, icon) in [
            ("\(id)/1.0_0", "../outside.png"), ("\(id)/1.0_0", "linked.png"),
            ("\(id)/1.0_0", "missing.png"), ("\(id)/1.0_0", "broken.png"),
            ("\(id)/1.0_0", "large.png"), ("\(id)/1.0_0", "oversized.png"),
            ("\(id)/.", "1.0_0/valid.png"),
            (library.path, "outside.png"), ("\(String(repeating: "b", count: 32))/1.0_0", "valid.png"),
        ] {
            try write(
                [
                    "extensions": [
                        "settings": [
                            id: [
                                "path": path, "manifest": ["name": "Fixture", "icons": ["48": icon]],
                                "location": 1, "from_webstore": true,
                            ]
                        ]
                    ]
                ], to: profile.appendingPathComponent("Secure Preferences"))
            let item = try XCTUnwrap(ChromiumExtensionImport.discover(in: profile).first)
            XCTAssertNil(item.previewIcon(byteLimit: 32_768), "\(path): \(icon)")
            XCTAssertNil(item.unavailableReason)
        }
        try write(
            [
                "extensions": [
                    "settings": [
                        id: [
                            "path": "\(id)/1.0_0",
                            "manifest": ["name": "Fixture", "icons": ["48": "broken.png", "128": "valid.png"]],
                            "location": 1, "from_webstore": true,
                        ]
                    ]
                ]
            ], to: profile.appendingPathComponent("Secure Preferences"))
        XCTAssertNotNil(
            try XCTUnwrap(ChromiumExtensionImport.discover(in: profile).first).previewIcon(byteLimit: 32_768))
        XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("outside.png")), valid)
    }

    func testArcPreviewUsesLayoutAndMetadataWithoutOpeningCredentialsOrExtensionStores() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let root = library.appendingPathComponent("Application Support/Arc")
        let profile = root.appendingPathComponent("User Data/Default")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../tools/fixtures/arc-import-sidebar.json").standardizedFileURL
        try Data(contentsOf: fixture).write(to: root.appendingPathComponent("StorableSidebar.json"))
        let secret = Data("not a database: synthetic credential contents".utf8)
        for file in ["History", "Login Data", "Cookies"] { try secret.write(to: profile.appendingPathComponent(file)) }
        let id = String(repeating: "a", count: 32)
        try write(
            [
                "extensions": [
                    "settings": [id: ["manifest": ["name": "Fixture extension"], "location": 1, "from_webstore": true]]
                ]
            ],
            to: profile.appendingPathComponent("Secure Preferences"))
        let settings = profile.appendingPathComponent("Local Extension Settings/\(id)")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: settings.appendingPathComponent("LOCK"),
            withDestinationURL: profile.appendingPathComponent("Login Data"))
        let importer = LocalBrowserImport(source: .arc, library: library, includeProfileData: true)
        let preview = importer.preview()
        XCTAssertEqual(preview.source, "Arc")
        XCTAssertTrue(preview.createsProfiles)
        XCTAssertEqual(preview.spaces.map(\.name), ["Personal", "Reading", "Work"])
        XCTAssertEqual(preview.profiles[.passwords], ["Arc — Default"])
        XCTAssertEqual(preview.profiles[.cookies], ["Arc — Default"])
        XCTAssertEqual(preview.extensions.first?.id, "Default/\(id)")
        XCTAssertEqual(preview.extensions.first?.name, "Fixture extension")
        XCTAssertEqual(preview.extensions.first?.profileID, "Default")
        XCTAssertTrue(preview.issues.isEmpty)
        XCTAssertFalse(String(describing: preview).contains("synthetic credential contents"))
        for file in ["History", "Login Data", "Cookies"] {
            XCTAssertEqual(try Data(contentsOf: profile.appendingPathComponent(file)), secret)
        }
        XCTAssertTrue(
            try settings.appendingPathComponent("LOCK").resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
                == true)
    }

    func testMultiProfileBookmarksAggregateCountsAndPreserveSourceFiles() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let root = library.appendingPathComponent("Application Support/Google/Chrome")
        for (profile, children) in [
            (
                "Default",
                [
                    ["name": "One", "type": "url", "url": "https://one.example.test"] as [String: Any],
                    [
                        "name": "Research", "type": "folder",
                        "children": [["name": "Two", "type": "url", "url": "https://two.example.test"]],
                    ],
                ]
            ),
            ("Profile 2", [["name": "Three", "type": "url", "url": "https://three.example.test"]]),
        ] {
            try write(
                ["roots": ["bookmark_bar": ["name": "Saved", "type": "folder", "children": children]]],
                to: root.appendingPathComponent("\(profile)/Bookmarks"))
        }
        let source = root.appendingPathComponent("Default/Bookmarks")
        let before = try Data(contentsOf: source)
        let preview = LocalBrowserImport(source: .chrome, library: library, includeProfileData: false).preview()
        XCTAssertEqual(preview.bookmarks?.pins, 3)
        XCTAssertEqual(preview.bookmarks?.folders, 3)
        XCTAssertEqual(preview.bookmarks?.hasNestedFolders, true)
        XCTAssertEqual(preview.profiles[.bookmarks]?.count, 2)
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertTrue(preview.issues.isEmpty)
    }

    func testUnreadableBookmarkPreviewKeepsCategoryAvailableForExplicitImport() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let file = library.appendingPathComponent("Application Support/Google/Chrome/Default/Bookmarks")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("invalid".utf8).write(to: file)
        let source = LocalBrowserImport(source: .chrome, library: library, includeProfileData: false)
        let preview = source.preview()
        XCTAssertEqual(source.categories, [.bookmarks])
        XCTAssertNil(preview.bookmarks)
        XCTAssertEqual(preview.issues.count, 1)
        XCTAssertTrue(preview.issues[0].contains("Bookmarks couldn’t be previewed"))
    }

    func testGenericSafariPreviewKeepsTheExistingDestinationPolicy() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let file = library.appendingPathComponent("Safari/Bookmarks.plist")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try PropertyListSerialization.data(
            fromPropertyList: [
                "Children": [["URLString": "https://example.test", "URIDictionary": ["title": "Example"]]]
            ], format: .binary, options: 0)
        try bytes.write(to: file)
        let preview = LocalBrowserImport(source: .safari, library: library, includeProfileData: false).preview()
        XCTAssertFalse(preview.createsProfiles)
        XCTAssertEqual(preview.bookmarks?.pins, 1)
        XCTAssertEqual(preview.profiles[.bookmarks], ["Safari"])
    }
}
