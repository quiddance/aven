import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class ApplicationQuitBridgeTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    private func batch(
        _ owner: DesktopWorkspace, child: DesktopRegularWindow? = nil,
        drafts: [ApplicationQuitBatch.Draft] = [], ask: Bool? = false, saveLayout: Bool = true
    ) throws -> ApplicationQuitBatch {
        var stamps = [try XCTUnwrap(owner.applicationQuitStamp())]
        if let child { stamps.append(try XCTUnwrap(owner.applicationQuitStamp(in: child.id))) }
        return ApplicationQuitBatch(
            stamps: stamps, drafts: drafts, askAgain: ask, saveLayout: saveLayout,
            windows: child.map { [.init(id: $0.id, placement: .init(x: 12, y: 18, width: 900, height: 700))] } ?? [],
            retiredWindows: [], primaryFrame: saveLayout ? .init(x: 0, y: 0, width: 800, height: 650) : nil,
            primaryHidden: false)
    }

    func testReadinessIsReadOnlyAndOneCommitSavesDraftPreferenceAndWholeWindowLayout() throws {
        try withWorkspace { owner, path in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let before = owner.rawSnapshot
            let bytes = try Data(contentsOf: path)
            let style = ApplicationQuitStyle(try XCTUnwrap(before?.spaces.first))
            var edited = style
            edited.name = "Prepared Space"
            edited.tint = "#123456"
            let request = try batch(owner, child: child, drafts: [.init(base: style, value: edited)])
            XCTAssertEqual(owner.rawSnapshot, before)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            try owner.commitApplicationQuit(request)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.spaces.first?.name, "Prepared Space")
            XCTAssertEqual(saved.spaces.first?.themeColor, "#123456")
            XCTAssertEqual(saved.preferences?.warnBeforeQuitting, false)
            XCTAssertEqual(saved.regularWindowStates?.map(\.id), [child.restorationID])
            XCTAssertEqual(saved.regularWindowStates?.first?.placement?.width, 900)
            XCTAssertEqual(saved.primaryWindowPlacement?.width, 800)
            XCTAssertEqual(saved.spaces.first?.tabs, before?.spaces.first?.tabs)
            XCTAssertThrowsError(try owner.commitApplicationQuit(request))
        }
    }

    func testCaptureWithoutUnsupportedGrainFieldPreservesSavedValue() throws {
        try withWorkspace { owner, path in
            try owner.mutate { workspace in
                var theme = SpaceTheme()
                theme.grain = 0.37
                workspace.spaces[0].theme = theme
            }
            let space = try XCTUnwrap(owner.rawSnapshot?.spaces.first)
            var base = ApplicationQuitStyle(space)
            base.grain = nil
            var next = base
            next.name = "Still textured"
            try owner.commitApplicationQuit(try batch(owner, drafts: [.init(base: base, value: next)]))
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(saved.spaces.first?.theme?.grain, 0.37)
            XCTAssertEqual(saved.spaces.first?.name, "Still textured")
            let current = ApplicationQuitStyle(try XCTUnwrap(owner.rawSnapshot?.spaces.first))
            var cleared = current
            cleared.grain = -1
            try owner.commitApplicationQuit(try batch(owner, drafts: [.init(base: current, value: cleared)]))
            XCTAssertNil(owner.rawSnapshot?.spaces.first?.theme?.grain)
        }
    }

    func testConflictingDraftsAndStaleChildMembershipRefuseWithoutAnyWrite() throws {
        try withWorkspace { owner, path in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let style = ApplicationQuitStyle(try XCTUnwrap(owner.rawSnapshot?.spaces.first))
            var edited = style
            edited.name = "Not committed"
            let duplicate = try batch(
                owner, child: child, drafts: [.init(base: style, value: edited), .init(base: style, value: edited)])
            let before = owner.rawSnapshot
            let bytes = try Data(contentsOf: path)
            XCTAssertThrowsError(try owner.commitApplicationQuit(duplicate))
            XCTAssertEqual(owner.rawSnapshot, before)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            let valid = try batch(owner, child: child, drafts: [.init(base: style, value: edited)])
            let other = try XCTUnwrap(owner.openRegularWindow(from: child))
            XCTAssertEqual(owner.regularWindowCount, 2)
            XCTAssertThrowsError(try owner.commitApplicationQuit(valid))
            XCTAssertNotNil(owner.applicationQuitStamp(in: other.id))
            XCTAssertEqual(try Data(contentsOf: path), bytes)
        }
    }

    func testInvalidSecondDraftAndIOFailureKeepEntirePreviousModel() throws {
        try withWorkspace { owner, path in
            try owner.mutate { workspace in
                workspace.spaces.append(AvenSpace(name: "Second", profileID: workspace.profiles[0].id))
            }
            let initial = try XCTUnwrap(owner.rawSnapshot)
            let first = ApplicationQuitStyle(initial.spaces[0])
            let second = ApplicationQuitStyle(initial.spaces[1])
            var good = first
            good.name = "Valid draft"
            var bad = second
            bad.tint = "invalid"
            let invalid = try batch(owner, drafts: [.init(base: first, value: good), .init(base: second, value: bad)])
            let bytes = try Data(contentsOf: path)
            XCTAssertThrowsError(try owner.commitApplicationQuit(invalid))
            XCTAssertEqual(owner.rawSnapshot, initial)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            let valid = try batch(owner, drafts: [.init(base: first, value: good)])
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertThrowsError(try owner.commitApplicationQuit(valid))
            XCTAssertEqual(owner.rawSnapshot, initial)
        }
    }

    func testRetainedClosedChildMustBeStampedButIsNotRestoredAsALiveWindow() throws {
        try withWorkspace { owner, path in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let request = ApplicationQuitBatch(
                stamps: [
                    try XCTUnwrap(owner.applicationQuitStamp()),
                    try XCTUnwrap(owner.applicationQuitStamp(in: child.id)),
                ],
                drafts: [], askAgain: nil, saveLayout: true, windows: [], retiredWindows: [child.id],
                primaryFrame: .init(x: 0, y: 0, width: 800, height: 650), primaryHidden: false)
            try owner.commitApplicationQuit(request)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertNil(saved.regularWindowStates)
            XCTAssertEqual(owner.regularWindowCount, 1)
            XCTAssertNotNil(owner.regularWindowSnapshot(child.id))
        }
    }

    func testBridgeReturnsOnlyTheExactPostSaveAuthorizedStampReceipt() throws {
        try withWorkspace { owner, path in
            let request = try batch(owner)
            let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
            var receipt: UnsafeMutablePointer<CChar>?
            XCTAssertEqual(
                json.withCString {
                    desktopCommitApplicationQuit(Unmanaged.passUnretained(owner).toOpaque(), $0, &receipt, nil)
                }, 0)
            let pointer = try XCTUnwrap(receipt)
            let stamps = try JSONDecoder().decode(
                [ApplicationQuitStamp].self, from: Data(String(cString: pointer).utf8))
            disposeString(pointer)
            XCTAssertEqual(stamps, [try XCTUnwrap(owner.applicationQuitStamp())])
            XCTAssertNotEqual(stamps, request.stamps)
            let saved = try Data(contentsOf: path)
            receipt = nil
            XCTAssertNotEqual(
                json.withCString {
                    desktopCommitApplicationQuit(Unmanaged.passUnretained(owner).toOpaque(), $0, &receipt, nil)
                }, 0)
            XCTAssertNil(receipt)
            XCTAssertEqual(try Data(contentsOf: path), saved)
        }
    }

    func testPrivatePreviewPreparationChecksExactLiveAuxiliaryWithoutChangingNumericRows() throws {
        try withWorkspace { owner, path in
            let session = try owner.openPrivateWindow(from: nil)
            let space = try XCTUnwrap(session.snapshot?.spaces.first)
            let source = try XCTUnwrap(
                session.apply(.addTab, id: space.id.uuidString, value: "https://owned.test/", argument: ""))
            let page = UUID()
            let id = try XCTUnwrap(
                session.hoverAction(
                    generation: session.generation, action: 0,
                    source: source, page: page, token: nil, address: "", title: ""))
            let stamp = try XCTUnwrap(session.applicationQuitPreviewStamp(id: id, page: page))
            let rows = session.commandRevisions?.rows
            let bytes = try Data(contentsOf: path)
            XCTAssertNil(session.applicationQuitPreviewStamp(id: id, page: UUID()))
            XCTAssertNil(session.applicationQuitPreviewStamp(id: UUID(), page: page))
            let request = try XCTUnwrap(
                session.hoverAction(
                    generation: session.generation, action: 1,
                    source: id, page: page, token: nil, address: "", title: ""))
            XCTAssertNil(session.applicationQuitPreviewStamp(id: id, page: page))
            XCTAssertEqual(session.commandRevisions?.rows, rows)
            XCTAssertEqual(
                session.hoverAction(
                    generation: session.generation, action: 2,
                    source: id, page: page, token: request, address: "", title: ""), id)
            XCTAssertEqual(session.applicationQuitPreviewStamp(id: id, page: page), stamp)
            let close = try XCTUnwrap(
                session.hoverAction(
                    generation: session.generation, action: 1,
                    source: id, page: page, token: nil, address: "", title: ""))
            XCTAssertEqual(
                session.hoverAction(
                    generation: session.generation, action: 3,
                    source: id, page: page, token: close, address: "", title: ""), id)
            XCTAssertNil(session.applicationQuitPreviewStamp(id: id, page: page))
            XCTAssertEqual(session.commandRevisions?.rows, rows)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
        }
    }

    func testPrivateStampIsGenerationScopedAndCannotSaveRegularOrPrivateData() throws {
        try withWorkspace { owner, path in
            let privateWindow = try owner.openPrivateWindow(from: nil)
            let bytes = try Data(contentsOf: path)
            let before = owner.rawSnapshot
            func stamp(_ generation: UUID) -> UnsafeMutablePointer<CChar>? {
                generation.uuidString.withCString {
                    desktopPrivateApplicationQuitStamp(Unmanaged.passUnretained(privateWindow).toOpaque(), $0)
                }
            }
            let pointer = try XCTUnwrap(stamp(privateWindow.generation))
            defer { disposeString(pointer) }
            for _ in 0..<32 {
                let repeated = try XCTUnwrap(stamp(privateWindow.generation))
                defer { disposeString(repeated) }
                XCTAssertEqual(String(cString: repeated), String(cString: pointer))
            }
            let value = try JSONDecoder().decode(ApplicationQuitStamp.self, from: Data(String(cString: pointer).utf8))
            XCTAssertEqual(value.window, privateWindow.generation.uuidString)
            XCTAssertNil(stamp(UUID()))
            XCTAssertEqual(owner.rawSnapshot, before)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
        }
    }
}
