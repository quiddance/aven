import Darwin
import Foundation
import XCTest
@testable import AvenKit

final class RecoveryKeyFileTests: XCTestCase {
    func testReadbackPrivatePermissionsAndNoReplacement() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 0x42, count: 90), file = directory.appendingPathComponent("fixture.aven-recovery")
        XCTAssertEqual(try RecoveryKeyFile.writeAndReadBack(key, to: file, excluding: []), key)
        var info = stat(); XCTAssertEqual(lstat(file.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o077, 0)
        XCTAssertThrowsError(try RecoveryKeyFile.writeAndReadBack(key, to: file, excluding: []))
        XCTAssertEqual(try Data(contentsOf: file), key)
    }
    func testRejectsBrowserDataAndLinkedDestinations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 0x42, count: 90), file = directory.appendingPathComponent("fixture.aven-recovery")
        XCTAssertThrowsError(try RecoveryKeyFile.writeAndReadBack(key, to: file, excluding: [directory]))
        let target = directory.appendingPathComponent("target")
        try Data("unchanged".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertThrowsError(try RecoveryKeyFile.writeAndReadBack(key, to: file, excluding: []))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "unchanged")
    }
}
