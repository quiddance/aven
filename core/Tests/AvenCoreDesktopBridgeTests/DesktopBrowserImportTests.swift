import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopBrowserImportTests: XCTestCase {
    private let chromium = """
        {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
          {"type":"folder","name":"Work","children":[
            {"type":"url","name":"Docs","url":"https://docs.test"},
            {"type":"url","name":"Same","url":"https://docs.test"},
            {"type":"url","name":"Invalid","url":"file:///bad"}]}]}}}
        """
    private func add(_ handle: inout UnsafeMutableRawPointer?, source: String, json: String) -> Int32 {
        Array(json.utf8).withUnsafeBufferPointer { data in
            desktopBrowserImportAdd(&handle, 0, source, data.baseAddress, Int32(data.count), nil, 0, nil, 0)
        }
    }

    private func withWorkspace(_ run: (DesktopWorkspace, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Workspace.json")
        try run(DesktopWorkspace(path: url.path), url)
    }

    func testArchiveDraftCannotApplyDuringSetupAndPersistsOnceAlongsideExistingArchive() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let summary: DesktopBrowserSpace = { _, _, _, _, _, _, _, _, _, _ in }
            let before = try Data(contentsOf: url)
            func parse(_ text: String) -> UnsafeMutableRawPointer? {
                Array(text.utf8).withUnsafeBufferPointer {
                    desktopBrowserImportArchive(1, $0.baseAddress, Int32($0.count))
                }
            }
            XCTAssertNil(parse("[Skipped](file:///tmp/example)"))
            XCTAssertNil(desktopBrowserImportArchive(9, nil, 1))
            let cancelled = try XCTUnwrap(parse("[Cancelled](https://cancelled.test/)"))
            XCTAssertEqual(desktopBrowserImportApply(workspace, cancelled, 0, nil, summary), 1)
            desktopBrowserImportClose(cancelled)
            XCTAssertEqual(try Data(contentsOf: url), before)
            var previous = [ArchivedTab]()
            for i in 1...2 {
                let draft = try XCTUnwrap(parse("[Page \(i)](https://page\(i).test/)"))
                defer { desktopBrowserImportClose(draft) }
                var splits: Int32 = -1, separate: Int32 = -1, archived: Int32 = -1, excess: Int32 = -1
                func layout() -> Int32 {
                    desktopBrowserImportLayout(draft, &splits, &separate, &archived, &excess)
                }
                XCTAssertEqual(layout(), 0)
                XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, summary), 0)
                XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, summary), 1)
                XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, summary), 1)
                XCTAssertEqual(layout(), 1)
                XCTAssertEqual([splits, separate, archived, excess], [0, 0, 1, 0])
                XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 1)
                XCTAssertEqual(layout(), 0)
                XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 0)
                let snapshot = try XCTUnwrap(owner.snapshot)
                let archive = try XCTUnwrap(snapshot.archivedTabs)
                XCTAssertEqual(Array(archive.dropLast()), previous)
                previous = archive
            }
            let copy = url.deletingLastPathComponent().appendingPathComponent("Reopened.json")
            try FileManager.default.copyItem(at: url, to: copy)
            let saved = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
            let archives = try XCTUnwrap(saved.archivedTabs)
            XCTAssertEqual(archives.map(\.tab.title), ["Page 1", "Page 2"])
            XCTAssertEqual(archives.map(\.spaceID), saved.spaces.suffix(2).map(\.id))
            XCTAssertEqual(archives.map(\.profileID), saved.profiles.suffix(2).map(\.id))
            XCTAssertTrue(saved.spaces.suffix(2).allSatisfy { $0.tabs.isEmpty })
            XCTAssertEqual(saved.profiles.suffix(2).map(\.name), ["Arc archive", "Arc archive (2)"])
        }
    }

    func testZenSplitCountsFollowSpaceSelectionAndPersistWithRemappedIDs() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let json = """
                {"spaces":[{"uuid":"a"},{"uuid":"b"}],
                 "folders":[{"id":"x","splitViewGroup":true,"workspaceId":"a"},
                            {"id":"y","splitViewGroup":true,"workspaceId":"b"}],
                 "tabs":[{"zenWorkspace":"a","groupId":"x","entries":[{"url":"https://first.test"}]},
                         {"zenWorkspace":"a","groupId":"x","entries":[{"url":"https://second.test"}]},
                         {"zenWorkspace":"b","groupId":"y","entries":[{"url":"https://other.test"}]}]}
                """
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            let added = Array(json.utf8).withUnsafeBufferPointer {
                desktopBrowserImportAdd(&draft, 2, "Zen", $0.baseAddress, Int32($0.count), nil, 0, nil, 0)
            }
            XCTAssertEqual(added, 1)
            let summary: DesktopBrowserSpace = { _, _, _, _, _, _, _, _, _, _ in }
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, summary), 1)
            var splits: Int32 = -1, separate: Int32 = -1, archived: Int32 = -1, excess: Int32 = -1
            XCTAssertEqual(desktopBrowserImportLayout(draft, &splits, &separate, &archived, &excess), 1)
            XCTAssertEqual([splits, separate, archived, excess], [1, 1, 0, 0])
            XCTAssertEqual(desktopBrowserImportSpaces(draft, 2, 0, nil, { _, _, _ in }, summary), 1)
            XCTAssertEqual(desktopBrowserImportLayout(draft, &splits, &separate, &archived, &excess), 1)
            XCTAssertEqual([splits, separate], [1, 0])
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 1)
            let copy = url.deletingLastPathComponent().appendingPathComponent("Reopened.json")
            try FileManager.default.copyItem(at: url, to: copy)
            let saved = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
            let space = try XCTUnwrap(saved.spaces.last)
            XCTAssertEqual(space.splits.first?.tabIDs, space.tabs.map(\.id))
            XCTAssertEqual(space.splits.first?.anchor, space.tabs.first?.id)
            XCTAssertEqual(space.tabs.map(\.url.host), ["first.test", "second.test"])
        }
    }

    func testSpaceSelectionSurvivesBackAndSavesOnlyTheReviewedOccurrenceOnce() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot)
            let before = try Data(contentsOf: url)
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            let text = "# Same\n## Tabs\n- https://first.test/\n# Same\n## Tabs\n- https://second.test/"
            let added = Array(text.utf8).withUnsafeBufferPointer {
                desktopBrowserImportAdd(&draft, 4, "Export", $0.baseAddress, Int32($0.count), nil, 0, nil, 0)
            }
            XCTAssertEqual(added, 1)
            var rows = [Int32]()
            let summary: DesktopBrowserSpace = { sink, _, _, _, pins, tabs, _, profiles, _, _ in
                sink?.assumingMemoryBound(to: [Int32].self).pointee += [pins, tabs, profiles]
            }
            func edit(_ position: Int32, _ checked: Int32) -> Int32 {
                rows = []
                return withUnsafeMutablePointer(to: &rows) {
                    desktopBrowserImportSpaces(
                        draft, position, checked, $0,
                        { sink, _, flag in sink?.assumingMemoryBound(to: [Int32].self).pointee.append(flag) }, summary)
                }
            }
            XCTAssertEqual(edit(0, 0), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, summary), 1)
            XCTAssertEqual(edit(3, 0), 0)
            XCTAssertEqual(edit(-1, 2), 0)
            XCTAssertEqual(edit(-1, 0), 1)
            XCTAssertEqual(rows, [0, 0])
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 0)
            XCTAssertEqual(edit(2, 1), 1)
            XCTAssertEqual(rows, [0, 1, 0, 1, 1])
            var pins: Int32 = 0
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 1, 1, &pins, nil, nil, nil), 1)
            XCTAssertEqual(edit(-1, 1), 1)
            XCTAssertEqual(rows, [1, 1, 0, 1, 2, 1, 0, 2])
            XCTAssertEqual(edit(2, 0), 1)
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 0, 0, &pins, nil, nil, nil), 1)
            XCTAssertEqual(pins, 0)
            rows = []
            let profile: DesktopDiaProfile = { _, _, _, _ in }
            XCTAssertEqual(desktopBrowserImportDiaProfiles(draft, 2, 0, nil, profile, summary), 0)
            let status = withUnsafeMutablePointer(to: &rows) {
                desktopBrowserImportDiaProfiles(draft, 1, 0, $0, profile, summary)
            }
            XCTAssertEqual(status, 1)
            XCTAssertEqual(rows, [0, 1, 2, 1, 0, 2])
            XCTAssertEqual(edit(-1, 1), 1)
            XCTAssertEqual(edit(1, 0), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, summary), 1)
            XCTAssertEqual(edit(0, 0), 1)
            XCTAssertEqual(rows, [0, 1, 1, 0, 1])
            XCTAssertEqual(try Data(contentsOf: url), before)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 1)
            XCTAssertEqual(edit(-1, 1), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 0)
            let copy = url.deletingLastPathComponent().appendingPathComponent("Reopened.json")
            try FileManager.default.copyItem(at: url, to: copy)
            let saved = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
            XCTAssertEqual(saved.spaces.count, original.spaces.count + 1)
            XCTAssertEqual(saved.profiles.count, original.profiles.count + 1)
            XCTAssertEqual(saved.spaces.last?.profileID, saved.profiles.last?.id)
            XCTAssertEqual(saved.spaces.last?.tabs.first?.pinnedURL?.absoluteString, "https://second.test/")
        }
    }

    func testDiaProfileOwnershipIsExplicitBoundToOneScanAndPreservesPins() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot)
            let before = try Data(contentsOf: url)
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            let text = "# Studio\n## Tabs\n- https://studio.test/\n# Personal\n## Tabs\n- https://personal.test/"
            let state = """
                {"profile":{"info_cache":{"Default":{"name":"Work"},"Profile 2":{"name":"Work"},
                "Profile 3":{"name":"Unselected"}}}}
                """
            func scan() -> Int32 {
                Array(text.utf8).withUnsafeBufferPointer {
                    desktopBrowserImportAdd(&draft, 4, "Export", $0.baseAddress, Int32($0.count), nil, 0, nil, 0)
                }
            }
            func sources(_ second: String?) -> Int32 {
                "Default".withCString { first in
                    (second ?? "").withCString { other in
                        let names: [UnsafePointer<CChar>?] = second == nil ? [first] : [first, other]
                        return Array(state.utf8).withUnsafeBufferPointer {
                            desktopBrowserImportDiaSources(
                                draft, names, Int32(names.count), $0.baseAddress, Int32($0.count))
                        }
                    }
                }
            }
            struct Rows {
                var names = [String]()
                var choices = [Int32]()
                var profiles = [String]()
            }
            var rows = Rows()
            let visit: DesktopDiaProfile = { out, _, option, name in
                guard let out = out?.assumingMemoryBound(to: Rows.self) else { return }
                if let name {
                    out.pointee.names.append(String(cString: name))
                } else {
                    out.pointee.choices.append(option)
                }
            }
            let summary: DesktopBrowserSpace = { out, _, profile, _, _, _, _, _, _, _ in
                out?.assumingMemoryBound(to: Rows.self).pointee.profiles.append(String(cString: profile))
            }
            func choose(_ space: Int32, _ option: Int32 = 0) -> Int32 {
                rows = Rows()
                return withUnsafeMutablePointer(to: &rows) {
                    desktopBrowserImportDiaProfiles(draft, space, option, $0, visit, summary)
                }
            }
            XCTAssertEqual(scan(), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, summary), 1)
            XCTAssertEqual(choose(0), 1)
            XCTAssertTrue(rows.names.isEmpty)
            XCTAssertEqual(choose(1, 1), 0)
            XCTAssertEqual(sources(nil), 0)
            desktopBrowserImportClose(draft)
            draft = nil
            XCTAssertEqual(scan(), 1)
            XCTAssertEqual(sources("Guest Profile"), 0)
            XCTAssertEqual(sources("DEFAULT"), 0)
            XCTAssertEqual(sources(nil), 1)
            XCTAssertEqual(sources("Profile 2"), 0)
            XCTAssertEqual(scan(), 0)
            XCTAssertEqual(choose(0), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, summary), 1)
            XCTAssertEqual(choose(0), 1)
            XCTAssertEqual(rows.names, ["Dia — Work"])
            XCTAssertEqual(rows.choices, [0, 0])
            XCTAssertEqual(rows.profiles, ["Dia — Studio", "Dia — Personal"])
            XCTAssertEqual(choose(1, 2), 0)
            XCTAssertEqual(choose(1, 1), 1)
            XCTAssertEqual(rows.profiles, ["Dia — Work", "Dia — Personal"])
            XCTAssertEqual(try Data(contentsOf: url), before)
            desktopBrowserImportClose(draft)
            draft = nil

            XCTAssertEqual(scan(), 1)
            XCTAssertEqual(sources("Profile 2"), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, summary), 1)
            XCTAssertEqual(choose(0), 1)
            XCTAssertEqual(rows.choices, [0, 0])
            XCTAssertEqual(rows.names, ["Default · Dia — Work", "Profile 2 · Dia — Work"])
            var pins: Int32 = 0
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 1, 1, &pins, nil, nil, nil), 2)
            XCTAssertEqual(choose(1, 2), 1)
            XCTAssertEqual(choose(2, 2), 1)
            XCTAssertEqual(choose(-1), 1)
            XCTAssertEqual(rows.choices, [0, 0])
            XCTAssertEqual(choose(1, 1), 1)
            XCTAssertEqual(choose(2, 1), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, summary), 1)
            XCTAssertEqual(choose(0), 1)
            XCTAssertEqual(rows.choices, [1, 1])
            XCTAssertEqual(rows.profiles, ["Default · Dia — Work", "Default · Dia — Work"])
            XCTAssertEqual(try Data(contentsOf: url), before)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 1)
            XCTAssertEqual(choose(0), 0)
            let copy = url.deletingLastPathComponent().appendingPathComponent("Reopened.json")
            try FileManager.default.copyItem(at: url, to: copy)
            let saved = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
            XCTAssertEqual(saved.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(Array(saved.spaces.prefix(original.spaces.count)), original.spaces)
            XCTAssertEqual(saved.profiles.count, original.profiles.count + 1)
            let profile = try XCTUnwrap(saved.profiles.last)
            XCTAssertEqual(profile.name, "Default · Dia — Work")
            XCTAssertEqual(saved.spaces.suffix(2).map(\.profileID), [profile.id, profile.id])
            XCTAssertEqual(saved.spaces.suffix(2).map { $0.tabs.first?.pinned }, [true, false])
        }
    }

    func testZeroPinReviewPreservesAnEarlierDraftAndOmitsUnusedDestinations() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: url)
            var batch: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(batch) }
            let empty = #"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[]}}}"#
            let unsupported = chromium.replacingOccurrences(of: "https://docs.test", with: "file:///unsupported")
            XCTAssertEqual(add(&batch, source: "Brave", json: empty), 3)
            XCTAssertEqual(add(&batch, source: "Broken", json: #"{"roots":{}}"#), 0)
            XCTAssertNil(batch)
            XCTAssertEqual(add(&batch, source: "Use", json: chromium), 1)
            let accepted = batch
            XCTAssertEqual(add(&batch, source: "Empty", json: empty), 3)
            XCTAssertEqual(add(&batch, source: "Skipped", json: unsupported), 6)
            XCTAssertEqual(batch, accepted)
            XCTAssertEqual(
                desktopBrowserImportApply(workspace, batch, 0, nil) {
                    _, _, profile, _, pins, _, _, count, duplicates, skipped in
                    XCTAssertEqual(String(cString: profile), "Use")
                    XCTAssertEqual([pins, count, duplicates, skipped], [1, 1, 1, 1])
                }, 1)
            XCTAssertEqual(try Data(contentsOf: url), before)
            XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 1, nil, nil), 1)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url))
            XCTAssertEqual(saved.profiles.dropFirst().map(\.name), ["Use"])
            XCTAssertEqual(saved.spaces.dropFirst().map(\.name), ["Use"])
        }
    }

    func testListingSourceStatusDistinguishesEnabledDisabledAndUnknown() throws {
        let cases: [([String: Any], Int32)] = [
            (["disable_reasons": []], 1), (["disable_reasons": 0], 1), (["state": 1], 1),
            (["disable_reasons": [1, 8]], 0), (["disable_reasons": 8], 0), (["state": 0], 0),
            (["state": 0, "disable_reasons": []], 0), (["state": 1, "disable_reasons": [1]], 0),
            ([:], -1), (["state": 2], -1), (["state": false], -1), (["state": true], -1),
            (["disable_reasons": true], -1), (["disable_reasons": false], -1),
            (["disable_reasons": 0.5], -1), (["disable_reasons": UInt64.max], -1),
            (["disable_reasons": -1], -1), (["disable_reasons": [0]], -1),
            (["disable_reasons": [true]], -1), (["disable_reasons": ["1"]], -1),
            (["disable_reasons": "0", "state": 1], -1), (["disable_reasons": [], "state": NSNull()], -1),
        ]
        let id = String(repeating: "a", count: 32)
        for (fields, expected) in cases {
            var batch: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(batch) }
            XCTAssertEqual(add(&batch, source: "Browser", json: chromium), 1)
            var item = fields
            item["manifest"] = ["name": "Fixture"]
            let data = try JSONSerialization.data(withJSONObject: ["extensions": ["settings": [id: item]]])
            var status: Int32 = -2
            let result = data.withUnsafeBytes { bytes in
                desktopBrowserExtensionListings(
                    batch, bytes.bindMemory(to: UInt8.self).baseAddress, Int32(bytes.count), nil, 0, &status
                ) { sink, _, _, _, enabled, _ in
                    sink?.assumingMemoryBound(to: Int32.self).pointee = enabled
                }
            }
            XCTAssertEqual(result, 1)
            XCTAssertEqual(status, expected, "\(fields)")
        }
    }

    func testListingChoicesRemainDetachedThroughReviewAndCommitOnlyOnce() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: url)
            var batch: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(batch) }
            let id = String(repeating: "a", count: 32)
            let ordinary = """
                {"extensions":{"settings":{"\(id)":{"manifest":{"name":"Old"},"location":1,"state":1}}}}
                """
            let overrides = """
                {"extensions":{"settings":{"\(id)":{"manifest":{"name":"Fixture"},"location":1,
                "from_webstore":true,"state":0,"unrelated":"not-for-display"}}}}
                """
            func read(_ input: String) -> Int32 {
                Array(ordinary.utf8).withUnsafeBufferPointer { first in
                    Array(input.utf8).withUnsafeBufferPointer { second in
                        desktopBrowserExtensionListings(
                            batch, first.baseAddress, Int32(first.count), second.baseAddress, Int32(second.count), nil
                        ) { _, index, _, name, enabled, eligible in
                            XCTAssertEqual([index, enabled, eligible], [0, 0, 1])
                            XCTAssertEqual(String(cString: name), "Fixture")
                        }
                    }
                }
            }
            let summary: DesktopBrowserSpace = { result, _, _, _, _, tabs, _, _, _, _ in
                result?.assumingMemoryBound(to: Int32.self).pointee = tabs
            }
            var tabs: Int32 = -1
            func choose(_ positions: [Int32]) -> Int32 {
                positions.withUnsafeBufferPointer {
                    desktopBrowserExtensionChoices(batch, $0.baseAddress, Int32($0.count), &tabs, summary)
                }
            }
            XCTAssertEqual(add(&batch, source: "Browser", json: chromium), 1)
            XCTAssertEqual(read("{"), 0)
            XCTAssertEqual(read(overrides), 1)
            XCTAssertEqual(choose([0]), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 0, &tabs, summary), 1)
            XCTAssertEqual(tabs, 0)
            XCTAssertEqual(read(overrides), 0)
            XCTAssertEqual(choose([0]), 1)
            XCTAssertEqual(tabs, 1)
            XCTAssertEqual(choose([]), 1)
            XCTAssertEqual(tabs, 0)
            XCTAssertEqual(choose([0]), 1)
            XCTAssertEqual(choose([1]), 0)
            XCTAssertEqual(try Data(contentsOf: url), before)
            XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 1, nil, nil), 1)
            XCTAssertEqual(choose([]), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 1, nil, nil), 0)
            let data = try Data(contentsOf: url)
            let saved = try JSONDecoder().decode(Workspace.self, from: data)
            XCTAssertEqual(saved.spaces.last?.tabs.count, 2)
            XCTAssertEqual(
                saved.spaces.last?.tabs.last?.url.absoluteString, "https://chromewebstore.google.com/detail/\(id)")
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("not-for-display"))
        }
    }

    func testBookmarkCountsDescribeOnlyTheLastAcceptedProfileBeforeReview() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: url)
            var batch: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(batch) }
            let check: DesktopBookmarkSummary = { _, pins, folders, duplicates, unsupported in
                XCTAssertEqual([pins, folders, duplicates, unsupported], [1, 2, 1, 1])
            }
            XCTAssertEqual(desktopBrowserBookmarkSummary(batch, nil, check), 0)
            XCTAssertEqual(add(&batch, source: "First", json: chromium), 1)
            XCTAssertEqual(desktopBrowserBookmarkSummary(batch, nil, check), 1)
            XCTAssertEqual(desktopBrowserImportAdd(&batch, 6, "History", nil, 0, nil, 0, nil, 0), 1)
            XCTAssertEqual(desktopBrowserBookmarkSummary(batch, nil, check), 0)
            XCTAssertEqual(add(&batch, source: "Next", json: chromium), 1)
            XCTAssertEqual(desktopBrowserBookmarkSummary(batch, nil, check), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, batch, 0, nil) { _, _, _, _, _, _, _, _, _, _ in }, 1)
            XCTAssertEqual(desktopBrowserBookmarkSummary(batch, nil, check), 0)
            XCTAssertEqual(try Data(contentsOf: url), before)
        }
    }

    func testDiaUnsupportedInputAndRetryWithReservedGroupsAndDuplicateTabs() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot)
            let before = try Data(contentsOf: url)
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            func scan(_ text: String) -> Int32 {
                Array(text.utf8).withUnsafeBufferPointer {
                    desktopBrowserImportAdd(&draft, 4, "Dia.md", $0.baseAddress, Int32($0.count), nil, 0, nil, 0)
                }
            }
            XCTAssertEqual(scan("# Notes\n## Tabs\n- task"), 0)
            XCTAssertNil(draft)
            XCTAssertEqual(try Data(contentsOf: url), before)
            let text = """
                # Home
                ## Tabs
                - https://example.test/page
                - https://example.test/page
                ### Pull Requests
                - https://example.test/excluded
                # Work
                ## Favorites
                - https://example.test/work
                """
            XCTAssertEqual(scan(text), 1)
            let preview: DesktopBrowserSpace = { _, _, _, _, _, _, _, profiles, duplicates, skipped in
                XCTAssertEqual([profiles, duplicates, skipped], [2, 0, 2])
            }
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, preview), 1)
            var selected: Int32 = 0
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 2, 1, &selected, nil, nil, nil), 2)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, preview), 1)
            XCTAssertEqual(try Data(contentsOf: url), before)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 1)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url))
            XCTAssertEqual(saved.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(Array(saved.spaces.prefix(original.spaces.count)), original.spaces)
            let spaces = Array(saved.spaces.suffix(2))
            XCTAssertNotEqual(spaces[0].profileID, spaces[1].profileID)
            XCTAssertEqual(spaces[0].tabs.map(\.pinned), [false, true])
            XCTAssertEqual(spaces[0].tabs.map(\.url.path), ["/page", "/page"])
            XCTAssertEqual(spaces[1].tabs.first?.isEssential, true)
        }
    }

    func testReviewBindsWorkspaceAndFreezesAcceptedProfilesUntilSingleCommit() throws {
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot)
            let before = try Data(contentsOf: url)
            var handle: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(handle) }
            XCTAssertEqual(desktopBrowserImportSetup(workspace), 1)
            XCTAssertEqual(add(&handle, source: "Brave — Default", json: chromium), 1)
            XCTAssertEqual(add(&handle, source: "Brave — Profile 1", json: "{"), 0)
            XCTAssertEqual(add(&handle, source: "Brave — Profile 2", json: chromium), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, handle, 1, nil, nil), 0)
            var reviewed = [String]()
            let result = withUnsafeMutablePointer(to: &reviewed) { rows in
                desktopBrowserImportApply(workspace, handle, 0, rows) {
                    sink, title, profile, essentials, pins, tabs, folders, profiles, duplicates, skipped in
                    XCTAssertEqual(String(cString: title), String(cString: profile))
                    XCTAssertEqual(
                        [essentials, pins, tabs, folders, profiles, duplicates, skipped], [0, 1, 0, 2, 2, 2, 2])
                    sink?.assumingMemoryBound(to: [String].self).pointee.append(String(cString: title))
                }
            }
            XCTAssertEqual(result, 1)
            XCTAssertEqual(reviewed, ["Brave — Default", "Brave — Profile 2"])
            XCTAssertEqual(add(&handle, source: "More", json: chromium), 0)
            XCTAssertEqual(try Data(contentsOf: url), before)
            try withWorkspace { other, _ in
                XCTAssertEqual(
                    desktopBrowserImportApply(Unmanaged.passUnretained(other).toOpaque(), handle, 1, nil, nil), 0)
            }
            XCTAssertEqual(desktopBrowserImportApply(workspace, handle, 1, nil, nil), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, handle, 1, nil, nil), 0)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: url))
            XCTAssertEqual(saved.spaces.first, original.spaces.first)
            XCTAssertEqual(saved.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(saved.spaces.dropFirst().map(\.profileID), saved.profiles.dropFirst().map(\.id))
            XCTAssertEqual(saved.spaces.last?.folders.map(\.name), ["Bar", "Work"])
            XCTAssertEqual(saved.spaces.last?.tabs.count, 1)
            let fresh = try XCTUnwrap(saved.profiles.last?.id.uuidString)
            XCTAssertEqual(desktopBrowserImportHistory(workspace, handle, saved.profiles[0].id.uuidString), 0)
            XCTAssertEqual(desktopBrowserImportHistory(workspace, handle, fresh), 1)
            XCTAssertEqual(desktopBrowserImportHistory(workspace, handle, fresh), 0)
        }
    }

    func testRepeatedProfileIsNumberedAtReviewAndNewConflictPreventsSave() throws {
        try withWorkspace { owner, _ in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot?.profiles.first?.name)
            for attempt in 2...3 {
                var handle: UnsafeMutableRawPointer?
                defer { desktopBrowserImportClose(handle) }
                XCTAssertEqual(add(&handle, source: original, json: chromium), 1)
                var name = ""
                let result = withUnsafeMutablePointer(to: &name) { sink in
                    desktopBrowserImportApply(workspace, handle, 0, sink) { sink, space, profile, _, _, _, _, _, _, _ in
                        XCTAssertEqual(String(cString: space), String(cString: profile))
                        sink?.assumingMemoryBound(to: String.self).pointee = String(cString: profile)
                    }
                }
                XCTAssertEqual(result, 1)
                XCTAssertEqual(name, "\(original) (\(attempt))")
                if attempt == 3 {
                    try owner.mutate { $0.profiles[0].name = name.uppercased() }
                }
                XCTAssertEqual(desktopBrowserImportApply(workspace, handle, 1, nil, nil), attempt == 2 ? 1 : 0)
                XCTAssertEqual(owner.snapshot?.profiles.count, 2)
                XCTAssertEqual(owner.snapshot?.profiles.last?.name, "\(original) (2)")
            }
        }
    }

    func testExistingWorkspaceWithPendingSetupStillOffersImport() throws {
        try withWorkspace { owner, url in
            try owner.mutate { $0.onboardingPending = true }
            let pending = url.deletingLastPathComponent().appendingPathComponent("Pending.json")
            try FileManager.default.copyItem(at: url, to: pending)
            let opened = try DesktopWorkspace(path: pending.path)
            try withExtendedLifetime(opened) {
                XCTAssertFalse(opened.file.created)
                XCTAssertEqual(desktopBrowserImportSetup(Unmanaged.passUnretained(opened).toOpaque()), 1)
                XCTAssertEqual(try Data(contentsOf: pending), try Data(contentsOf: url))
            }
        }
    }

    func testCancellationAndExistingWorkspaceDoNotStartSetup() throws {
        try withWorkspace { owner, url in
            try owner.mutate { $0.finishOnboarding() }
            let existing = url.deletingLastPathComponent().appendingPathComponent("Existing.json")
            try FileManager.default.copyItem(at: url, to: existing)
            let opened = try DesktopWorkspace(path: existing.path)
            let workspace = Unmanaged.passUnretained(opened).toOpaque()
            XCTAssertEqual(desktopBrowserImportSetup(workspace), 0)
            var handle: UnsafeMutableRawPointer?
            XCTAssertEqual(add(&handle, source: "Work", json: chromium), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, handle, 0, nil) { _, _, _, _, _, _, _, _, _, _ in }, 1)
            desktopBrowserImportClose(handle)
            XCTAssertEqual(owner.snapshot, opened.snapshot)
            XCTAssertEqual(try Data(contentsOf: existing), try Data(contentsOf: url))
        }
    }

    func testZenCapacityRejectionDoesNotRequestAnOlderSession() throws {
        var handle: UnsafeMutableRawPointer?
        defer { desktopBrowserImportClose(handle) }
        func addSession(_ json: String) -> Int32 {
            Array(json.utf8).withUnsafeBufferPointer { data in
                desktopBrowserImportAdd(&handle, 2, "Zen", data.baseAddress, Int32(data.count), nil, 0, nil, 0)
            }
        }
        func session(_ count: Int) -> String {
            let tab = #"{"zenWorkspace":"one","entries":[{"url":"https://entry.test"}]}"#
            let tabs = Array(repeating: tab, count: count).joined(separator: ",")
            return #"{"spaces":[{"uuid":"one"}],"tabs":[\#(tabs)]}"#
        }
        // Only status 2 asks the adapter to try clean.jsonlz4.
        XCTAssertEqual(addSession("{"), 2)
        XCTAssertEqual(addSession(session(20_001)), -1)
        XCTAssertNil(handle)
        XCTAssertEqual(addSession(session(19_999)), 1)
        XCTAssertEqual(addSession(session(2)), -1)
        try withWorkspace { owner, _ in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let result = desktopBrowserImportApply(workspace, handle, 0, nil) {
                _, _, _, _, _, tabs, _, profiles, _, _ in
                XCTAssertEqual(tabs, 19_999)
                XCTAssertEqual(profiles, 1)
            }
            XCTAssertEqual(result, 1)
        }
    }

    func testCandidateRulesRespectExplicitScope() {
        XCTAssertEqual(desktopBrowserCandidate("dEFault", 1), 1)
        XCTAssertEqual(desktopBrowserCandidate("profile 12", 1), 1)
        XCTAssertEqual(desktopBrowserCandidate("Guest Profile", 2), 0)
        XCTAssertEqual(desktopBrowserCandidate("system profile", 2), 0)
        XCTAssertEqual(desktopBrowserCandidate("Ordinary folder", 2), 1)
        XCTAssertEqual(desktopBrowserCandidate("Work", 1), 0)
        XCTAssertEqual(desktopBrowserCandidate("Work", 0), 1)
        for name in ["Guest Profile", "SYSTEM profile", "Network", "..", "Profiles/other"] {
            XCTAssertEqual(desktopBrowserCandidate(name, 0), 0)
        }
    }

    func testDiaPinsStayWithTheReviewedOccurrenceAndPersistAcrossRestart() throws {
        let text = """
            # Home
            ## Favorites
            - https://favorite.test/
            ## Tabs
            - https://repeat.test/path?query=secret#fragment
            - https://repeat.test/path?query=secret#fragment
            - file:///unsupported
            ### Research
            - https://group.test/
            #### Notes
            - https://nested.test/
            # Work
            ## Tabs

            """ + String(repeating: "- https://other.test/\n", count: 9)
        try withWorkspace { owner, url in
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot)
            let before = try Data(contentsOf: url)
            var draft: UnsafeMutableRawPointer?
            func scan(_ source: String) -> Int32 {
                Array(source.utf8).withUnsafeBufferPointer {
                    desktopBrowserImportAdd(&draft, 4, "Export", $0.baseAddress, Int32($0.count), nil, 0, nil, 0)
                }
            }
            defer { desktopBrowserImportClose(draft) }
            var selected: Int32 = -1
            let preview: DesktopBrowserSpace = { _, _, _, _, _, _, _, _, _, _ in }
            XCTAssertEqual(scan("not an export"), 0)
            XCTAssertNil(draft)
            XCTAssertEqual(scan(text), 1)
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 1, 1, &selected, nil, nil, nil), -1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, preview), 1)
            var rows = [String]()
            let visit: DesktopDiaPin = { sink, position, address, space, checked in
                sink?.assumingMemoryBound(to: [String].self).pointee.append(
                    "\(position) \(String(cString: address)) \(String(cString: space)) \(checked)")
            }
            func page(_ offset: Int32) -> Int32 {
                rows.removeAll()
                return withUnsafeMutablePointer(to: &rows) {
                    desktopBrowserImportDiaPins(draft, offset, 0, 0, &selected, $0, visit, nil)
                }
            }
            XCTAssertEqual(page(0), 11)
            XCTAssertEqual(rows.count, 10)
            XCTAssertEqual(rows[1], "2 https://repeat.test/path Home 0")
            XCTAssertEqual(selected, 0)
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 12, 1, &selected, nil, nil, nil), -1)
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 0, 2, 1, &selected, nil, nil, nil), 11)
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 10, 11, 1, &selected, nil, nil, nil), 11)
            XCTAssertEqual(page(10), 11)
            XCTAssertEqual(rows, ["11 https://other.test/ Work 1"])
            XCTAssertEqual(selected, 2)
            XCTAssertEqual(desktopBrowserImportDiaPins(draft, 10, 11, 0, &selected, nil, nil, nil), 11)
            XCTAssertEqual(selected, 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, preview), 1)
            XCTAssertEqual(page(0), 11)
            XCTAssertEqual(rows[0], "1 https://repeat.test/path Home 0")
            XCTAssertEqual(rows[1], "2 https://repeat.test/path Home 1")
            try withWorkspace { other, _ in
                let foreign = Unmanaged.passUnretained(other).toOpaque()
                XCTAssertEqual(desktopBrowserImportApply(foreign, draft, 2, nil, preview), 0)
                XCTAssertEqual(desktopBrowserImportApply(foreign, draft, 3, nil, nil), 0)
            }
            XCTAssertEqual(try Data(contentsOf: url), before)
            desktopBrowserImportClose(draft)
            draft = nil
            XCTAssertEqual(scan(text), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, preview), 1)
            XCTAssertEqual(page(0), 11)
            XCTAssertEqual(selected, 0)
            XCTAssertEqual(try Data(contentsOf: url), before)
            var counts = [[Int32]]()
            withUnsafeMutablePointer(to: &counts) { sink in
                let result = desktopBrowserImportDiaPins(draft, 0, 2, 1, &selected, sink, nil) {
                    context, _, _, essentials, pins, tabs, folders, profiles, _, skipped in
                    context?.assumingMemoryBound(to: [[Int32]].self).pointee.append(
                        [essentials, pins, tabs, folders, profiles, skipped])
                }
                XCTAssertEqual(result, 11)
            }
            XCTAssertEqual(counts, [[1, 3, 1, 2, 2, 1], [0, 0, 9, 0, 2, 1]])
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 0)
            XCTAssertEqual(page(0), -1)
            let copy = url.deletingLastPathComponent().appendingPathComponent("Reopened.json")
            try FileManager.default.copyItem(at: url, to: copy)
            let saved = try XCTUnwrap(DesktopWorkspace(path: copy.path).snapshot)
            XCTAssertEqual(saved.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(saved.spaces.first, original.spaces.first)
            XCTAssertEqual(saved.spaces.suffix(2).map(\.profileID), saved.profiles.suffix(2).map(\.id))
            let home = saved.spaces[original.spaces.count]
            XCTAssertTrue(home.tabs[0].isEssential)
            XCTAssertFalse(home.tabs[1].pinned)
            XCTAssertEqual(home.tabs[2].pinnedURL?.absoluteString, "https://repeat.test/path?query=secret#fragment")
            XCTAssertEqual(home.tabs[2].pinnedTitle, home.tabs[2].title)
            XCTAssertEqual(home.folders[1].parentID, home.folders[0].id)
            XCTAssertEqual(home.tabs[4].folderID, home.folders[1].id)
        }
    }

    func testSetupRefusesOtherProfileFormats() throws {
        try withWorkspace { owner, _ in
            var draft: UnsafeMutableRawPointer?
            defer { desktopBrowserImportClose(draft) }
            let workspace = Unmanaged.passUnretained(owner).toOpaque()
            XCTAssertEqual(add(&draft, source: "Other", json: chromium), 1)
            let preview: DesktopBrowserSpace = { _, _, _, _, _, _, _, _, _, _ in }
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 2, nil, preview), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 0, nil, preview), 1)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 3, nil, nil), 0)
            XCTAssertEqual(desktopBrowserImportApply(workspace, draft, 1, nil, nil), 1)
        }
    }
}
