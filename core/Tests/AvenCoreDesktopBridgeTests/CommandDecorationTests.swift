import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class CommandDecorationTests: XCTestCase {
    private final class Probe {
        var rows: [(Int32, String)] = []
        var titles: [String] = []
        var profile = ""
        var id = ""
        var tab = ""
        var url = ""
        var custom = ""
        var bytes = Data()
        var command: UnsafeMutableRawPointer?
        var reenter = false
    }

    private static let rows: CommandBarVisitor = { context, kind, id, title, _, _, _, _ in
        guard let context else { return }
        let probe = Unmanaged<Probe>.fromOpaque(context).takeUnretainedValue()
        probe.rows.append((kind, String(cString: id)))
        probe.titles.append(String(cString: title))
    }

    private static let decoration: CommandBarDecorationVisitor = {
        context, profile, id, tab, url, custom, bytes, count in
        guard let context else { return }
        let probe = Unmanaged<Probe>.fromOpaque(context).takeUnretainedValue()
        probe.profile = String(cString: profile)
        probe.id = String(cString: id)
        probe.tab = String(cString: tab)
        probe.url = String(cString: url)
        probe.custom = String(cString: custom)
        probe.bytes = bytes.map { Data(bytes: $0, count: Int(count)) } ?? Data()
        if probe.reenter {
            "changed inside visitor".withCString { setCommandBarQuery(probe.command, $0) }
        }
    }

    func testArchivedBytesAndOriginalURLArePresentationOnlyAndStaleVisitsRefuse() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var selected = AvenTab(url: try XCTUnwrap(URL(string: "https://selected.test/")))
        selected.title = "Selected"
        var closed = AvenTab(
            url: try XCTUnwrap(URL(string: "https://closed.test/path?secret=query#fragment")))
        closed.title = "Closed"
        closed.icon = "★"
        closed.faviconData = Data([1, 2, 3, 4])
        workspace.spaces[0].tabs = [selected]
        workspace.spaces[0].selectedTabID = selected.id
        workspace.archivedTabs = [
            ArchivedTab(
                tab: closed, spaceID: workspace.spaces[0].id, profileID: workspace.spaces[0].profileID)
        ]
        try JSONEncoder().encode(workspace).write(to: path)
        let before = try Data(contentsOf: path)
        let handle = try XCTUnwrap(path.path.withCString { openWorkspace($0, nil, nil) })
        defer { closeWorkspace(handle) }
        let command = try XCTUnwrap(openCommandBar(handle, 0))
        defer { closeCommandBar(command) }
        let probe = Probe()
        probe.command = command
        let context = Unmanaged.passUnretained(probe).toOpaque()
        XCTAssertEqual(visitCommandBarDecoration(command, 0, context, Self.decoration), 0)
        visitCommandBar(command, context, Self.rows)
        let position = try XCTUnwrap(
            probe.rows.firstIndex { $0.0 == 3 && $0.1 == closed.id.uuidString })
        probe.reenter = true
        XCTAssertEqual(visitCommandBarDecoration(command, Int64(position), context, Self.decoration), 1)
        XCTAssertEqual(probe.id, closed.id.uuidString)
        XCTAssertEqual(probe.profile, workspace.spaces[0].profileID.uuidString)
        XCTAssertEqual(probe.url, closed.url.absoluteString)
        XCTAssertEqual(probe.custom, closed.icon)
        XCTAssertEqual(probe.bytes, closed.faviconData)
        XCTAssertEqual(visitCommandBarDecoration(command, Int64(position), context, Self.decoration), 1)
        XCTAssertEqual(try Data(contentsOf: path), before)
        let privateHandle = try XCTUnwrap(openDesktopPrivateWindow(handle, nil, nil, nil))
        defer { closeDesktopPrivateWindow(privateHandle) }
        let privateWindow = DesktopPrivateWindow.fromHandle(privateHandle)
        let privateSpace = try XCTUnwrap(privateWindow.snapshot?.spaces.first)
        let privateTab = try XCTUnwrap(
            try privateWindow.apply(
                .addTab, id: privateSpace.id.uuidString, value: closed.url.absoluteString,
                argument: "Private other"))
        _ = try privateWindow.apply(
            .addTab, id: privateSpace.id.uuidString, value: "https://private-selected.test/",
            argument: "Private selected")
        let privateCommand = try XCTUnwrap(openPrivateWindowCommandBar(privateHandle, 0))
        defer { closeCommandBar(privateCommand) }
        let privateProbe = Probe()
        let privateContext = Unmanaged.passUnretained(privateProbe).toOpaque()
        visitCommandBar(privateCommand, privateContext, Self.rows)
        let privateIndex = try XCTUnwrap(
            privateProbe.rows.firstIndex { $0.0 == 2 && $0.1 == privateTab.uuidString })
        XCTAssertEqual(
            visitCommandBarDecoration(
                privateCommand, Int64(privateIndex), privateContext, Self.decoration), 1)
        XCTAssertEqual(privateProbe.id, privateTab.uuidString)
        XCTAssertNotEqual(privateProbe.profile, probe.profile)
        XCTAssertEqual(privateProbe.url, closed.url.absoluteString)
        XCTAssertEqual(privateProbe.custom, "")
        XCTAssertTrue(privateProbe.bytes.isEmpty)
        XCTAssertEqual(try Data(contentsOf: path), before)
        "new query".withCString { setCommandBarQuery(command, $0) }
        XCTAssertEqual(visitCommandBarDecoration(command, Int64(position), context, Self.decoration), 0)
        XCTAssertEqual(visitCommandBarDecoration(command, -2, context, Self.decoration), 0)
    }

    func testProviderBadgeUsesOnlyCurrentSpaceWhileResultCanUseProfileCache() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let provider = try XCTUnwrap(SearchProvider(name: "Own provider", queryURL: "https://provider.test/?q={query}"))
        var preferences = ProfilePreferences()
        preferences.searchProviders = [provider]
        workspace.profiles[0].preferences = preferences
        var other = AvenSpace(name: "Other", profileID: workspace.spaces[0].profileID)
        var cached = AvenTab(url: try XCTUnwrap(provider.faviconURL))
        cached.faviconData = Data([5, 6, 7])
        other.tabs = [cached]
        workspace.spaces.append(other)
        try JSONEncoder().encode(workspace).write(to: path)
        let handle = try XCTUnwrap(path.path.withCString { openWorkspace($0, nil, nil) })
        defer { closeWorkspace(handle) }
        let command = try XCTUnwrap(openCommandBar(handle, 0))
        defer { closeCommandBar(command) }
        let probe = Probe()
        let context = Unmanaged.passUnretained(probe).toOpaque()
        "Own provider".withCString { setCommandBarQuery(command, $0) }
        visitCommandBar(command, context, Self.rows)
        let index = try XCTUnwrap(probe.rows.firstIndex { $0.0 == 0 && $0.1 == provider.id.uuidString })
        XCTAssertEqual(visitCommandBarDecoration(command, Int64(index), context, Self.decoration), 1)
        XCTAssertEqual(probe.bytes, cached.faviconData)
        var kind: Int32 = -1
        let value = submitCommandBar(command, Int64(index), 1, &kind)
        defer { disposeString(value) }
        XCTAssertEqual(kind, 1)
        visitCommandBar(command, context, Self.rows)
        XCTAssertEqual(visitCommandBarDecoration(command, -1, context, Self.decoration), 1)
        XCTAssertEqual(probe.id, provider.id.uuidString)
        XCTAssertEqual(probe.tab, "")
        XCTAssertTrue(probe.bytes.isEmpty)
        "retained query".withCString { setCommandBarQuery(command, $0) }
        clearCommandBarProvider(command)
        probe.rows = []
        probe.titles = []
        visitCommandBar(command, context, Self.rows)
        XCTAssertTrue(probe.titles.contains("retained query"))
        XCTAssertEqual(visitCommandBarDecoration(command, -1, context, Self.decoration), 0)
    }
}
