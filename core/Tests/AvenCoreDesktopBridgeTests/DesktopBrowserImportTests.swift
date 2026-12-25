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
}
