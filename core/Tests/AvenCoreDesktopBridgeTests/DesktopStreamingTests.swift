import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopStreamingTests: XCTestCase {
    func testCatalogCopiesSharedCandidatesOnly() {
        final class Sites { var list = [String]() }
        let sites = Sites()
        let context = Unmanaged.passUnretained(sites).toOpaque()
        XCTAssertEqual(desktopStreamingSitesVisit(context, nil), 0)
        let result = desktopStreamingSitesVisit(context) { context, host in
            Unmanaged<Sites>.fromOpaque(context!).takeUnretainedValue().list.append(String(cString: host))
        }
        XCTAssertEqual(result, 1)
        XCTAssertEqual(sites.list, StreamingRules.suggestions)
    }

    func testReadOnlyStatusIsExactAndBoundToTheRegularPage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        let address = "https://www.netflix.com/en-US/watch/42"
        var workspace = Workspace()
        let other = try XCTUnwrap(workspace.addProfile(name: "Other", icon: nil, isPrivate: false))
        let site = try XCTUnwrap(URL(string: address))
        let tabs = (0..<3).map { index in
            var tab = AvenTab(url: site)
            tab.pinned = index > 0
            tab.essential = index == 2
            return tab
        }
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].selectedTabID = tabs[0].id
        let space = workspace.spaces[0]
        let profile = space.profileID.uuidString
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let handle = Unmanaged.passUnretained(owner).toOpaque()
        let initial = try Data(contentsOf: file)
        let original = owner.rawSnapshot
        func status(_ url: String, _ privacy: Int32 = 0) -> Int32 {
            desktopStreamingPageStatus(handle, space.id.uuidString, tabs[0].id.uuidString, profile, url, privacy)
        }
        for tab in tabs {
            XCTAssertEqual(
                desktopStreamingPageStatus(handle, space.id.uuidString, tab.id.uuidString, profile, address, 0), 2)
        }
        XCTAssertEqual(status("https://netflix.com/"), 2)
        XCTAssertEqual(status("https://other.netflix.com/watch/42"), 1)
        XCTAssertEqual(status("https://x.com/home"), 1)
        XCTAssertEqual(status("http://www.netflix.com/watch/42"), 0)
        XCTAssertEqual(status("https://www.netflix.com:8443/"), 0)
        XCTAssertEqual(status("chrome://settings"), 0)
        XCTAssertEqual(status(address, 1), 0)
        XCTAssertEqual(status(address, -1), 0)
        let tab = tabs[0].id.uuidString
        XCTAssertEqual(desktopStreamingPageStatus(handle, space.id.uuidString, tab, other.id.uuidString, address, 0), 0)
        XCTAssertEqual(desktopStreamingPageStatus(handle, UUID().uuidString, tab, profile, address, 0), 0)
        XCTAssertEqual(desktopStreamingPageStatus(handle, space.id.uuidString, nil, profile, address, 0), 0)
        owner.visitSnapshot { _ in XCTAssertEqual(status(address), 0) }
        XCTAssertEqual(try Data(contentsOf: file), initial)
        XCTAssertEqual(owner.rawSnapshot, original)
        try owner.mutate { state in state.spaces[0].tabs[0].keepsSourceProfile = true }
        XCTAssertEqual(status(address), 0)
    }
}
