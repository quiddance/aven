import AvenCore
import CSQLite
import Darwin
import XCTest

@testable import AvenKit

final class ArcBrowserImportTests: XCTestCase {
    private let passwordVector = "djEwAR8aFsY7NqqhKDyfw1wA+xMUoavkpXCcPwOC/BmRwZ7bQEmSrYSW88dg+klKU+uu"
    private let cookieVector = "djEwRTfeqGxgddNkBjPrC8mQPu7jBwky5Xdx8PzksYQbnOUbPSliT0/rVFPTfBcaXbB6"

    private func fixture(_ name: String = "arc-import-sidebar.json") throws -> Data {
        try Data(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../../tools/fixtures/\(name)").standardizedFileURL)
    }

    private func scratch() throws -> URL {
        let root =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func source(in library: URL) throws -> LocalBrowserImport {
        let root = library.appendingPathComponent("Application Support/Arc")
        let first = root.appendingPathComponent("User Data/Default"),
            second = root.appendingPathComponent("User Data/Profile 2")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try fixture().write(to: root.appendingPathComponent("StorableSidebar.json"))
        try fixture("arc-import-windows.json").write(to: root.appendingPathComponent("StorableWindows.json"))
        for name in ["History", "Login Data", "Cookies"] { try Data([1]).write(to: first.appendingPathComponent(name)) }
        try Data([1]).write(to: second.appendingPathComponent("History"))
        return LocalBrowserImport(source: .arc, library: library, includeProfileData: true)
    }

    func testSidebarCaseVariantBindsOnlyWhenTheVolumeResolvesItToTheSameProfile() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        _ = try source(in: library)
        let root = library.appendingPathComponent("Application Support/Arc")
        let sidebar = String(decoding: try fixture(), as: UTF8.self)
            .replacingOccurrences(of: "Profile 2", with: "profile 2")
        try Data(sidebar.utf8).write(to: root.appendingPathComponent("StorableSidebar.json"))
        let plan = LocalBrowserImport(source: .arc, library: library, includeProfileData: true)
        let profiles = try XCTUnwrap(plan.arc?.profiles)
        let bound = try XCTUnwrap(profiles.first { $0.id == "profile 2" })
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("User Data/profile 2").path) {
            XCTAssertEqual(profiles.count, 2)
            XCTAssertEqual(bound.files[.history]?.first?.deletingLastPathComponent().lastPathComponent, "Profile 2")
        } else {
            XCTAssertEqual(profiles.count, 3)
            XCTAssertTrue(bound.files.isEmpty)
        }
    }

    @MainActor
    func testDirectArcDiscoveryAndOrganizationImportAreAdditiveAndKeepProfilesSeparate() async throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let plan = try source(in: library)
        XCTAssertEqual(plan.categories, [.spaces, .history, .passwords, .cookies])
        XCTAssertEqual(plan.defaultCategories, [.spaces, .history])
        XCTAssertEqual(plan.arc?.profiles.count, 2)
        XCTAssertEqual(plan.arc?.organization?.spaceCount, 3)
        XCTAssertEqual(
            LocalBrowserImport(source: .arc, library: library, includeProfileData: false).categories, [.spaces])
        let beforeSource = try Data(
            contentsOf: library.appendingPathComponent("Application Support/Arc/StorableSidebar.json"))
        let store = AvenStore(engine: nil, stateURL: library.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let report = await store.importArc(try XCTUnwrap(plan.arc), categories: [.spaces])
        XCTAssertFalse(report.hasFailures)
        XCTAssertTrue(report.hasImportedData)
        XCTAssertEqual(report.profilesCreated, 2)
        guard case .organization(let spaces, _, _) = report.rows.first?.outcome else {
            return XCTFail("Organization results must retain structured counts")
        }
        XCTAssertEqual(spaces, 3)
        XCTAssertEqual(Array(store.workspace.spaces.prefix(before.spaces.count)), before.spaces)
        XCTAssertEqual(Array(store.workspace.profiles.prefix(before.profiles.count)), before.profiles)
        XCTAssertEqual(store.workspace.selectedSpaceID, before.selectedSpaceID)
        let imported = Array(store.workspace.spaces.dropFirst(before.spaces.count))
        XCTAssertEqual(imported.map(\.name), ["Personal", "Reading", "Work"])
        XCTAssertEqual(imported[0].profileID, imported[1].profileID)
        XCTAssertNotEqual(imported[0].profileID, imported[2].profileID)
        XCTAssertEqual(imported[0].folders.map(\.collapsed), [false, true, true])
        XCTAssertTrue(imported.allSatisfy { !before.profiles.map(\.id).contains($0.profileID) })
        XCTAssertEqual(try Workspace.load(from: store.workspaceURL).spaces, store.workspace.spaces)
        XCTAssertEqual(
            try Data(contentsOf: library.appendingPathComponent("Application Support/Arc/StorableSidebar.json")),
            beforeSource)
    }

