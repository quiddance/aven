import XCTest

@testable import AvenUI

final class LibraryAcknowledgmentsTests: XCTestCase {
    func testSourceLinkUsesOnlyThePackagedReleaseVersion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Libraries")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(LibraryAcknowledgments.release(in: nil))
        XCTAssertNil(LibraryAcknowledgments.release(in: root))
        let file = folder.appendingPathComponent("version.txt")
        for value in ["", "1.0", "1.0.0/../../latest", "1.0.0?other", "https://example.com", "1.0.0\n2.0.0"] {
            try Data(value.utf8).write(to: file)
            XCTAssertNil(LibraryAcknowledgments.release(in: root))
        }
        try Data("1.12.3\n".utf8).write(to: file)
        XCTAssertEqual(
            LibraryAcknowledgments.release(in: root, nightly: true)?.absoluteString,
            "https://github.com/quiddance/aven/releases/tag/macos-nightly/v1.12.3")
        XCTAssertEqual(
            LibraryAcknowledgments.release(in: root)?.absoluteString,
            "https://github.com/quiddance/aven/releases/tag/macos/v1.12.3")
    }
}
