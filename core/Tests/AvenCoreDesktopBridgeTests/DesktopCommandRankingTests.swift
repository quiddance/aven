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

    private func withWorkspace(
        onlyCurrent: Bool = false, _ body: (UnsafeMutableRawPointer, AvenTab, URL) throws -> Void
    ) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        let current = AvenTab(url: try XCTUnwrap(URL(string: "https://original.test/")))
        var mail = AvenTab(url: try XCTUnwrap(URL(string: "https://app.fastmail.com/inbox")))
        mail.title = "Inbox for Fastmail pricing"
        workspace.spaces[0].tabs = onlyCurrent ? [current] : [current, mail]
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

    private func completion(_ bar: UnsafeMutableRawPointer, preview: Bool) -> String? {
        var flag: Int32 = -1
        let text = commandBarCompletion(bar, &flag)
        defer { disposeString(text) }
        XCTAssertEqual(flag, preview ? 1 : 0)
        return text.map { String(cString: $0) }
    }

    func testCommandCompletionIsDetachedFromLookupUntilEdited() throws {
        try withWorkspace { handle, mail, _ in
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            for mode: Int32 in [0, 1] {
                let bar = try XCTUnwrap(openCommandBar(handle, mode))
                defer { closeCommandBar(bar) }
                XCTAssertNil(completion(bar, preview: false))
                XCTAssertEqual(rows(bar, "fastmail").selected, [0])
                XCTAssertEqual(completion(bar, preview: false), mail.url.absoluteString)
                XCTAssertEqual(rows(bar, "fastmail pricing").selected, [0])
                moveCommandBarSelection(bar, 1)
                XCTAssertEqual(rows(bar).selected, [1])
                XCTAssertEqual(completion(bar, preview: true), mail.url.absoluteString)
                moveCommandBarSelection(bar, .min)
                XCTAssertEqual(rows(bar).selected, [0])
                XCTAssertNil(completion(bar, preview: false))
                moveCommandBarSelection(bar, 1)
                let edit = try XCTUnwrap(completion(bar, preview: true)) + "?q=one%20two#part"
                XCTAssertEqual(rows(bar, edit).kinds.first, 1)
                XCTAssertNil(completion(bar, preview: false))
                XCTAssertEqual(submit(bar, kind: 2), edit)
            }
            let split = try XCTUnwrap(openSplitCommandBar(handle))
            defer { closeCommandBar(split) }
            XCTAssertEqual(rows(split, "fastmail pricing").selected, [0])
            moveCommandBarSelection(split, 1)
            XCTAssertEqual(completion(split, preview: true), mail.url.absoluteString)
            try owner.mutate { workspace in workspace.spaces[0].tabs.removeLast() }
            XCTAssertNil(completion(split, preview: false))
            _ = rows(split)
            XCTAssertNil(completion(split, preview: false))
        }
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

    func testEmptySpaceUsesItsEngineAndRejectsRetiredHistoryAndDraft() throws {
        try withWorkspace { handle, _, file in
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            try owner.mutate { workspace in
                workspace.spaces[0].selectedTabID = nil
                workspace.spaces[0].tabs = []
            }
            let before = try Data(contentsOf: file)
            let profile = try JSONDecoder().decode(Workspace.self, from: before).spaces[0].profileID.uuidString
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            let phrase = "quiet garden"
            let destination = "https://preferred.test/search?q=quiet+garden"
            var historyProfile: UnsafeMutablePointer<CChar>?
            var query: UnsafeMutablePointer<CChar>?
            setCommandBarQuery(bar, phrase)
            let token = try XCTUnwrap(beginCommandBarHistory(bar, &historyProfile, &query))
            defer {
                disposeString(token)
                disposeString(historyProfile)
                disposeString(query)
            }
            setCommandBarQuery(bar, "")
            XCTAssertNil(submit(bar, kind: 0))
            setCommandBarQuery(bar, phrase)
            XCTAssertEqual(finishCommandBarHistory(bar, token, historyProfile, nil, nil, nil, -1), 0)
            phrase.withCString { text in
                destination.withCString { url in
                    XCTAssertEqual(setDesktopNativeSearch(bar, profile, text, [text], [url], 1, 1, 0, 1), 1)
                }
            }
            XCTAssertEqual(rows(bar).kinds, [1])
            XCTAssertEqual(submit(bar, kind: 2), destination)
            let address = "https://example.test/path?exact=1"
            setCommandBarQuery(bar, address)
            XCTAssertEqual(setDesktopNativeSearch(bar, profile, address, nil, nil, 0, 1, 0, 1), 1)
            XCTAssertEqual(rows(bar).kinds, [1])
            XCTAssertEqual(submit(bar, kind: 2), address)
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }

    func testDraftAndSaveRejectFragmentOnlyWithoutChangingDefault() throws {
        try withWorkspace { handle, _, file in
            let before = try Data(contentsOf: file)
            let profile = try JSONDecoder().decode(Workspace.self, from: before).profiles[0].id.uuidString
            var valid: Int32 = -1
            var duplicate: Int32 = -1
            var status: Int32 = -1
            let fragment = "https://example.test/#q=%s"
            XCTAssertEqual(validateDesktopSearchProvider(handle, profile, "More", fragment, &valid, &duplicate), 0)
            XCTAssertEqual(valid, 0)
            XCTAssertEqual(duplicate, 0)
            let added = addDesktopSearchProvider(handle, profile, "More", fragment, &status, nil)
            defer { disposeString(added) }
            XCTAssertNil(added)
            XCTAssertNotEqual(status, 0)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(
                validateDesktopSearchProvider(
                    handle, profile, "More", "https://example.test/%s#help", &valid, &duplicate),
                0)
            XCTAssertEqual(valid, 1)
        }
    }

    func testProviderTreatsDomainLiterallyAndRetiresWhenRemoved() throws {
        try withWorkspace { handle, _, file in
            let profile = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).profiles[0]
            let docs = try XCTUnwrap(profile.preferences?.searchProviders.last)
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            _ = rows(bar, "docs")
            XCTAssertEqual(submit(bar, tab: true, kind: 1), "Docs")
            XCTAssertTrue(rows(bar).kinds.isEmpty)
            XCTAssertEqual(rows(bar, "host.test").kinds, [1])
            XCTAssertEqual(submit(bar, kind: 2), "https://docs.test/?q=host.test")
            XCTAssertEqual(removeDesktopSearchProvider(handle, profile.id.uuidString, docs.id.uuidString, nil), 0)
            XCTAssertNil(submit(bar, kind: 0))
            XCTAssertEqual(rows(bar).kinds, [1])
            let name = commandBarProviderName(bar)
            defer { disposeString(name) }
            XCTAssertNil(name)
            XCTAssertEqual(submit(bar, kind: 2), "https://host.test")
        }
    }

    func testSuggestionConsentRequiresLiveProjectionAndMatchingQueryAndOwner() throws {
        try withWorkspace { handle, _, file in
            let id = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).profiles[0].id.uuidString
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            func project(_ consent: Int32, epoch: UInt64) {
                "coffee".withCString { text in
                    "https://search.test/base".withCString { url in
                        XCTAssertEqual(setDesktopNativeSearch(bar, id, text, [text], [url], 1, 1, consent, epoch), 1)
                    }
                }
            }
            func begin() -> String? {
                var profile: UnsafeMutablePointer<CChar>?
                var query: UnsafeMutablePointer<CChar>?
                let token = beginDesktopSuggestions(bar, &profile, &query)
                defer {
                    disposeString(profile)
                    disposeString(query)
                    disposeString(token)
                }
                return token.map { String(cString: $0) }
            }
            func finish(_ token: String) -> Int32 {
                let data = Array(#"["coffee",["coffee beans"]]"#.utf8)
                return finishDesktopSuggestions(bar, token, id, "https://search.test/", data, UInt(data.count), 1)
            }
            _ = rows(bar, "coffee")
            XCTAssertEqual(setDesktopNativeSearch(bar, id, "coffee", nil, nil, 0, 0, 1, 1), 1)
            XCTAssertNil(begin())
            project(1, epoch: 1)
            let first = try XCTUnwrap(begin())
            _ = rows(bar, "coffee beans")
            XCTAssertNil(begin())
            _ = rows(bar, "coffee")
            project(1, epoch: 1)
            XCTAssertEqual(finish(first), 0)
            let second = try XCTUnwrap(begin())
            project(0, epoch: 2)
            XCTAssertNil(begin())
            XCTAssertEqual(finish(second), 0)
            project(1, epoch: 3)
            let third = try XCTUnwrap(begin())
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            try owner.mutate { workspace in
                let profile = AvenProfile(name: "Second")
                workspace.profiles.append(profile)
                let space = AvenSpace(name: "Other", profileID: profile.id)
                workspace.spaces.append(space)
                workspace.selectedSpaceID = space.id
            }
            XCTAssertEqual(finish(third), 0)
            XCTAssertNil(begin())
            XCTAssertTrue(rows(bar).kinds.isEmpty)
        }
    }

    func testLateHistoryPreservesFirstClosedTabAfterMovingBackToRowZero() throws {
        try withWorkspace { handle, mail, _ in
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            let first = AvenTab(url: try XCTUnwrap(URL(string: "https://first-closed.test/")))
            try owner.mutate { workspace in
                workspace.spaces[0].tabs.removeAll { $0.id == mail.id }
                let space = workspace.spaces[0]
                workspace.archivedTabs = [mail, first].map {
                    ArchivedTab(tab: $0, spaceID: space.id, profileID: space.profileID)
                }
            }
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            var profile: UnsafeMutablePointer<CChar>?
            var query: UnsafeMutablePointer<CChar>?
            let history = try XCTUnwrap(beginCommandBarHistory(bar, &profile, &query))
            defer {
                disposeString(history)
                disposeString(profile)
                disposeString(query)
            }
            XCTAssertEqual(rows(bar).kinds, [3, 3])
            moveCommandBarSelection(bar, 1)
            XCTAssertEqual(rows(bar).selected, [1])
            moveCommandBarSelection(bar, -1)
            XCTAssertEqual(rows(bar).selected, [0])
            let accepted = "https://distinct-history.test/".withCString {
                finishCommandBarHistory(bar, history, profile, [$0], nil, [1], 1)
            }
            XCTAssertEqual(accepted, 1)
            XCTAssertEqual(rows(bar).kinds, [4, 3, 3])
            XCTAssertEqual(rows(bar).selected, [1])
            XCTAssertEqual(completion(bar, preview: true), first.url.absoluteString)
            XCTAssertEqual(submit(bar, kind: 2), first.url.absoluteString)
        }
    }

    func testHistoryArrivingAfterSuggestionsPreservesSelectedSearch() throws {
        try withWorkspace { handle, _, file in
            let id = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).profiles[0].id.uuidString
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            _ = rows(bar, "coffee")
            func project(_ completed: Bool) -> Int32 {
                "coffee".withCString { first in
                    "coffee beans".withCString { other in
                        "https://search.test/base".withCString { base in
                            "https://search.test/selected".withCString { selected in
                                setDesktopNativeSearch(
                                    bar, id, first, [first, other], [base, selected], completed ? 2 : 1, 1, 1, 1)
                            }
                        }
                    }
                }
            }
            XCTAssertEqual(project(false), 1)
            var profile: UnsafeMutablePointer<CChar>?
            var query: UnsafeMutablePointer<CChar>?
            let history = try XCTUnwrap(beginCommandBarHistory(bar, &profile, &query))
            disposeString(profile)
            disposeString(query)
            let token = try XCTUnwrap(beginDesktopSuggestions(bar, &profile, &query))
            defer {
                disposeString(history)
                disposeString(token)
                disposeString(profile)
                disposeString(query)
            }
            let data = Array(#"["coffee",["coffee beans"]]"#.utf8)
            XCTAssertEqual(
                finishDesktopSuggestions(bar, token, profile, "https://search.test/", data, UInt(data.count), 1), 1)
            XCTAssertEqual(project(true), 1)
            XCTAssertEqual(rows(bar).kinds, [1, 5])
            moveCommandBarSelection(bar, 1)
            XCTAssertEqual(rows(bar).selected, [1])
            XCTAssertEqual(completion(bar, preview: true), "coffee beans")
            let accepted = "https://history.test/coffee".withCString {
                finishCommandBarHistory(bar, history, profile, [$0], nil, [1], 1)
            }
            XCTAssertEqual(accepted, 1)
            XCTAssertEqual(project(true), 1)
            XCTAssertEqual(rows(bar).kinds, [1, 4, 5])
            XCTAssertEqual(rows(bar).selected, [2])
            XCTAssertEqual(completion(bar, preview: true), "coffee beans")
            XCTAssertEqual(submit(bar, kind: 2), "https://search.test/selected")
            moveCommandBarSelection(bar, -1)
            XCTAssertEqual(completion(bar, preview: true), "https://history.test/coffee")
        }
    }

    private final class Destinations {
        var kinds = [Int32]()
        var labels = [String]()
        var details = [String]()
        var selected = [Int]()
    }

    private func destinations(_ bar: UnsafeMutableRawPointer, frequent: Bool = true) -> Destinations {
        let list = Destinations()
        let visit = frequent ? visitCommandBarWithFrequent : visitCommandBar
        visit(bar, Unmanaged.passUnretained(list).toOpaque()) {
            pointer, kind, _, title, detail, _, selected, _ in
            guard let pointer else { return }
            let sink = Unmanaged<Destinations>.fromOpaque(pointer).takeUnretainedValue()
            if selected != 0 { sink.selected.append(sink.kinds.count) }
            sink.kinds.append(kind)
            sink.labels.append(String(cString: title))
            sink.details.append(String(cString: detail))
        }
        return list
    }

    private func countedHistory(_ bar: UnsafeMutableRawPointer) throws {
        var profile: UnsafeMutablePointer<CChar>?
        var query: UnsafeMutablePointer<CChar>?
        let token = try XCTUnwrap(beginCommandBarHistory(bar, &profile, &query))
        defer {
            disposeString(token)
            disposeString(profile)
            disposeString(query)
        }
        let now = Date().timeIntervalSince1970
        let addresses: [String] = [
            "https://recent.test/path?secret=x#fragment", "https://old.test/path?utm_source=one",
            "https://old.test/path?utm_source=two", "https://user:password@secret.test/", "https://tie.test/",
            "https://four.test/", "https://five.test/", "https://six.test/",
        ]
        let inputs = addresses.map { $0.withCString { strdup($0) } }
        defer { for value in inputs { free(value) } }
        let urls = inputs.map { value -> UnsafePointer<CChar>? in value.map { UnsafePointer($0) } }
        let times = [now, now - 100 * 86400, now, now, now - 1, now, now, now]
        let visits: [Int32] = [7, 12, 1, 99, 7, 3, 2, 1]
        XCTAssertEqual(finishCountedCommandBarHistory(bar, token, profile, urls, urls, times, visits, 577), 0)
        XCTAssertEqual(finishCountedCommandBarHistory(bar, token, profile, urls, urls, times, nil, 8), 0)
        XCTAssertEqual(
            finishCountedCommandBarHistory(bar, token, UUID().uuidString, urls, urls, times, visits, 8), 0)
        XCTAssertEqual(finishCountedCommandBarHistory(bar, token, profile, urls, urls, times, visits, 8), 1)
        XCTAssertEqual(finishCountedCommandBarHistory(bar, token, profile, nil, nil, nil, nil, -1), 0)
    }

    func testCountedHistoryTilesKeepExplicitIndicesAndTypedRanking() throws {
        try withWorkspace { handle, _, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            XCTAssertEqual(enableDesktopNewDocumentCommand(bar), 1)
            try countedHistory(bar)
            let first = destinations(bar)
            XCTAssertEqual(first.kinds.suffix(5), [8, 8, 8, 8, 8])
            XCTAssertFalse(first.kinds.contains(4))
            let addresses = [
                "https://old.test/path", "https://recent.test/path", "https://tie.test/", "https://four.test/",
                "https://five.test/",
            ]
            XCTAssertEqual(Array(first.details.suffix(5)), addresses)
            XCTAssertEqual(Array(first.labels.suffix(5)), addresses)
            let index = try XCTUnwrap(first.kinds.firstIndex(of: 8))
            XCTAssertEqual(first.kinds[index - 1], 1)
            moveCommandBarSelection(bar, 100)
            XCTAssertEqual(destinations(bar).selected, [index - 1])
            var kind: Int32 = -1
            let value = submitCommandBar(bar, Int64(index), 0, &kind)
            defer { disposeString(value) }
            XCTAssertEqual(kind, 2)
            XCTAssertEqual(value.map { String(cString: $0) }, "https://old.test/path?utm_source=one")
            XCTAssertFalse(rows(bar).kinds.contains(8))
            _ = destinations(bar)
            setCommandBarQuery(bar, "test")
            XCTAssertNil(submitCommandBar(bar, Int64(index), 0, &kind))
            XCTAssertFalse(destinations(bar).kinds.contains(8))
            try countedHistory(bar)
            let typed = destinations(bar)
            XCTAssertFalse(typed.kinds.contains(8))
            let history = typed.details.indices.filter { typed.kinds[$0] == 4 }.map { typed.details[$0] }
            XCTAssertEqual(history, [addresses[1], addresses[2], addresses[3], addresses[0], addresses[4]])
        }
    }

    func testReadyNativeSearchKeepsTheDisplayedTileForOpenAndSplit() throws {
        try withWorkspace(onlyCurrent: true) { handle, _, file in
            let id = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).profiles[0].id.uuidString
            for split in [false, true] {
                let bar = try XCTUnwrap(split ? openSplitCommandBarInWindow(handle, nil) : openCommandBar(handle, 0))
                defer { closeCommandBar(bar) }
                func project() {
                    XCTAssertEqual(setDesktopNativeSearch(bar, id, "", nil, nil, 0, 1, 1, 7), 1)
                }
                project()
                try countedHistory(bar)
                let ordinary = destinations(bar, frequent: false)
                let shown = destinations(bar)
                let index = try XCTUnwrap(shown.kinds.firstIndex(of: 8))
                XCTAssertEqual(ordinary.details[index], "https://recent.test/path")
                XCTAssertEqual(shown.details[index], "https://old.test/path")
                project()
                if split {
                    let result = prepareDesktopSplitSubmission(bar, Int64(index), 0, nil) {
                        _, _, _, address, _, _, _, _, _ in
                        XCTAssertEqual(String(cString: address), "https://old.test/path?utm_source=one")
                    }
                    XCTAssertEqual(result, 1)
                } else {
                    var kind: Int32 = -1
                    let value = submitCommandBar(bar, Int64(index), 0, &kind)
                    defer { disposeString(value) }
                    XCTAssertEqual(value.map { String(cString: $0) }, "https://old.test/path?utm_source=one")
                    XCTAssertEqual(kind, 2)
                }
            }
        }
    }

    func testSplitWithOnlyTilesRequiresAnExplicitSelection() throws {
        try withWorkspace(onlyCurrent: true) { handle, _, _ in
            let bar = try XCTUnwrap(openSplitCommandBarInWindow(handle, nil))
            defer { closeCommandBar(bar) }
            try countedHistory(bar)
            let shown = destinations(bar)
            XCTAssertEqual(shown.kinds, [8, 8, 8, 8, 8])
            XCTAssertTrue(shown.selected.isEmpty)
            XCTAssertNil(submit(bar, kind: 0))
            let prepare: (Int64) -> Int32 = { index in
                prepareDesktopSplitSubmission(bar, index, 0, nil) { _, _, _, _, _, _, _, _, _ in }
            }
            XCTAssertEqual(prepare(-1), 0)
            XCTAssertEqual(prepare(0), 1)
            XCTAssertTrue(rows(bar).kinds.contains(4))
        }
    }

    func testFrequentPrivacyUnavailableProviderAndContextRetirement() throws {
        try withWorkspace { handle, _, _ in
            let bar = try XCTUnwrap(openCommandBar(handle, 0))
            defer { closeCommandBar(bar) }
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
            try countedHistory(bar)
            let index = try XCTUnwrap(destinations(bar).kinds.firstIndex(of: 8))
            owner.protectedAccessChanged()
            var kind: Int32 = -1
            XCTAssertNil(submitCommandBar(bar, Int64(index), 0, &kind))
            XCTAssertFalse(destinations(bar).kinds.contains(8))
            var profile: UnsafeMutablePointer<CChar>?
            var query: UnsafeMutablePointer<CChar>?
            for count: Int32 in [-1, 0] {
                let token = try XCTUnwrap(beginCommandBarHistory(bar, &profile, &query))
                defer {
                    disposeString(token)
                    disposeString(profile)
                    disposeString(query)
                }
                XCTAssertEqual(finishCountedCommandBarHistory(bar, token, profile, nil, nil, nil, nil, count), 1)
                XCTAssertEqual(commandBarHistoryUnavailable(bar), count < 0 ? 1 : 0)
                XCTAssertFalse(destinations(bar).kinds.contains(8))
            }
            _ = rows(bar, "docs")
            XCTAssertEqual(submit(bar, tab: true, kind: 1), "Docs")
            XCTAssertNil(beginCommandBarHistory(bar, &profile, &query))
            XCTAssertFalse(destinations(bar).kinds.contains(8))
            let window = try XCTUnwrap(openDesktopPrivateWindow(handle, nil, nil, nil))
            defer { closeDesktopPrivateWindow(window) }
            let privateBar = try XCTUnwrap(openPrivateWindowCommandBar(window, 0))
            defer { closeCommandBar(privateBar) }
            XCTAssertNil(beginCommandBarHistory(privateBar, &profile, &query))
            XCTAssertFalse(destinations(privateBar).kinds.contains(8))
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
            moveCommandBarSelection(privateBar, 1)
            XCTAssertEqual(completion(privateBar, preview: true), mail.url.absoluteString)
            XCTAssertEqual(submit(privateBar, kind: 3), other.uuidString)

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
