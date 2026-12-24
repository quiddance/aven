import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class GeneralBrowserPreferencesTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    func testGeneralDefaultsReadWithoutWritingTheWorkspace() throws {
        try withWorkspace { owner, path in
            let before = try Data(contentsOf: path)
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            for (key, expected) in [(Int32(0), Int32(0)), (2, 1), (3, 1)] {
                var value: Int32 = -1
                XCTAssertEqual(getDesktopBrowserPreference(handle, key, &value), 0)
                XCTAssertEqual(value, expected)
            }
            XCTAssertEqual(owner.snapshot?.sidebarPosition ?? .left, .left)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testRestoreSessionDefaultsAndPersistsWithoutChangingExistingPreferenceKeys() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var value: Int32 = -1
            XCTAssertEqual(getDesktopBrowserPreference(handle, 2, &value), 0)
            XCTAssertEqual(value, 1)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 0, 1, nil), 0)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 1, 0, nil), 0)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 2, 0, nil), 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.preferences?.restoreSession, false)
            XCTAssertEqual(saved.preferences?.showFullURL, true)
            XCTAssertEqual(saved.preferences?.quickViewShiftClick, false)
            XCTAssertEqual(getDesktopBrowserPreference(handle, 2, &value), 0)
            XCTAssertEqual(value, 0)
        }
    }

    func testQuitWarningDefaultsForLegacyPreferencesAndPersistsIndependently() throws {
        XCTAssertTrue(try JSONDecoder().decode(BrowserPreferences.self, from: Data("{}".utf8)).warnBeforeQuitting)
        XCTAssertTrue(
            try JSONDecoder().decode(BrowserPreferences.self, from: Data("{\"warnBeforeQuitting\":7}".utf8))
                .warnBeforeQuitting)
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var value: Int32 = -1
            XCTAssertEqual(getDesktopBrowserPreference(handle, 3, &value), 0)
            XCTAssertEqual(value, 1)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 3, 0, nil), 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.preferences?.warnBeforeQuitting, false)
            XCTAssertEqual(saved.preferences?.restoreSession, true)
            XCTAssertEqual(getDesktopBrowserPreference(handle, 3, &value), 0)
            XCTAssertEqual(value, 0)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 3, 1, nil), 0)
            XCTAssertEqual(owner.rawSnapshot?.preferences?.warnBeforeQuitting, true)
        }
    }

    func testAutomaticUpdatesDefaultsAndPersistsWithoutChangingOtherPreferences() throws {
        XCTAssertTrue(try JSONDecoder().decode(BrowserPreferences.self, from: Data("{}".utf8)).automaticAppUpdates)
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var value: Int32 = -1
            XCTAssertEqual(getDesktopBrowserPreference(handle, 4, &value), 0)
            XCTAssertEqual(value, 1)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 4, 0, nil), 0)
            XCTAssertEqual(getDesktopBrowserPreference(handle, 4, &value), 0)
            XCTAssertEqual(value, 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.preferences?.automaticAppUpdates, false)
            XCTAssertEqual(saved.preferences?.restoreSession, true)
            XCTAssertEqual(saved.preferences?.warnBeforeQuitting, true)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 4, 7, nil), WorkspaceStatus.invalid.rawValue)
        }
    }

    func testRestoreOffAppliesExistingNavigationAndSessionPlacementPolicy() throws {
        try withWorkspace { owner, _ in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test/")))
            let navigation = try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://source.test/previous", tab.url.absoluteString], "selectedIndex": 1,
                ]))
            try owner.mutate {
                $0.spaces[0].tabs = [tab]
                $0.spaces[0].selectedTabID = tab.id
                $0.tabNavigation = [tab.id: navigation]
            }
            XCTAssertNotNil(owner.rawSnapshot?.tabNavigation)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 2, 0, nil), 0)
            XCTAssertNil(owner.rawSnapshot?.tabNavigation)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.first?.id, tab.id)
            XCTAssertThrowsError(
                try owner.savePrimaryWindowPlacement(WindowPlacement(x: 0, y: 0, width: 880, height: 670))
            ) {
                XCTAssertEqual($0 as? WorkspaceStatus, .unsupported)
            }
            XCTAssertEqual(setDesktopBrowserPreference(handle, 2, 1, nil), 0)
            XCTAssertEqual(owner.rawSnapshot?.preferences?.restoreSession, true)
        }
    }

    func testPinnedLinkPreferencePersistsAndOnlyChangesUnmodifiedNewPagePolicy() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var value: Int32 = -1
            XCTAssertEqual(getDesktopBrowserPreference(handle, 9, &value), 0)
            XCTAssertEqual(value, 1)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 9, 0, nil), 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            let preferences = try XCTUnwrap(saved.preferences)
            XCTAssertFalse(preferences.quickViewPinnedLinks)
            XCTAssertTrue(preferences.quickViewShiftClick)
            let url = try XCTUnwrap(URL(string: "https://example.test/new"))
            XCTAssertNil(
                preferences.linkPresentation(
                    url, openerPinned: true, glanceChord: false,
                    shiftOnly: false, noModifiers: true, fromContextMenu: false, opensNewPage: true))
            XCTAssertEqual(
                preferences.linkPresentation(
                    url, openerPinned: true, glanceChord: false,
                    shiftOnly: true, noModifiers: false, fromContextMenu: false, opensNewPage: true), .quickView)
            XCTAssertEqual(getDesktopBrowserPreference(handle, 9, &value), 0)
            XCTAssertEqual(value, 0)
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(setDesktopBrowserPreference(handle, 9, 7, nil), 0)
            owner.visitSnapshot { _ in XCTAssertNotEqual(setDesktopBrowserPreference(handle, 9, 1, nil), 0) }
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 9, 1, nil), 0)
            let enabled = try XCTUnwrap(owner.rawSnapshot?.preferences)
            XCTAssertEqual(
                enabled.linkPresentation(
                    url, openerPinned: true, glanceChord: false,
                    shiftOnly: false, noModifiers: true, fromContextMenu: false, opensNewPage: true), .quickView)
            XCTAssertNil(
                enabled.linkPresentation(
                    url, openerPinned: false, glanceChord: false,
                    shiftOnly: false, noModifiers: true, fromContextMenu: false, opensNewPage: true))
            XCTAssertNil(
                enabled.linkPresentation(
                    url, openerPinned: true, glanceChord: false,
                    shiftOnly: false, noModifiers: true, fromContextMenu: true, opensNewPage: true))
        }
    }

    func testShiftClickPreferencePersistsWithoutChangingPinnedLinks() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var value: Int32 = -1
            XCTAssertEqual(getDesktopBrowserPreference(handle, 1, &value), 0)
            XCTAssertEqual(value, 1)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 1, 0, nil), 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            let options = try XCTUnwrap(saved.preferences)
            XCTAssertFalse(options.quickViewShiftClick)
            XCTAssertTrue(options.quickViewPinnedLinks)
            let url = try XCTUnwrap(URL(string: "https://example.test/target"))
            XCTAssertNil(
                options.linkPresentation(
                    url, openerPinned: false, glanceChord: false,
                    shiftOnly: true, noModifiers: false, fromContextMenu: false, opensNewPage: true))
            XCTAssertEqual(
                options.linkPresentation(
                    url, openerPinned: true, glanceChord: false,
                    shiftOnly: false, noModifiers: true, fromContextMenu: false, opensNewPage: true), .quickView)
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(setDesktopBrowserPreference(handle, 1, 4, nil), 0)
            owner.visitSnapshot { _ in XCTAssertNotEqual(setDesktopBrowserPreference(handle, 1, 1, nil), 0) }
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 1, 1, nil), 0)
            XCTAssertEqual(
                owner.rawSnapshot?.preferences?.linkPresentation(
                    url, openerPinned: false, glanceChord: false,
                    shiftOnly: true, noModifiers: false, fromContextMenu: false, opensNewPage: true), .quickView)
        }
    }

    func testExternalLinksGlancePreferencePersistsIndependentlyAndRejectsInvalidWrites() throws {
        try withWorkspace { owner, path in
            try owner.mutate { workspace in
                var preferences = BrowserPreferences()
                preferences.defaultLinkSpaceID = workspace.spaces[0].id
                workspace.preferences = preferences
            }
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            var value: Int32 = -1
            XCTAssertEqual(getDesktopBrowserPreference(handle, 10, &value), 0)
            XCTAssertEqual(value, 1)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 10, 0, nil), 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.preferences?.externalLinksInGlance, false)
            XCTAssertNil(saved.preferences?.defaultLinkSpaceID)
            XCTAssertEqual(saved.preferences?.quickViewPinnedLinks, true)
            XCTAssertEqual(saved.preferences?.quickViewShiftClick, true)
            XCTAssertEqual(getDesktopBrowserPreference(handle, 10, &value), 0)
            XCTAssertEqual(value, 0)
            let before = try Data(contentsOf: path)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 10, 7, nil), WorkspaceStatus.invalid.rawValue)
            owner.visitSnapshot { _ in XCTAssertNotEqual(setDesktopBrowserPreference(handle, 10, 1, nil), 0) }
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 10, 1, nil), 0)
            XCTAssertEqual(owner.rawSnapshot?.preferences?.externalLinksInGlance, true)
        }
    }

    func testInvalidPreferenceArgumentsDoNotChangeSavedWorkspaceOrOutput() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: path)
            var value: Int32 = 17
            XCTAssertEqual(getDesktopBrowserPreference(handle, 99, &value), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(value, 17)
            XCTAssertEqual(getDesktopBrowserPreference(handle, 2, nil), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(getDesktopBrowserPreference(nil, 2, &value), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 2, 7, nil), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 3, 7, nil), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 99, 1, nil), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }
}
