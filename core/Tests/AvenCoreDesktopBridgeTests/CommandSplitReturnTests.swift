import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class CommandSplitReturnTests: XCTestCase {
    func testNewTabAndLocationPreserveOriginalPageAndRejectFifthPane() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        let original = AvenTab(url: try XCTUnwrap(URL(string: "https://original.test/")))
        workspace.spaces[0].tabs = [original]
        workspace.spaces[0].selectedTabID = original.id
        try JSONEncoder().encode(workspace).write(to: file)
        let handle = try XCTUnwrap(file.path.withCString { openWorkspace($0, nil, nil) })
        defer { closeWorkspace(handle) }
        for count in 2...5 {
            let command = try XCTUnwrap(openCommandBar(handle, Int32(count % 2)))
            defer { closeCommandBar(command) }
            let url = "https://pane\(count).test/"
            url.withCString { setCommandBarQuery(command, $0) }
            visitCommandBar(command, nil) { _, _, _, _, _, _, _, _ in }
            let before = try Data(contentsOf: file)
            let prepared = prepareDesktopSplitSubmission(command, -1, 0, nil) { _, _, _, _, _, _, _, _, _ in }
            XCTAssertEqual(prepared, count == 5 ? 0 : 1)
            XCTAssertEqual(try Data(contentsOf: file), before)
            var kind: Int32 = 0
            let selected = submitSplitCommandBar(command, -1, 0, &kind)
            defer { disposeString(selected) }
            XCTAssertEqual(selected == nil, count == 5)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            let space = saved.spaces[0]
            XCTAssertEqual(space.tabs.count, min(count, 4))
            XCTAssertEqual(space.visibleTabIDs.count, min(count, 4))
            XCTAssertEqual(space.tabs.first { $0.id == original.id }?.url, original.url)
            if count == 5 {
                XCTAssertEqual(try Data(contentsOf: file), before)
            } else {
                XCTAssertEqual(space.tabs.first { $0.id == space.selectedTabID }?.url.absoluteString, url)
            }
        }
    }
}
