import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopContentBlockingTests: XCTestCase {
    private func withWorkspace(
        reopen: ((UnsafeMutableRawPointer) -> Void)? = nil,
        _ body: (DesktopWorkspace, UnsafeMutableRawPointer, URL) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        do {
            let owner = try DesktopWorkspace(path: path.path)
            try body(owner, Unmanaged.passUnretained(owner).toOpaque(), path)
        }
        if let reopen {
            let owner = try DesktopWorkspace(path: path.path)
            withExtendedLifetime(owner) {
                reopen(Unmanaged.passUnretained(owner).toOpaque())
            }
        }
    }

    func testSiteActionsUseTheCommittedAddressAndExactHost() throws {
        try withWorkspace { _, handle, _ in
            XCTAssertEqual(setDesktopContentBlockingException(handle, "example.com", 1, 0, 0, nil), 0)
            for address in ["https://example.com:8443/path?a=1&b=2", "https://sub.example.com/"] {
                var output = [String]()
                withUnsafeMutablePointer(to: &output) { sink in
                    visitDesktopPageSiteControls(handle, address, 0, sink) {
                        context, settings, style, _, _, site, _, _, ads, trackers in
                        context?.assumingMemoryBound(to: [String].self).pointee = [
                            String(cString: settings), String(cString: style), String(cString: site),
                            String(ads), String(trackers),
                        ]
                    }
                }
                let url = try XCTUnwrap(URL(string: address))
                let host = try XCTUnwrap(url.host)
                let destination = try XCTUnwrap(PageActionPresentation.siteSettingsURL(for: url))
                XCTAssertEqual(
                    output, [destination.absoluteString, host, host, host == "example.com" ? "1" : "0", "0"])
            }
            for (address, scope) in [
                ("chrome://settings/", 0), ("file:///report.pdf", 0), ("https://user@example.com/", 0),
                ("https://example.com/", 1), ("https://example.com/", -1),
            ] {
                visitDesktopPageSiteControls(handle, address, Int32(scope), nil) { _, _, _, _, _, _, _, _, _, _ in
                    XCTFail("Site settings exposed outside a regular web page")
                }
            }
        }
    }

    func testIndependentSwitchesAndNormalizedExactHostExceptionsPersist() throws {
        try withWorkspace { owner, handle, path in
            XCTAssertEqual(setDesktopBrowserPreference(handle, 7, 0, nil), 0)
            XCTAssertEqual(
                setDesktopContentBlockingException(handle, " HTTPS://Example.COM.:443/path ", 1, 0, 0, nil), 0)
            var saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            let options = try XCTUnwrap(saved.preferences?.contentBlocking)
            XCTAssertFalse(options.blockAds)
            XCTAssertTrue(options.blockTrackers)
            XCTAssertEqual(options.exceptions, [SiteBlockingException(host: "example.com", allowAds: true)])
            XCTAssertFalse(options.exception(for: "sub.example.com").allowAds)
            XCTAssertEqual(setDesktopContentBlockingException(handle, "https://EXAMPLE.com/path", 1, 1, 1, nil), 0)
            XCTAssertFalse(owner.rawSnapshot!.preferences!.contentBlocking.exception(for: "example.com").allowTrackers)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 8, 0, nil), 0)
            XCTAssertEqual(setDesktopContentBlockingException(handle, "example.com", 0, 1, 0, nil), 0)
            saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.preferences?.contentBlocking.exceptions.count, 1)
            XCTAssertEqual(saved.preferences?.contentBlocking.exception(for: "example.com").allowTrackers, true)
            XCTAssertEqual(setDesktopContentBlockingException(handle, "example.com", 0, 0, 0, nil), 0)
            XCTAssertEqual(owner.rawSnapshot?.preferences?.contentBlocking.exceptions, [])
        }
    }

    func testProfileChangesAndReopenKeepExactHostAllowances() throws {
        func controls(_ handle: UnsafeMutableRawPointer, _ address: String) -> [Int32] {
            var result = [Int32]()
            withUnsafeMutablePointer(to: &result) { output in
                visitDesktopPageSiteControls(handle, address, 0, output) {
                    context, _, _, _, _, _, ads, trackers, allowAds, allowTrackers in
                    context?.assumingMemoryBound(to: [Int32].self).pointee = [
                        ads, trackers, allowAds, allowTrackers,
                    ]
                }
            }
            return result
        }

        let root = "https://example.test/"
        let child = "https://sub.example.test/"
        try withWorkspace(reopen: { handle in
            XCTAssertEqual(controls(handle, root), [1, 0, 1, 1])
            XCTAssertEqual(controls(handle, child), [1, 0, 0, 1])
        }) { owner, handle, _ in
            let work = AvenProfile(name: "Work")
            let space = AvenSpace(name: "Second", profileID: work.id)
            try owner.mutate {
                $0.profiles.append(work)
                $0.spaces.append(space)
            }
            XCTAssertEqual(setDesktopContentBlockingException(handle, root, 1, 0, 0, nil), 0)
            XCTAssertEqual(setDesktopContentBlockingException(handle, child, 0, 1, 0, nil), 0)
            try owner.mutate { $0.selectedSpaceID = space.id }
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, space.id)
            XCTAssertEqual(controls(handle, root), [1, 1, 1, 0])
            XCTAssertEqual(controls(handle, child), [1, 1, 0, 1])
            XCTAssertEqual(setDesktopContentBlockingException(handle, root, 1, 1, 0, nil), 0)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 8, 0, nil), 0)
            try owner.mutate { $0.selectedSpaceID = $0.spaces[0].id }
            XCTAssertEqual(controls(handle, root), [1, 0, 1, 1])
            XCTAssertEqual(controls(handle, child), [1, 0, 0, 1])
        }
    }

    func testInvalidInputsAndFailedSaveLeaveDurableAndEffectiveStateUnchanged() throws {
        try withWorkspace { owner, handle, path in
            let before = try Data(contentsOf: path)
            for invalid in ["", "hello world", "javascript:alert(1)", "https://user:pass@example.com", "a..b"] {
                XCTAssertEqual(
                    setDesktopContentBlockingException(handle, invalid, 1, 1, 0, nil), WorkspaceStatus.invalid.rawValue)
            }
            XCTAssertEqual(
                setDesktopContentBlockingException(handle, "example.com", 2, 1, 0, nil),
                WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(try Data(contentsOf: path), before)
            _ = owner.snapshot
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertNotEqual(setDesktopContentBlockingException(handle, "example.com", 1, 1, 0, nil), 0)
            XCTAssertNotEqual(setDesktopBrowserPreference(handle, 7, 0, nil), 0)
            XCTAssertTrue((owner.rawSnapshot?.preferences ?? BrowserPreferences()).contentBlocking.blockAds)
            XCTAssertEqual((owner.rawSnapshot?.preferences ?? BrowserPreferences()).contentBlocking.exceptions, [])
        }
    }

    private final class Snapshot {
        var ads = false, trackers = false
        var hosts: [String] = []
        var handle: UnsafeMutableRawPointer?
        var writeStatus: Int32 = -1
    }

    func testSnapshotDefaultsSortedRowsAndReentrantMutationRefused() throws {
        try withWorkspace { _, handle, _ in
            XCTAssertEqual(setDesktopContentBlockingException(handle, "z.test", 1, 1, 0, nil), 0)
            XCTAssertEqual(setDesktopContentBlockingException(handle, "a.test", 0, 1, 0, nil), 0)
            let value = Snapshot()
            value.handle = handle
            let context = Unmanaged.passUnretained(value).toOpaque()
            XCTAssertEqual(
                visitDesktopContentBlocking(
                    handle, context,
                    { context, ads, trackers in
                        let value = Unmanaged<Snapshot>.fromOpaque(context!).takeUnretainedValue()
                        value.ads = ads == 1; value.trackers = trackers == 1
                        value.writeStatus = setDesktopContentBlockingException(
                            value.handle, "changed.test", 1, 1, 0, nil)
                    },
                    { context, host, _, _ in
                        Unmanaged<Snapshot>.fromOpaque(context!).takeUnretainedValue().hosts.append(
                            String(cString: host))
                    }), 1)
            XCTAssertTrue(value.ads && value.trackers)
            XCTAssertEqual(value.hosts, ["a.test", "z.test"])
            XCTAssertNotEqual(value.writeStatus, 0)
        }
    }
}
