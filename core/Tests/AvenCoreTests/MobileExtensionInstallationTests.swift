import AvenCore
import Foundation
import XCTest

final class MobileExtensionInstallationTests: XCTestCase {
    func testLocalGrantsStayOutOfBackupsAndCannotReturnWithARemovedProfile() throws {
        let setup = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: setup) }
        let file = setup.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let older = try WorkspaceSnapshot.decode(JSONEncoder().encode(workspace)).workspace
        XCTAssertNil(older.mobileExtensionInstallations)

        let personal = try XCTUnwrap(workspace.profiles.first)
        let studio = AvenProfile(name: "Studio")
        workspace.profiles.append(studio)
        let untrusted = installation(for: studio.id)
        let first = installation(for: personal.id)
        let second = installation(for: studio.id)
        workspace.mobileExtensionInstallations = [first, second]
        try workspace.saveMobile(to: file, includeMobileExtensions: true)
        XCTAssertEqual(try Workspace.loadMobile(from: file).mobileExtensionInstallations, [first, second])

        let portable = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: false)
        XCTAssertNil(try WorkspaceRestorePolicy.decodeBackup(portable).mobileExtensionInstallations)
        let exported = setup.appendingPathComponent("mac-export.json")
        try workspace.saveMobile(to: exported, includeSessionHistory: false)
        XCTAssertNil(try Workspace.loadMobile(from: exported).mobileExtensionInstallations)

        var backup = workspace
        backup.mobileExtensionInstallations = [untrusted]
        let restore = try WorkspaceFileMigration.apply(.restore(backup), current: workspace, file: file, canSave: true)
        guard case .restored(let recovery) = restore.outcome else { return XCTFail("Missing recovery backup") }
        XCTAssertNil(try Workspace.loadMobile(from: recovery).mobileExtensionInstallations)
        XCTAssertEqual(try Workspace.loadMobile(from: file).mobileExtensionInstallations, [first, second])

        var removed = restore.workspace
        XCTAssertTrue(removed.removeProfile(studio.id, isImporting: false))
        try removed.saveMobile(to: file, includeMobileExtensions: true)
        XCTAssertEqual(try Workspace.loadMobile(from: file).mobileExtensionInstallations, [first])
        _ = try WorkspaceFileMigration.apply(.restore(backup), current: removed, file: file, canSave: true)
        XCTAssertEqual(try Workspace.loadMobile(from: file).mobileExtensionInstallations, [first])
    }

    func testWebsiteStyleBudgetBoundsCountAndExpandedBytes() {
        var budget = MobileWebsiteStyleBudget()
        XCTAssertTrue(budget.add(bytes: MobileWebsiteStyleBudget.maximumBytes))
        XCTAssertFalse(budget.add(bytes: 1))
        for _ in 1..<MobileWebsiteStyleBudget.maximumSheets { XCTAssertTrue(budget.add(bytes: 0)) }
        XCTAssertFalse(budget.add(bytes: 0))
    }

    private func installation(for profile: UUID) -> MobileExtensionInstallation {
        let site = "https://example.test/*"
        var installation = MobileExtensionInstallation(
            profile: profile, name: "Test CSS", version: "1", patterns: [site])
        installation.enabled = true
        installation.grants = [site]
        return installation
    }
}
