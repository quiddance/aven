import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class HoverPreviewBridgeTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    func testExistingModifierValuesPersistAndRejectInvalidInput() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            XCTAssertEqual(desktopHoverModifier(handle), 0)
            for value: Int32 in 0...4 {
                XCTAssertEqual(setDesktopHoverModifier(handle, value, nil), 0)
                XCTAssertEqual(desktopHoverModifier(handle), value)
            }
            let before = try Data(contentsOf: path)
            XCTAssertEqual(setDesktopHoverModifier(handle, -1, nil), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(setDesktopHoverModifier(handle, 5, nil), WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(desktopHoverModifier(nil), -1)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testMappedHoverProfileKeepsSourceAndPromotesWithoutChangingProfileBinding() throws {
        try withWorkspace { owner, _ in
            let url = try XCTUnwrap(URL(string: "https://target.test/live"))
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test/")))
            let mapped = AvenProfile(name: "Mapped")
            try owner.mutate {
                $0.profiles.append(mapped)
                $0.spaces[0].tabs = [tab]
                $0.spaces[0].selectedTabID = tab.id
                $0.websiteProfiles = ["target.test": mapped.id]
            }
            let profile = try XCTUnwrap(owner.snapshot?.profile(forTab: tab.id))
            XCTAssertEqual(
                desktopHoverProfile(owner, child: nil, source: tab.id, profile: profile, url: url), mapped.id)
            XCTAssertNil(desktopHoverProfile(owner, child: nil, source: UUID(), profile: profile, url: url))
            XCTAssertNil(desktopHoverProfile(owner, child: nil, source: tab.id, profile: mapped.id, url: url))
            let page = UUID()
            let preview = try XCTUnwrap(owner.beginQuickView(source: tab.id, page: page, profile: mapped.id, in: nil))
            XCTAssertEqual(
                try owner.promoteQuickView(
                    id: preview, page: page, profile: mapped.id,
                    address: url.absoluteString, title: "Live", in: nil), preview)
            XCTAssertEqual(owner.snapshot?.profile(forTab: preview), mapped.id)
            XCTAssertEqual(owner.snapshot?.profile(forTab: tab.id), profile)
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs.map(\.id), [tab.id, preview])
        }
    }

    func testRedirectUsesSharedSafeReopenPolicyAndKeepsUnmappedRedirectInCurrentProfile() throws {
        try withWorkspace { owner, _ in
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test/")))
            let first = AvenProfile(name: "First")
            let second = AvenProfile(name: "Second")
            try owner.mutate {
                $0.profiles += [first, second]
                $0.spaces[0].tabs = [tab]
                $0.spaces[0].selectedTabID = tab.id
                $0.websiteProfiles = ["first.test": first.id, "second.test": second.id]
            }
            let source = try XCTUnwrap(owner.snapshot?.profile(forTab: tab.id))
            let redirect = try XCTUnwrap(URL(string: "https://second.test/target"))
            XCTAssertNil(
                desktopHoverProfile(
                    owner, child: nil, source: tab.id, profile: source,
                    url: redirect, previewProfile: first.id, canReopen: false))
            XCTAssertEqual(
                desktopHoverProfile(
                    owner, child: nil, source: tab.id, profile: source,
                    url: redirect, previewProfile: first.id, canReopen: true), second.id)
            XCTAssertEqual(
                desktopHoverProfile(
                    owner, child: nil, source: tab.id, profile: source,
                    url: try XCTUnwrap(URL(string: "https://unmapped.test/")), previewProfile: second.id,
                    canReopen: false), second.id)
            XCTAssertNil(
                desktopHoverProfile(
                    owner, child: nil, source: tab.id, profile: source,
                    url: try XCTUnwrap(URL(string: "https://name:secret@second.test/"))))
        }
    }

    func testPrivatePreviewCannotMoveBetweenSessionsOrUseWebsiteProfiles() throws {
        try withWorkspace { owner, path in
            let mapped = AvenProfile(name: "Regular")
            try owner.mutate {
                $0.profiles.append(mapped)
                $0.websiteProfiles = ["target.test": mapped.id]
            }
            let before = try Data(contentsOf: path)
            let snapshot = try XCTUnwrap(owner.snapshot)
            let first = try DesktopPrivateWindow(owner: owner, source: snapshot)
            let second = try DesktopPrivateWindow(owner: owner, source: snapshot)
            let space = try XCTUnwrap(first.snapshot?.selectedSpaceID)
            let source = try XCTUnwrap(
                try first.apply(.addTab, id: space.uuidString, value: "https://source.test/", argument: "Source"))
            let page = UUID()
            let id = try XCTUnwrap(
                first.hoverAction(
                    generation: first.generation, action: 0, source: source, page: page,
                    token: nil, address: "", title: ""))
            let url = "https://target.test/private"
            XCTAssertNil(
                second.hoverAction(
                    generation: second.generation, action: 5, source: id, page: page,
                    token: nil, address: url, title: "Preview"))
            XCTAssertNil(second.applicationQuitPreviewStamp(id: id, page: page))
            XCTAssertNotNil(first.applicationQuitPreviewStamp(id: id, page: page))
            XCTAssertEqual(
                first.hoverAction(
                    generation: first.generation, action: 5, source: id, page: page,
                    token: nil, address: url, title: "Preview"), id)
            let promoted = try XCTUnwrap(first.snapshot)
            let profile = try XCTUnwrap(promoted.profile(forTab: id))
            XCTAssertEqual(profile, promoted.spaces[0].profileID)
            XCTAssertNotEqual(profile, mapped.id)
            XCTAssertEqual(promoted.spaces[0].tabs.map(\.id), [source, id])
            XCTAssertNil(first.applicationQuitPreviewStamp(id: id, page: page))
            XCTAssertTrue(try XCTUnwrap(second.snapshot).spaces[0].tabs.isEmpty)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testPrivateQuickViewUsesEphemeralLifecycleAndRestoresSameTabIdentity() throws {
        try withWorkspace { owner, path in
            let before = try Data(contentsOf: path)
            let session = try DesktopPrivateWindow(owner: owner, source: try XCTUnwrap(owner.snapshot))
            let space = try XCTUnwrap(session.snapshot?.selectedSpaceID)
            let source = try XCTUnwrap(
                try session.apply(
                    .addTab, id: space.uuidString,
                    value: "https://source.test/", argument: "Source"))
            let page = UUID()
            let preview = try XCTUnwrap(
                session.hoverAction(
                    generation: session.generation, action: 0,
                    source: source, page: page, token: nil, address: "", title: ""))
            XCTAssertNil(
                session.hoverAction(
                    generation: UUID(), action: 1,
                    source: preview, page: page, token: nil, address: "", title: ""))
            let request = try XCTUnwrap(
                session.hoverAction(
                    generation: session.generation, action: 1,
                    source: preview, page: page, token: nil, address: "", title: ""))
            XCTAssertNil(
                session.hoverAction(
                    generation: session.generation, action: 3,
                    source: preview, page: UUID(), token: request, address: "", title: ""))
            XCTAssertEqual(
                session.hoverAction(
                    generation: session.generation, action: 2,
                    source: preview, page: page, token: request, address: "", title: ""), preview)
            XCTAssertEqual(
                session.hoverAction(
                    generation: session.generation, action: 5,
                    source: preview, page: page, token: nil, address: "https://target.test/live", title: "Live"),
                preview)
            XCTAssertEqual(session.snapshot?.spaces[0].tabs.map(\.id), [source, preview])
            XCTAssertEqual(session.snapshot?.spaces[0].selectedTabID, preview)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertNil(
                session.hoverAction(
                    generation: session.generation, action: 4,
                    source: preview, page: page, token: nil, address: "", title: ""))
        }
    }
}
