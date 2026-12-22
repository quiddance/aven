import XCTest

@testable import AvenCore

final class BrowserImportDiscoveryTests: XCTestCase {
    func testProtectedSourcesWaitForAnExplicitSelectionEvenWhenAnExportIsAvailable() {
        XCTAssertEqual(
            BrowserImportRead.plan(requiresSelection: true, hasSelection: false, hasExport: false), .awaitFolder)
        XCTAssertEqual(
            BrowserImportRead.plan(requiresSelection: true, hasSelection: false, hasExport: true), .exportOnly)
        XCTAssertEqual(BrowserImportRead.plan(requiresSelection: true, hasSelection: true, hasExport: true), .local)
        XCTAssertEqual(BrowserImportRead.plan(requiresSelection: false, hasSelection: false, hasExport: false), .local)
    }

    func testStandardProfileCandidatesAreStrict() {
        XCTAssertEqual(BrowserProfileSelection.standardChromiumName("dEfAult"), "Default")
        XCTAssertEqual(BrowserProfileSelection.standardChromiumName("PROFILE 003"), "Profile 003")
        for name in [
            "Guest Profile", "System Profile", "Work", "Profile ", "Profile +2", "Profile 2\n",
            "Profile ٢", "Profile 1/Default", "Default ", "Default\0",
        ] {
            XCTAssertNil(BrowserProfileSelection.standardChromiumName(name))
        }
    }

    func testConflictingSidebarBindingsNeedAnExactMatch() {
        let ids = ["Profile 2", "profile 2"]
        XCTAssertNil(
            BrowserProfileSelection.chromiumBinding(standard: "Profile 2", spelling: "PROFILE 2", bindings: ids))
        XCTAssertEqual(
            BrowserProfileSelection.chromiumBinding(standard: "Profile 2", spelling: "profile 2", bindings: ids),
            "profile 2")
    }

    func testPartialSuccessSuppressesIssuesAndDenialTakesPriorityOverMissingProfiles() {
        let issues: Set<BrowserImportIssue> = [.missingFolder, .unsupportedLayout, .accessDenied, .linked]
        XCTAssertNil(BrowserImportIssue.resolve(issues, hasData: true))
        XCTAssertEqual(BrowserImportIssue.resolve(issues, hasData: false), .accessDenied)
        XCTAssertEqual(BrowserImportIssue.resolve([], hasData: false), .noData)
    }
}

extension BrowserImportDiscoveryTests {
    func testFolderRecognitionHonorsSourceAndProfileBoundaries() {
        func identify(
            _ family: BrowserFolderLayout.Family, _ name: String = "Moved",
            folders: Set<String> = [], files: Set<String> = []
        ) -> BrowserFolderLayout? {
            BrowserFolderLayout.identify(
                family, name: name, directory: folders.contains, file: files.contains,
                isChromiumProfile: { files.contains("Bookmarks") }, hasChromiumProfiles: { folders.contains("Default") }
            )
        }
        XCTAssertEqual(identify(.arc, files: ["StorableSidebar.json"]), .container)
        XCTAssertEqual(identify(.dia, folders: ["User Data"]), .container)
        XCTAssertNil(identify(.chromium, folders: ["User Data"]))
        XCTAssertEqual(identify(.chromium, folders: ["Default"]), .data)
        XCTAssertEqual(identify(.chromium, files: ["Bookmarks"]), .profile)
        XCTAssertEqual(identify(.opera, files: ["Bookmarks"]), .data)
        for name in ["Guest Profile", "SYSTEM PROFILE"] {
            XCTAssertNil(identify(.chromium, name, files: ["Bookmarks"]))
        }
        XCTAssertEqual(identify(.zen, files: ["zen-sessions-backup/clean.jsonlz4"]), .profile)
        XCTAssertNil(identify(.firefox, files: ["zen-sessions.jsonlz4"]))
        XCTAssertEqual(identify(.firefox, "Profiles"), .profiles)
        XCTAssertEqual(identify(.firefox, folders: ["Profiles"]), .data)
        XCTAssertEqual(identify(.firefox, files: ["places.sqlite"]), .profile)
        XCTAssertNil(identify(.safari, files: ["Bookmarks"]))
        XCTAssertEqual(identify(.safari, files: ["Bookmarks.plist"]), .data)
    }
}
