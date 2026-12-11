import AvenCore
import CSQLite
import Darwin
import XCTest

@testable import AvenKit

final class BrowserMigrationTests: XCTestCase {
    private let extensionID = String(repeating: "a", count: 32)
    private let secondID = String(repeating: "b", count: 32)

    private func scratch() throws -> URL {
        let root =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let directory = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func json(_ value: Any, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: value, options: .sortedKeys).write(to: file)
    }

    private func session(_ file: URL) throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "spaces": [
                ["uuid": "home", "name": "Personal", "containerTabId": 0],
                ["uuid": "work", "name": "Work", "containerTabId": 4],
            ],
            "folders": [["id": "folder", "name": "Work links", "workspaceId": "work", "pinned": true]],
            "tabs": [
                [
                    "zenWorkspace": "work", "zenSyncId": "pin", "userContextId": 4, "pinned": true,
                    "groupId": "folder", "zenLiveFolderItemId": NSNull(), "zenStaticLabel": NSNull(),
                    "entries": [["url": "https://example.test/work", "title": "Work link"]],
                ],
                [
                    "zenWorkspace": "work", "zenSyncId": "personal", "userContextId": 0,
                    "entries": [["url": "https://example.test/personal", "title": "Personal account"]],
                ],
            ],
        ])
        var bytes = Data("mozLz40\0".utf8)
        for shift in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8((payload.count >> shift) & 255)) }
        bytes.append(0xf0)
        var remaining = payload.count - 15
        while remaining >= 255 { bytes.append(255); remaining -= 255 }
        bytes.append(UInt8(remaining)); bytes.append(payload)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: file)
    }

    private func database(_ file: URL, sql: String) throws {
        var connection: OpaquePointer?
        guard sqlite3_open(file.path, &connection) == SQLITE_OK else { throw ArcImportError.invalidData }
        defer { sqlite3_close(connection) }
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw ArcImportError.invalidData }
    }

    @MainActor
    func testZenImportsOrganizationAndCookiesIntoMatchingFreshProfiles() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appendingPathComponent("Application Support/zen/Profiles/source.default")
        try session(profile.appendingPathComponent("zen-sessions.jsonlz4"))
        try Data("[Profile0]\nName=Source profile\nIsRelative=1\nPath=Profiles/source.default\n".utf8)
            .write(
                to: profile.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
                    "profiles.ini"))
        try json(
            [
                "identities": [
                    ["userContextId": 4, "public": true, "name": "Work account"],
                    ["userContextId": 7, "public": false, "name": "Private fixture"],
                ]
            ],
            to: profile.appendingPathComponent("containers.json"))
        let cookies = profile.appendingPathComponent("cookies.sqlite")
        try database(
            cookies,
            sql: """
                PRAGMA user_version = 15;
                CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT, path TEXT, isSecure INTEGER,
                    isHttpOnly INTEGER, sameSite INTEGER, expiry INTEGER, originAttributes TEXT,
                    isPartitionedAttributeSet INTEGER, schemeMap INTEGER);
                INSERT INTO moz_cookies VALUES ('example.test', 'default', 'default-fixture', '/', 1, 1, 1, 2000000000, '', 0, 2);
                INSERT INTO moz_cookies VALUES ('example.test', 'work', 'work-fixture', '/', 1, 1, 1, 2000000000, '^userContextId=4', 0, 2);
                INSERT INTO moz_cookies VALUES ('example.test', 'other', 'other-fixture', '/', 1, 1, 1, 2000000000, '^userContextId=7', 0, 2);
                INSERT INTO moz_cookies VALUES ('example.test', 'partitioned', 'partition-fixture', '/', 1, 1, 1, 2000000000, '^userContextId=4&partitionKey=x', 0, 2);
                """)
        let beforeCookies = try Data(contentsOf: cookies)
        let plan = LocalBrowserImport(source: .zen, library: root, includeProfileData: true)
        XCTAssertEqual(plan.categories, [.spaces, .cookies])
        XCTAssertEqual(plan.defaultCategories, [.spaces])
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let report = await store.importZen(try XCTUnwrap(plan.zen), categories: [.spaces, .cookies])
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(report.profilesCreated, 2)
        XCTAssertTrue(report.profiles.contains { $0.name == "Zen — Source profile · Work account" })
        XCTAssertEqual(store.workspace.selectedSpaceID, before.selectedSpaceID)
        XCTAssertEqual(Array(store.workspace.spaces.prefix(before.spaces.count)), before.spaces)
        let imported = Array(store.workspace.spaces.dropFirst(before.spaces.count))
        let work = try XCTUnwrap(imported.first { $0.name == "Work" })
        let home = try XCTUnwrap(imported.first { $0.name == "Personal" })
        XCTAssertEqual(work.tabs.map(\.title), ["Work link", "Personal account"])
        XCTAssertEqual(work.tabs.last?.profileID, home.profileID)
        XCTAssertEqual(
            engine.importedCookies.first { $0.profile == work.profileID.uuidString }?.rows.map {
                $0["name"] as? String
            }, ["work"])
        XCTAssertEqual(
            engine.importedCookies.first { $0.profile == home.profileID.uuidString }?.rows.map {
                $0["name"] as? String
            }, ["default"])
        XCTAssertEqual(try Data(contentsOf: cookies), beforeCookies)
        XCTAssertTrue(engine.createdProfiles.isEmpty)
        XCTAssertEqual(try Workspace.load(from: store.workspaceURL).spaces, store.workspace.spaces)
    }

    func testZenCleanBackupFallbackAndLinkedProfileRejection() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appendingPathComponent("Application Support/zen/Profiles/fixture")
        try session(profile.appendingPathComponent("zen-sessions-backup/clean.jsonlz4"))
        try Data("invalid".utf8).write(to: profile.appendingPathComponent("zen-sessions.jsonlz4"))
        let plan = LocalBrowserImport(source: .zen, library: root, includeProfileData: false)
        XCTAssertEqual(plan.categories, [.spaces])
        let link = profile.deletingLastPathComponent().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: profile)
        XCTAssertEqual(
            LocalBrowserImport(source: .zen, library: root, includeProfileData: false).zen?.profiles.count, 2)
    }

    private func extensions(in profile: URL) throws {
        try json(
            [
                "extensions": [
                    "settings": [
                        extensionID: [
                            "manifest": ["name": "Fixture extension", "version": "1"], "location": 1,
                            "from_webstore": true,
                        ],
                        secondID: ["manifest": ["name": "Unpacked fixture"], "location": 4],
                        "../../invalid": ["manifest": ["name": "Invalid"], "location": 1, "from_webstore": true],
                    ]
                ]
            ], to: profile.appendingPathComponent("Secure Preferences"))
    }

    @MainActor
    func testChromiumExtensionsAreOptInIndividuallySelectedAndProfileBound() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Application Support/Google/Chrome")
        try extensions(in: source.appendingPathComponent("Default"))
        try extensions(in: source.appendingPathComponent("Profile 2"))
        let plan = LocalBrowserImport(source: .chrome, library: root, includeProfileData: true)
        XCTAssertEqual(plan.categories, [.extensions])
        XCTAssertEqual(plan.defaultCategories, [])
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let report = await store.importArc(
            try XCTUnwrap(plan.chrome), categories: [.extensions], extensions: ["Profile 2/\(extensionID)"])
        XCTAssertEqual(report.profilesCreated, 1)
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(engine.extensionImports.count, 1)
        XCTAssertEqual(engine.extensionImports.first?.id, extensionID)
        XCTAssertEqual(engine.extensionImports.first?.profile, store.workspace.profiles.last?.id.uuidString)
        XCTAssertFalse(engine.extensionImports.first?.data ?? true)
        XCTAssertFalse(before.profiles.contains { $0.id.uuidString == engine.extensionImports.first?.profile })
        XCTAssertEqual(report.profiles.first?.rows.first?.title, "Fixture extension")
        XCTAssertEqual(Array(store.workspace.spaces.prefix(before.spaces.count)), before.spaces)
        XCTAssertTrue(engine.createdProfiles.isEmpty)
        let settings = source.appendingPathComponent("Default/Local Extension Settings/\(extensionID)")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        for (name, value) in [
            ("LOCK", ""), ("CURRENT", "MANIFEST-000001\n"), ("MANIFEST-000001", "owned fixture bytes"),
        ] {
            try Data(value.utf8).write(to: settings.appendingPathComponent(name))
        }
        let withSettings = await store.importArc(
            try XCTUnwrap(plan.chrome), categories: [.extensions],
            extensions: ["Default/\(extensionID)"], extensionSettings: true)
        XCTAssertFalse(withSettings.hasFailures)
        XCTAssertEqual(engine.extensionImports.count, 2)
        XCTAssertTrue(engine.extensionImports.last?.data ?? false)
        XCTAssertNotEqual(engine.extensionImports.first?.profile, engine.extensionImports.last?.profile)
        XCTAssertTrue(withSettings.profiles.first?.rows.first?.detail?.contains("2 Storage API settings") ?? false)
        XCTAssertEqual(try Data(contentsOf: settings.appendingPathComponent("CURRENT")), Data("MANIFEST-000001\n".utf8))
    }

    func testExtensionSnapshotIsPrivateIndependentBoundedAndRejectsLinks() throws {
        let profile = try scratch()
        defer { try? FileManager.default.removeItem(at: profile) }
        try extensions(in: profile)
        let item = try XCTUnwrap(ChromiumExtensionImport.discover(in: profile).first { $0.id == extensionID })
        let source = profile.appendingPathComponent("Local Extension Settings/\(extensionID)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for (name, value) in [("LOCK", ""), ("CURRENT", "MANIFEST-000001\n"), ("MANIFEST-000001", "fixture bytes")] {
            try Data(value.utf8).write(to: source.appendingPathComponent(name))
        }
        let snapshot = try item.snapshot()
        defer { try? FileManager.default.removeItem(at: snapshot) }
        let attributes = try FileManager.default.attributesOfItem(atPath: snapshot.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        let copied = snapshot.appendingPathComponent("local/CURRENT")
        XCTAssertEqual(try Data(contentsOf: copied), try Data(contentsOf: source.appendingPathComponent("CURRENT")))
        XCTAssertNotEqual(
            try FileManager.default.attributesOfItem(atPath: copied.path)[.systemFileNumber] as? NSNumber,
            try FileManager.default.attributesOfItem(atPath: source.appendingPathComponent("CURRENT").path)[
                .systemFileNumber] as? NSNumber)
        try FileManager.default.createSymbolicLink(
            at: source.appendingPathComponent("000001.ldb"),
            withDestinationURL: source.appendingPathComponent("CURRENT"))
        XCTAssertThrowsError(try item.snapshot())
    }

    func testExtensionSnapshotRejectsAStorageDatabaseLockedByTheSource() throws {
        let profile = try scratch()
        defer { try? FileManager.default.removeItem(at: profile) }
        try extensions(in: profile)
        let item = try XCTUnwrap(ChromiumExtensionImport.discover(in: profile).first { $0.id == extensionID })
        let database = profile.appendingPathComponent("Local Extension Settings/\(extensionID)")
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        let lock = database.appendingPathComponent("LOCK")
        try Data().write(to: lock)
        let process = Process(), ready = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-c",
            "import fcntl,os,signal,sys; f=open(sys.argv[1], 'rb+'); fcntl.lockf(f, fcntl.LOCK_EX); os.write(1,b'1'); signal.pause()",
            lock.path,
        ]
        process.standardOutput = ready
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        XCTAssertEqual(ready.fileHandleForReading.readData(ofLength: 1), Data("1".utf8))
        XCTAssertThrowsError(try item.snapshot()) { error in
            XCTAssertTrue(error.localizedDescription.contains("Quit the source browser"))
        }
    }

    func testExtensionSnapshotRejectsNonRegularLockFilesWithoutWaitingForAWriter() throws {
        let profile = try scratch()
        defer { try? FileManager.default.removeItem(at: profile) }
        try extensions(in: profile)
        let item = try XCTUnwrap(ChromiumExtensionImport.discover(in: profile).first { $0.id == extensionID })
        let source = profile.appendingPathComponent("Local Extension Settings/\(extensionID)")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let lock = source.appendingPathComponent("LOCK")
        XCTAssertEqual(mkfifo(lock.path, 0o600), 0)
        XCTAssertThrowsError(try item.snapshot())
    }
}
