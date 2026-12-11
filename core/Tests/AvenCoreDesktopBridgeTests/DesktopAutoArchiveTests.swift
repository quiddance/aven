import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopAutoArchiveTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func fixture(_ body: (DesktopWorkspace, URL, AvenTab) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        var old = AvenTab(url: URL(string: "https://archive.test/old")!)
        old.lastVisitedAt = now.addingTimeInterval(-12 * 3600)
        let selected = AvenTab(url: URL(string: "https://archive.test/selected")!)
        workspace.spaces[0].tabs = [selected, old]
        workspace.spaces[0].selectedTabID = selected.id
        try JSONEncoder().encode(workspace).write(to: path)
        try body(DesktopWorkspace(path: path.path), path, old)
    }

    private func candidates(_ owner: DesktopWorkspace, at date: Date) -> [String] {
        final class Rows { var ids: [String] = [] }
        let rows = Rows()
        XCTAssertEqual(
            visitDesktopSettingsArchiveCandidates(
                Unmanaged.passUnretained(owner).toOpaque(), date.timeIntervalSince1970,
                Unmanaged.passUnretained(rows).toOpaque(),
                { context, id, _, _, _, _ in
                    Unmanaged<Rows>.fromOpaque(context!).takeUnretainedValue().ids.append(String(cString: id))
                }), 1)
        return rows.ids
    }

    private func archive(_ owner: DesktopWorkspace, _ old: AvenTab, url: String? = nil) -> Int32 {
        let workspace = owner.rawSnapshot!
        return old.id.uuidString.withCString { tab in
            workspace.spaces[0].id.uuidString.withCString { space in
                workspace.profiles[0].id.uuidString.withCString { profile in
                    (url ?? old.url.absoluteString).withCString { address in
                        archiveDesktopSettingsCandidate(
                            Unmanaged.passUnretained(owner).toOpaque(), tab, space, profile, address,
                            old.lastVisitedAt!.timeIntervalSince1970, now.timeIntervalSince1970, nil)
                    }
                }
            }
        }
    }

    func testAgeBoundaryNeverAndMappedProfileAreHonored() throws {
        try fixture { owner, _, old in
            XCTAssertTrue(candidates(owner, at: now.addingTimeInterval(-1)).isEmpty)
            XCTAssertEqual(candidates(owner, at: now), [old.id.uuidString])
            var other = AvenProfile(name: "Never archive")
            other.preferences = ProfilePreferences()
            other.preferences?.archiveHours = 0
            try owner.mutate {
                $0.profiles.append(other)
                $0.spaces[0].tabs[1].profileID = other.id
            }
            XCTAssertTrue(candidates(owner, at: now).isEmpty)
            try owner.mutate { $0.profiles[1].preferences?.archiveHours = 24 }
            XCTAssertTrue(candidates(owner, at: now).isEmpty)
            XCTAssertEqual(candidates(owner, at: now.addingTimeInterval(12 * 3600)), [old.id.uuidString])
        }
    }

    func testPinsSplitsAndUnknownRecencyAreRetained() throws {
        try fixture { owner, _, old in
            var pinned = old
            pinned.id = UUID()
            pinned.pinned = true
            var split = old
            split.id = UUID()
            var unknown = old
            unknown.id = UUID()
            unknown.lastVisitedAt = nil
            try owner.mutate {
                $0.spaces[0].tabs += [pinned, split, unknown]
                $0.spaces[0].splits = [
                    AvenSplit(tabIDs: [old.id, split.id], layout: .sideBySide, anchor: old.id)
                ]
            }
            XCTAssertTrue(candidates(owner, at: now).isEmpty)
        }
    }

    func testStaleCandidateAndFailedPersistenceKeepOpenTab() throws {
        try fixture { owner, path, old in
            let original = try Data(contentsOf: path)
            let snapshot = owner.rawSnapshot
            XCTAssertNotEqual(archive(owner, old, url: "https://archive.test/stale"), 0)
            XCTAssertEqual(try Data(contentsOf: path), original)
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertNotEqual(archive(owner, old), 0)
            XCTAssertEqual(owner.rawSnapshot, snapshot)
            try FileManager.default.removeItem(at: path)
            try original.write(to: path)
            XCTAssertEqual(archive(owner, old), 0)
            XCTAssertEqual(owner.rawSnapshot?.archivedTabs?.last?.tab.id, old.id)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path)), owner.rawSnapshot)
        }
    }
}
