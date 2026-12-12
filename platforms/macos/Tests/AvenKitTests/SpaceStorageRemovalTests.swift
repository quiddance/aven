import Darwin
import Foundation
import XCTest
@testable import AvenKit

final class SpaceStorageRemovalTests: XCTestCase {
    @MainActor
    func testDurabilityChecksRefuseAliasedFilesAndDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        try Data("synthetic workspace".utf8).write(to: file)
        try SpaceStorage.syncFile(file)
        try SpaceStorage.syncDirectory(root)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertThrowsError(try SpaceStorage.syncFile(alias))
        try FileManager.default.removeItem(at: alias)
        XCTAssertEqual(link(file.path, alias.path), 0)
        XCTAssertThrowsError(try SpaceStorage.syncFile(file))
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertThrowsError(try SpaceStorage.syncDirectory(alias))
    }
}
