import AvenCore
import Darwin
import Foundation
import XCTest
@testable import AvenKit
@testable import CustosMac

final class LiveFolderSecretFilesTests: XCTestCase {
    func testPrivateCredentialsUseOnlyTheRegisteredProfileFilesystem() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let data = Data("owned-fixture-secret".utf8)
        _ = try fixture.perform(.write(data))
        XCTAssertEqual(try fixture.perform(.read), data)
        let info = try FileManager.default.attributesOfItem(atPath: fixture.file.path)
        XCTAssertEqual((info[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        _ = try fixture.perform(.remove)
        XCTAssertThrowsError(try fixture.perform(.read))
        SpaceStorageFiles.unregister(fixture.profile, workspace: fixture.workspace, ticket: fixture.ticket)
        XCTAssertThrowsError(try fixture.perform(.write(data)))
    }

    func testPrivateReadsRejectLinksAndWritesCannotFollowThemOutsideTheProfile() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let original = Data("outside-owned-fixture".utf8)
        _ = try fixture.perform(.write(Data("initial".utf8)))
        let outside = fixture.root.appendingPathComponent("outside")
        try original.write(to: outside)
        try FileManager.default.removeItem(at: fixture.file)
        try FileManager.default.createSymbolicLink(at: fixture.file, withDestinationURL: outside)
        XCTAssertThrowsError(try fixture.perform(.read))
        _ = try fixture.perform(.write(Data("replacement".utf8)))
        XCTAssertEqual(try Data(contentsOf: outside), original)
        try FileManager.default.removeItem(at: fixture.file)
        XCTAssertEqual(link(outside.path, fixture.file.path), 0)
        XCTAssertThrowsError(try fixture.perform(.read))
    }

    func testAStaleMountCannotCreateACredentialFileOnTheFallbackFilesystem() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let mount = SpaceStorageMount(
            directory: fixture.directory, filesystem: fixture.device &+ 1,
            guardian: getpid(), ticket: fixture.ticket)
        SpaceStorageFiles.register(mount, profile: fixture.profile, workspace: fixture.workspace)
        XCTAssertThrowsError(try fixture.perform(.write(Data("secret".utf8))))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent(".aven-private").path))
    }

    private struct Fixture {
        let root: URL
        let directory: URL
        let workspace: URL
        let profile = UUID(), connection = UUID(), ticket = UUID()
        let device: UInt64
        var file: URL {
            directory.appendingPathComponent(".aven-private/LiveFolder-" + connection.uuidString + ".json")
        }
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .resolvingSymlinksInPath()
            directory = root.appendingPathComponent("registered-volume")
            workspace = root.appendingPathComponent("workspace.json")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var info = stat()
            guard stat(directory.path, &info) == 0 else { throw SpaceStorageError.unavailable }
            device = UInt64(bitPattern: Int64(info.st_dev))
            SpaceStorageFiles.register(
                SpaceStorageMount(directory: directory, filesystem: device, guardian: getpid(), ticket: ticket),
                profile: profile, workspace: workspace)
        }
        func perform(_ operation: SpaceStorageFiles.LiveCredentialOperation) throws -> Data? {
            try SpaceStorageFiles.liveCredential(
                profile: profile, workspace: workspace, connection: connection, operation: operation)
        }
        func close() {
            SpaceStorageFiles.unregister(profile, workspace: workspace, ticket: ticket)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