    @MainActor
    func testNativeAvailabilityAndUnreadableWorkspaceRejectProfileImport() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let plan = try XCTUnwrap(source(in: library).arc)
        try FileManager.default.removeItem(
            at: library.appendingPathComponent("Application Support/Arc/User Data/Profile 2/History"))
        let selected = try XCTUnwrap(LocalBrowserImport(source: .arc, library: library, includeProfileData: true).arc)
        let state = library.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: state)
        defer { store.shutdown() }
        XCTAssertTrue(try XCTUnwrap(selected.profiles.first { $0.id == "Profile 2" }).files[.history] == nil)
        let before = store.workspace
        XCTAssertThrowsError(try store.validateArcImport([.passwords]))
        XCTAssertThrowsError(try store.validateArcImport([.cookies]))
        XCTAssertThrowsError(try store.prepareArcImport(selected, categories: [.history]))
        XCTAssertEqual(store.workspace, before)
        let damagedState = library.appendingPathComponent("damaged-workspace.json")
        let damaged = Data("unreadable".utf8)
        try damaged.write(to: damagedState)
        let damagedStore = AvenStore(engine: nil, stateURL: damagedState)
        let secondary = damagedStore.makeRegularWindowStore()
        defer { secondary.shutdown(); damagedStore.shutdown() }
        XCTAssertThrowsError(try secondary.prepareArcImport(plan, categories: [.spaces]))
        XCTAssertEqual(try Data(contentsOf: damagedState), damaged)
    }

    func testLinkedSourceFilesAndProfileDirectoriesAreNotRead() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        _ = try source(in: library)
        let profile = library.appendingPathComponent("Application Support/Arc/User Data/Profile 2")
        try FileManager.default.removeItem(at: profile)
        let state = ["profile": ["info_cache": ["Profile 2": ["name": "Studio"]]]]
        try JSONSerialization.data(withJSONObject: state).write(
            to: profile.deletingLastPathComponent().appendingPathComponent("Local State"))
        let outside = library.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data([1]).write(to: outside.appendingPathComponent("Login Data"))
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: outside)
        let plan = try XCTUnwrap(LocalBrowserImport(source: .arc, library: library, includeProfileData: true).arc)
        let missing = try XCTUnwrap(plan.profiles.first { $0.id == "Profile 2" })
        XCTAssertTrue(missing.files.isEmpty)
        XCTAssertEqual(missing.name, "Arc — Studio")
        let windows = library.appendingPathComponent("Application Support/Arc/StorableWindows.json")
        try FileManager.default.removeItem(at: windows)
        let external = library.appendingPathComponent("outside-windows.json")
        try fixture("arc-import-windows.json").write(to: external)
        try FileManager.default.createSymbolicLink(at: windows, withDestinationURL: external)
        let withoutState = try XCTUnwrap(
            LocalBrowserImport(source: .arc, library: library, includeProfileData: true).arc)
        let additions = ArcSidebarImport.additions(
            organization: withoutState.organization, profiles: [("Default", "Personal")], includingSpaces: true)
        XCTAssertTrue(additions.spaces[0].folders.allSatisfy(\.collapsed))
    }

    func testPublishedChromiumCryptoParametersMatchIndependentOpenSSLFixtures() throws {
        // Synthetic vectors generated with Python hashlib and OpenSSL, independently of this reader.
        let decryptor = try ArcDecryptor(password: Data("fixture-secret".utf8))
        let password = try XCTUnwrap(Data(base64Encoded: passwordVector))
        let cookie = try XCTUnwrap(Data(base64Encoded: cookieVector))
        XCTAssertEqual(try decryptor.decrypt(password), "fixture-password,with\"quotes\nand newline")
        XCTAssertEqual(try decryptor.decrypt(cookie, host: ".example.test", cookieVersion: 24), "fixture-session")
        XCTAssertThrowsError(try decryptor.decrypt(cookie, host: ".different.test", cookieVersion: 24))
        XCTAssertThrowsError(try ArcDecryptor(password: Data("wrong-key".utf8)).decrypt(password))
        XCTAssertThrowsError(try decryptor.decrypt(Data("v20unsupported".utf8)))
        XCTAssertThrowsError(try decryptor.decrypt(password.dropLast()))
    }

    func testCookiesRejectPartitionedSessionExpiredAndWrongHostData() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Cookies")
        let bytes = try XCTUnwrap(Data(base64Encoded: cookieVector))
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        try database(
            file,
            sql: """
                CREATE TABLE meta (key TEXT, value TEXT);
                INSERT INTO meta VALUES ('version', '24');
                CREATE TABLE cookies (host_key TEXT, top_frame_site_key TEXT, name TEXT, value TEXT, encrypted_value BLOB,
                    path TEXT, expires_utc INTEGER, is_secure INTEGER, is_httponly INTEGER, has_expires INTEGER,
                    is_persistent INTEGER, samesite INTEGER, source_scheme INTEGER);
                INSERT INTO cookies VALUES ('.example.test', '', 'session', '', X'\(hex)', '/', 13444473610000000, 1, 1, 1, 1, 1, 2);
                INSERT INTO cookies SELECT host_key, 'https://partition.test', name, value, encrypted_value, path, expires_utc,
                    is_secure, is_httponly, has_expires, is_persistent, samesite, source_scheme FROM cookies LIMIT 1;
                INSERT INTO cookies SELECT host_key, '', name, value, encrypted_value, path, 12000000000000000,
                    is_secure, is_httponly, has_expires, is_persistent, samesite, source_scheme FROM cookies LIMIT 1;
                INSERT INTO cookies SELECT host_key, '', name, value, encrypted_value, path, expires_utc,
                    is_secure, is_httponly, 0, 0, samesite, source_scheme FROM cookies LIMIT 1;
                INSERT INTO cookies SELECT '.different.test', '', name, value, encrypted_value, path, expires_utc,
                    is_secure, is_httponly, has_expires, is_persistent, samesite, source_scheme FROM cookies LIMIT 1;
                """)
        let before = try Data(contentsOf: file)
        let imported = try BrowserCookieImport(
            arc: file, decryptor: ArcDecryptor(password: Data("fixture-secret".utf8)),
            now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.skipped, 4)
        XCTAssertEqual(imported.cookies.first?.value, "fixture-session")
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    @MainActor
    func testPasswordsAreEscapedAndPassedThroughAnUnlinkedDescriptor() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Login Data")
        let bytes = try XCTUnwrap(Data(base64Encoded: passwordVector))
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        try database(
            file,
            sql: """
                CREATE TABLE logins (origin_url TEXT, username_value TEXT, password_value BLOB,
                    blacklisted_by_user INTEGER, scheme INTEGER, federation_url TEXT);
                INSERT INTO logins VALUES ('https://login.example.test/', 'fixture,user', X'\(hex)', 0, 0, NULL);
                INSERT INTO logins VALUES ('file:///private/secret', 'fixture', X'\(hex)', 0, 0, NULL);
                INSERT INTO logins VALUES ('https://blocked.example.test/', 'fixture', X'\(hex)', 1, 0, NULL);
                """)
        let imported = try ArcPasswordImport(
            files: [file], decryptor: ArcDecryptor(password: Data("fixture-secret".utf8)))
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.skipped, 2)
        let csv = try XCTUnwrap(imported.batches.first)
        XCTAssertTrue(
            String(decoding: csv, as: UTF8.self).contains(
                "\"fixture,user\",\"fixture-password,with\"\"quotes\nand newline\""))
        var descriptor: Int32 = -1
        try await ArcPasswordImport.withAnonymousCSV(csv) { path in
            descriptor = try XCTUnwrap(Int32(path.lastPathComponent))
            XCTAssertEqual(path.deletingLastPathComponent().path, "/dev/fd")
            XCTAssertEqual(try Data(contentsOf: path), csv)
            let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
        let closed = fcntl(descriptor, F_GETFD), status = errno
        XCTAssertEqual(closed, -1)
        XCTAssertEqual(status, EBADF)
    }

    private func database(_ file: URL, sql: String) throws {
        var connection: OpaquePointer?
        guard sqlite3_open(file.path, &connection) == SQLITE_OK else { throw ArcImportError.invalidData }
        defer { sqlite3_close(connection) }
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw ArcImportError.invalidData }
    }
}

extension ArcBrowserImportTests {
    func testOnlySelectingMovedArcContainerIncludesSidebar() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        _ = try source(in: library)
        let moved = library.appendingPathComponent("Moved")
        try FileManager.default.moveItem(at: library.appendingPathComponent("Application Support/Arc"), to: moved)
        func selection(_ url: URL) throws -> ArcBrowserImport {
            try XCTUnwrap(
                LocalBrowserImport.discover(
                    source: .arc, includeProfileData: true, diaExport: nil, selectedFolder: url,
                    requiresSelection: true, library: library)?.arc)
        }
        let data = moved.appendingPathComponent("User Data")
        XCTAssertNotNil(try selection(moved).organization)
        XCTAssertNil(try selection(data).organization)
        XCTAssertEqual(try selection(data).profiles.count, 2)
        let profile = try selection(data.appendingPathComponent("Default"))
        XCTAssertNil(profile.organization)
        XCTAssertEqual(profile.profiles.map(\.id), ["Default"])
    }
}
