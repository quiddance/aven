import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandRankingTests: XCTestCase {
    private final class Rows {
        var kinds: [Int32] = []
        var selected: [Int] = []
        var enabled: [Bool] = []
    }

    private func rows(_ bar: UnsafeMutableRawPointer, _ text: String? = nil) -> Rows {
        if let text { text.withCString { setCommandBarQuery(bar, $0) } }
        let rows = Rows()
        visitCommandBar(bar, Unmanaged.passUnretained(rows).toOpaque()) {
            pointer, kind, _, _, _, _, selected, enabled in
            guard let pointer else { return }
            let result = Unmanaged<Rows>.fromOpaque(pointer).takeUnretainedValue()
            if selected != 0 { result.selected.append(result.kinds.count) }
            result.enabled.append(enabled != 0)
            result.kinds.append(kind)
        }
        return rows
    }

    private func submit(_ bar: UnsafeMutableRawPointer, tab: Bool = false, kind expected: Int32) -> String? {
        var kind: Int32 = -1
        let text = submitCommandBar(bar, -1, tab ? 1 : 0, &kind)
        defer { disposeString(text) }
        XCTAssertEqual(kind, expected)
        return text.map { String(cString: $0) }
    }

    private func withWorkspace(_ body: (UnsafeMutableRawPointer, AvenTab, URL) throws -> Void) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        let current = AvenTab(url: try XCTUnwrap(URL(string: "https://original.test/")))
        var mail = AvenTab(url: try XCTUnwrap(URL(string: "https://app.fastmail.com/inbox")))
        mail.title = "Inbox for Fastmail pricing"
        workspace.spaces[0].tabs = [current, mail]
        workspace.spaces[0].selectedTabID = current.id
        var preferences = ProfilePreferences()
        preferences.searchProviders = [
            try XCTUnwrap(SearchProvider(name: "Fastmail.com", queryURL: "https://mail.test/?q={query}")),
            try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://docs.test/?q={query}")),
        ]
        workspace.profiles[0].preferences = preferences
        try JSONEncoder().encode(workspace).write(to: file)
        let handle = try XCTUnwrap(file.path.withCString { openWorkspace($0, nil, nil) })
        defer { closeWorkspace(handle) }
        try body(handle, mail, file)
    }

    func testChildEditingWorkEssentialChecksThePersonalSpaceDestination() throws {
        try withWorkspace { handle, _, _ in
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            defer { withExtendedLifetime(child) {} }
            let work = AvenProfile(name: "Work")
            try owner.mutate(in: child.id) { workspace in
                workspace.profiles.append(work)
                let personal = workspace.spaces[0].profileID
                workspace.websiteProfiles = ["personal.test": personal, "work.test": work.id]
                var tile = AvenTab(url: try XCTUnwrap(URL(string: "https://work.test/home")), pinned: true)
                tile.essential = true
                tile.profileID = work.id
                workspace.spaces[0].tabs.append(tile)
                workspace.spaces[0].selectedTabID = tile.id
            }
            let before = try XCTUnwrap(owner.commandSnapshot(in: child.id))
            let pointer = OpaquePointer(Unmanaged.passUnretained(child).toOpaque())
            let bar = try XCTUnwrap(openRegularWindowCommandBar(pointer, 1))
            defer { closeCommandBar(bar) }
            let personal = "https://personal.test/new"
            XCTAssertEqual(rows(bar, personal).enabled.first, true)
            XCTAssertEqual(submit(bar, kind: 7), personal)
            XCTAssertEqual(rows(bar, "https://work.test/new").enabled.first, false)
            XCTAssertNil(submit(bar, kind: 0))
            XCTAssertEqual(owner.commandSnapshot(in: child.id), before)
        }
    }

    func testEditingEssentialOpensOrdinaryTabOnlyForNavigation() throws {
        try withWorkspace { handle, mail, _ in
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            try owner.mutate { workspace in
                var tab = workspace.spaces[0].tabs[0]
                tab.pinned = true
                tab.essential = true
                tab.pinnedURL = tab.url
                workspace.spaces[0].tabs[0] = tab
            }
            let before = try XCTUnwrap(owner.rawSnapshot)
            let bar = try XCTUnwrap(openCommandBar(handle, 1))
            defer { closeCommandBar(bar) }
            let address = "https://new.example.test/path?q=1#section"
            XCTAssertEqual(rows(bar, address).kinds.first, 1)
            XCTAssertEqual(submit(bar, kind: 7), address)
            XCTAssertEqual(rows(bar, "new phrase").kinds.first, 1)
            XCTAssertNotNil(submit(bar, kind: 7))
            XCTAssertEqual(rows(bar, "fastmail").kinds.first, 2)
            XCTAssertEqual(submit(bar, kind: 3), mail.id.uuidString)
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testTypedDestinationAndPhraseBeatTabsWhileNamesSwitchTabs() throws {
        try withWorkspace { handle, mail, _ in
            for mode: Int32 in [0, 1] {
                let bar = try XCTUnwrap(openCommandBar(handle, mode))
                defer { closeCommandBar(bar) }
                XCTAssertEqual(rows(bar, "fastmail").kinds, [2, 0, 1])
                XCTAssertNil(submit(bar, tab: true, kind: 0))
                XCTAssertEqual(submit(bar, kind: 3), mail.id.uuidString)
                XCTAssertEqual(rows(bar, "inbo").kinds.first, 2)
                XCTAssertEqual(rows(bar, "fastmail pricing").kinds.prefix(2), [1, 2])
                XCTAssertNotNil(submit(bar, kind: 2))
                XCTAssertEqual(rows(bar, "fastmail.com").kinds.first, 1)
                XCTAssertNil(submit(bar, tab: true, kind: 0))
                XCTAssertEqual(submit(bar, kind: 2), "https://fastmail.com")
                let address = "https://app.fastmail.com:8443/inbox?q=hello#here"
                XCTAssertEqual(rows(bar, address).kinds.first, 1)
                XCTAssertEqual(submit(bar, kind: 2), address)
            }
        }
    }

    func testKeyboardSelectionStaleSubmissionAndProviderCompletion() throws {
        try withWorkspace { handle, mail, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(rows(bar, "fastmail pricing").selected, [0])
            moveCommandBarSelection(bar, 1)
            XCTAssertEqual(rows(bar).selected, [1])
            XCTAssertEqual(submit(bar, kind: 3), mail.id.uuidString)
            "docs".withCString { setCommandBarQuery(bar, $0) }
            XCTAssertNil(submit(bar, kind: 0))
            let current = rows(bar)
            XCTAssertEqual(current.selected, [0])
            XCTAssertEqual(current.kinds, [1, 0])
            XCTAssertEqual(submit(bar, tab: true, kind: 1), "Docs")
            XCTAssertEqual(rows(bar, "guide").kinds, [1])
            XCTAssertEqual(submit(bar, kind: 2), "https://docs.test/?q=guide")
        }
    }

    func testLateHistoryCannotReplaceResultsAndRepeatedDestinationsAreSuppressed() throws {
        try withWorkspace { handle, mail, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            var profile: UnsafeMutablePointer<CChar>?
            var query: UnsafeMutablePointer<CChar>?
            _ = rows(bar, "fast")
            let stale = try XCTUnwrap(beginCommandBarHistory(bar, &profile, &query))
            defer { disposeString(stale) }
            let oldProfile = profile
            defer { disposeString(oldProfile) }
            disposeString(query)
            _ = rows(bar, "fastmail")
            let token = try XCTUnwrap(beginCommandBarHistory(bar, &profile, &query))
            defer {
                disposeString(token)
                disposeString(profile)
                disposeString(query)
            }
            XCTAssertEqual(finishCommandBarHistory(bar, stale, oldProfile, nil, nil, nil, -1), 0)
            XCTAssertEqual(commandBarHistoryUnavailable(bar), 0)
            let accepted = mail.url.absoluteString.withCString { duplicate in
                "https://help.test/fastmail".withCString { help in
                    finishCommandBarHistory(bar, token, profile, [duplicate, help, help], nil, [3, 2, 1], 3)
                }
            }
            XCTAssertEqual(accepted, 1)
            XCTAssertNil(submit(bar, kind: 0))
            XCTAssertEqual(rows(bar).kinds, [2, 0, 1, 4])
            XCTAssertEqual(submit(bar, kind: 3), mail.id.uuidString)
        }
    }

    func testSplitClickUsesTheClickedTabInsteadOfTheSelectedSearch() throws {
        for mode: Int32 in [0, 1] {
            try withWorkspace { handle, mail, file in
                let bar = try XCTUnwrap(openCommandBar(handle, mode))
                defer { closeCommandBar(bar) }
                let results = rows(bar, "fastmail pricing")
                XCTAssertEqual(results.kinds.prefix(2), [1, 2])
                XCTAssertEqual(results.selected, [0])
                let prepare: (Int64) -> Int32 = { index in
                    prepareDesktopSplitSubmission(bar, index, 0, nil) { _, _, _, _, _, _, _, _, _ in }
                }
                XCTAssertEqual(prepare(Int64.max), 0)
                XCTAssertEqual(prepare(1), 1)
                var kind: Int32 = -1
                let text = submitSplitCommandBar(bar, 1, 0, &kind)
                defer { disposeString(text) }
                XCTAssertEqual(kind, 2)
                XCTAssertEqual(text.map { String(cString: $0) }, mail.id.uuidString)
                let result = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).spaces[0]
                XCTAssertEqual(result.tabs.count, 2)
                XCTAssertEqual(Set(result.visibleTabIDs), Set(result.tabs.map(\.id)))
                XCTAssertEqual(result.tabs.first?.url.absoluteString, "https://original.test/")
            }
        }
    }

    func testPrivateTabAndRegularSplitUseSameStrongMatch() throws {
        try withWorkspace { handle, mail, file in
            let window = try XCTUnwrap(openDesktopPrivateWindow(handle, nil, nil, nil))
            defer { closeDesktopPrivateWindow(window) }
            let session = DesktopPrivateWindow.fromHandle(window)
            let space = try XCTUnwrap(session.snapshot?.spaces.first).id.uuidString
            let other = try XCTUnwrap(
                try session.apply(.addTab, id: space, value: mail.url.absoluteString, argument: mail.title))
            _ = try session.apply(.addTab, id: space, value: "https://private.test/", argument: "Private")
            let privateBar = try XCTUnwrap(openPrivateWindowCommandBar(window, 0))
            defer { closeCommandBar(privateBar) }
            XCTAssertEqual(rows(privateBar, "fastmail").kinds.first, 2)
            XCTAssertEqual(submit(privateBar, kind: 3), other.uuidString)
            XCTAssertEqual(rows(privateBar, "fastmail pricing").kinds.first, 1)

            let bar = try XCTUnwrap(openCommandBar(handle, 1))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(rows(bar, "fastmail").kinds.first, 2)
            var kind: Int32 = -1
            let text = submitSplitCommandBar(bar, -1, 0, &kind)
            defer { disposeString(text) }
            XCTAssertEqual(kind, 2)
            XCTAssertEqual(text.map { String(cString: $0) }, mail.id.uuidString)
            let result = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).spaces[0]
            XCTAssertEqual(result.tabs.count, 2)
            XCTAssertEqual(Set(result.visibleTabIDs), Set(result.tabs.map(\.id)))
        }
    }
}
