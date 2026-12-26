import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSharedEssentialsTests: XCTestCase {
    private final class Pages {
        var mounted: UUID?
    }

    private func withWorkspace(_ body: (DesktopWorkspace, Workspace, Pages, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("workspace.json")
        var original = Workspace()
        let work = AvenProfile(name: "Work")
        original.profiles.append(work)
        original.spaces.append(AvenSpace(name: "Work", profileID: work.id))
        original.spaces.append(AvenSpace(name: "Study", profileID: original.profiles[0].id))
        for index in 0...1 {
            let url = try XCTUnwrap(URL(string: "https://mail.example.test/\(index)"))
            var local = AvenTab(url: url, title: "Private title", pinned: true)
            local.essential = true
            local.customTitle = "Local \(index)"
            original.spaces[index].tabs = [local]
        }
        try JSONEncoder().encode(original).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let pages = Pages()
        let handle = Unmanaged.passUnretained(owner).toOpaque()
        XCTAssertFalse(try request(owner).flag("available"))
        let bound = desktopBindEssentialPages(handle, Unmanaged.passUnretained(pages).toOpaque()) { context, tab in
            guard let context else { return 1 }
            return Unmanaged<Pages>.fromOpaque(context).takeUnretainedValue().mounted?.uuidString
                == String(cString: tab)
                ? 1 : 0
        }
        XCTAssertEqual(bound, 1)
        try withExtendedLifetime(pages) { try body(owner, original, pages, file) }
    }

    private func request(
        _ owner: DesktopWorkspace, in window: DesktopRegularWindow? = nil, detached: Bool = false,
        source: UUID? = nil, enabled: Bool? = nil
    ) throws -> IntegrationData {
        var data: IntegrationData = ["op": "sharedEssentials", "id": source?.uuidString ?? ""]
        data["enabled"] = enabled
        let json = String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
        let child = window.map { OpaquePointer(Unmanaged.passUnretained($0).toOpaque()) }
        let result = try XCTUnwrap(
            desktopSharedEssentials(Unmanaged.passUnretained(owner).toOpaque(), child, detached ? 1 : 0, json))
        defer { disposeString(result) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(String(cString: result).utf8)) as? IntegrationData)
    }

    func testOpeningChildSuppliesGridIndependentlyOfPreviewPickerAndCannotFallBackAfterClose() throws {
        try withWorkspace { owner, original, pages, file in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let source = original.spaces[1]
            try owner.selectRegularWindow(
                id: child.id, action: Action.selectSpace.rawValue, target: source.id.uuidString)
            let state = try request(owner, in: child)
            XCTAssertFalse(state.flag("enabled"))
            XCTAssertEqual(state.id("source"), source.id)
            let picker = try owner.integrations.perform(["op": "settings", "section": "essential"], owner: owner)
            XCTAssertEqual(picker.id("space"), original.selectedSpaceID)
            XCTAssertFalse(try request(owner, in: child, source: picker.id("space"), enabled: true).flag("changed"))
            XCTAssertTrue(try request(owner, in: child, source: source.id, enabled: true).flag("changed"))
            let shared = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(shared.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(shared.spaces.map { $0.tabs.first?.customTitle }, Array(repeating: "Local 1", count: 3))
            XCTAssertEqual(Set(shared.spaces.compactMap { $0.tabs.first?.id }).count, 3)
            XCTAssertEqual(shared.spaces[0].tabs.last?.id, original.spaces[0].tabs.first?.id)
            XCTAssertEqual(try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace.spaces, shared.spaces)
            let copy = shared.spaces[0].tabs[0]
            pages.mounted = copy.id
            let updated = "https://other.example.test/"
            _ = try owner.applySpacesManager(
                in: child.id, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: child.id)).rows,
                operation: .editPinnedURL, space: source.id, row: source.tabs[0].id, target: nil, text: updated)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.first?.pinnedURL?.absoluteString, updated)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.first?.url, copy.url)
            XCTAssertEqual(owner.rawSnapshot?.spaces[2].tabs.first?.url.absoluteString, updated)
            owner.closeRegularWindow(child.id)
            let retired = OpaquePointer(Unmanaged.passUnretained(child).toOpaque())
            let input = #"{"op":"sharedEssentials","id":"","enabled":false}"#
            XCTAssertNil(desktopSharedEssentials(Unmanaged.passUnretained(owner).toOpaque(), retired, 0, input))
            XCTAssertTrue(try request(owner, source: original.selectedSpaceID, enabled: false).flag("changed"))
            let restored = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertEqual(restored.spaces[0].tabs.filter(\.isEssential), original.spaces[0].tabs)
            XCTAssertTrue(restored.spaces[0].tabs.contains { $0.id == copy.id && $0.pinned && !$0.isEssential })
            XCTAssertTrue(restored.spaces[2].tabs.isEmpty)
        }
    }

    func testCompleteTabProjectionIdentifiesSplitEssentialWithoutStandaloneTile() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://split.example.test/"))
        var essential = AvenTab(url: url, title: "Mail", pinned: true)
        essential.essential = true
        let sibling = AvenTab(url: url, title: "Other")
        workspace.spaces[0].tabs = [essential, sibling]
        workspace.spaces[0].selectedTabID = essential.id
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [essential.id, sibling.id], layout: .sideBySide, anchor: essential.id)
        ]
        try workspace.validate()
        final class Capture {
            var tiles = 0
            var tabs: [String: UInt32] = [:]
        }
        let capture = Capture()
        workspace.visitDesktopRows(
            { context, kind, id, _, _, _, _, _, flags in
                guard let context else { return }
                let rows = Unmanaged<Capture>.fromOpaque(context).takeUnretainedValue()
                if kind == 4 { rows.tiles += 1 }
                if kind == 3 { rows.tabs[String(cString: id)] = flags }
            }, context: Unmanaged.passUnretained(capture).toOpaque())
        XCTAssertEqual(capture.tiles, 0)
        let source = try XCTUnwrap(capture.tabs[essential.id.uuidString])
        let other = try XCTUnwrap(capture.tabs[sibling.id.uuidString])
        XCTAssertNotEqual(source & (1 << 17), 0)
        XCTAssertEqual(source & (1 << 16), 0)
        XCTAssertEqual(other & (1 << 17), 0)
    }

    func testColdRestoreRefusesEnableUntilSourceIsReady() throws {
        try withWorkspace { owner, original, _, file in
            let prior = try Data(contentsOf: file)
            let id = original.selectedSpaceID
            let input = #"{"op":"sharedEssentials","id":"\#(id.uuidString)","enabled":true}"#
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let result = try XCTUnwrap(desktopSharedEssentials(handle, nil, 2, input))
            defer { disposeString(result) }
            let json = try JSONSerialization.jsonObject(with: Data(String(cString: result).utf8))
            let response = try XCTUnwrap(json as? IntegrationData)
            XCTAssertFalse(response.flag("changed"))
            XCTAssertFalse(response.flag("enabled"))
            XCTAssertTrue(response.string("error").contains("still opening"))
            XCTAssertEqual(try Data(contentsOf: file), prior)
            XCTAssertTrue(try request(owner, source: id, enabled: true).flag("changed"))
        }
    }

    func testPendingWebsiteProfileNavigationAndMovesAreRejectedAfterSharing() throws {
        try withWorkspace { owner, original, _, _ in
            let space = original.spaces[0]
            let tab = space.tabs[0]
            let other = original.profiles[1].id
            try owner.mutate {
                XCTAssertTrue($0.setWebsiteProfile(other, for: tab.url.absoluteString, isPrivate: false))
            }
            let pending = try DesktopProfileReplacement(
                tab: tab.id.uuidString, space: space.id.uuidString, profile: space.profileID.uuidString,
                source: tab.url.absoluteString, destination: tab.url.absoluteString)
            XCTAssertEqual(try owner.prepareProfileReplacement(pending, from: nil), other)
            XCTAssertTrue(try request(owner, source: space.id, enabled: true).flag("changed"))
            XCTAssertThrowsError(try owner.commitProfileReplacement(pending, from: nil, verifiedTarget: other))
            XCTAssertEqual(
                try owner.restoredPageProfile(
                    in: nil, tab: tab.id, space: space.id, expectedProfile: space.profileID,
                    expectedURL: tab.url.absoluteString, readyProfile: nil), space.profileID)
            XCTAssertThrowsError(
                try owner.restoredPageProfile(
                    in: nil, tab: tab.id, space: space.id, expectedProfile: space.profileID,
                    expectedURL: tab.url.absoluteString, readyProfile: other))
            let shared = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertFalse(shared.spaces[0].tabs[0].canSetDesktopWebsiteProfile)
            XCTAssertThrowsError(
                try owner.applySpacesManager(
                    in: nil, revision: owner.revision, rows: try XCTUnwrap(owner.commandRevisions(in: nil)).rows,
                    operation: .websiteProfile, space: space.id, row: tab.id, target: space.profileID, text: ""))
            XCTAssertThrowsError(
                try owner.prepareSpaceChange(
                    in: nil, operation: .createSpace, space: nil, name: "New", method: nil, target: other,
                    moving: tab.id))
            for placement in [TabPlacement.tabs, .pins, .essentials] {
                XCTAssertThrowsError(
                    try owner.prepareSpaceChange(
                        in: nil, operation: .checkTransfer, space: space.id, name: "", method: nil,
                        target: original.spaces[1].id, moving: tab.id, placement: placement))
            }
            XCTAssertEqual(owner.rawSnapshot, shared)
        }
    }

    func testProfileChangeUsesSavedAddressAndRemovingFromAnotherSpaceRetainsTheOccupiedCopy() throws {
        try withWorkspace { owner, original, pages, _ in
            let source = original.spaces[0]
            XCTAssertTrue(try request(owner, source: source.id, enabled: true).flag("changed"))
            let before = try XCTUnwrap(owner.rawSnapshot)
            let copy = before.spaces[1].tabs[0]
            try owner.mutate { model in
                model.spaces[1].tabs[0].url = try XCTUnwrap(URL(string: "https://mail.example.test/secret"))
                model.spaces[1].tabs[0].title = "Private title"
                model.spaces[1].tabs[0].faviconData = Data([1, 2, 3])
                model.spaces[1].tabs[0].essentialPreview = .init()
            }
            var ticket: UInt64 = 0
            for phase: Int32 in [0, 1] {
                try owner.changeSpaceProfile(
                    operation: phase, from: nil, space: before.spaces[1].id,
                    sourceProfile: before.spaces[1].profileID, targetProfile: source.profileID,
                    name: "", icon: nil, ticket: &ticket, manager: true
                ) { _, _ in }
            }
            let reset = try XCTUnwrap(owner.rawSnapshot?.spaces[1].tabs.first)
            XCTAssertNotEqual(reset.id, copy.id)
            XCTAssertEqual(reset.url, copy.pinnedURL)
            XCTAssertNil(reset.faviconData)
            XCTAssertNil(reset.essentialPreview)
            XCTAssertNotEqual(reset.title, "Private title")
            XCTAssertEqual(owner.rawSnapshot?.profile(forTab: reset.id), source.profileID)
            pages.mounted = reset.id
            let remote = try XCTUnwrap(owner.rawSnapshot?.spaces[2].tabs.first)
            try owner.closeRegularTab(in: owner.primaryWindowID, tab: remote.id, removePin: true)
            let cleared = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertTrue(cleared.spaces.allSatisfy { !$0.tabs.contains(where: \.isEssential) })
            XCTAssertTrue(cleared.spaces[1].tabs.contains { $0.id == reset.id && $0.pinned })
            XCTAssertTrue(cleared.spaces[2].tabs.isEmpty)
            try cleared.validate()
        }
    }

    func testManagerAndSidebarMarkSharedCopiesAndRemoveMoveAndProfileActions() throws {
        try withWorkspace { owner, original, _, _ in
            XCTAssertTrue(try request(owner, source: original.selectedSpaceID, enabled: true).flag("changed"))
            final class Capture {
                var sidebar: [UInt32] = []
                var manager: [UInt32] = []
            }
            let facts = Capture()
            let context = Unmanaged.passUnretained(facts).toOpaque()
            try XCTUnwrap(owner.rawSnapshot).visitDesktopRows(
                { context, kind, _, _, _, _, _, _, flags in
                    if kind == 4, let context {
                        Unmanaged<Capture>.fromOpaque(context).takeUnretainedValue().sidebar.append(flags)
                    }
                }, context: context)
            var revision: UInt64 = 0
            var rows: UInt64 = 0
            let result = visitDesktopSpacesManager(
                Unmanaged.passUnretained(owner).toOpaque(), nil, context,
                { _, _, _, _, _, _, _, _, _ in },
                { context, kind, _, _, _, _, _, _, _, _, _, flags, _, _ in
                    if kind == 4, let context {
                        Unmanaged<Capture>.fromOpaque(context).takeUnretainedValue().manager.append(flags)
                    }
                }, { _, _, _, _, _ in }, { _, _, _, _, _, _, _ in }, &revision, &rows)
            XCTAssertEqual(result, WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(facts.sidebar.count, 1)
            XCTAssertEqual(facts.manager.count, 3)
            for flags in facts.sidebar + facts.manager {
                XCTAssertNotEqual(flags & (1 << 16), 0)
                XCTAssertEqual(flags & ((1 << 11) | (1 << 12)), 0)
            }
        }
    }

    func testEmptySourceDetachedIneligibleAndFailedSave() throws {
        try withWorkspace { owner, original, _, file in
            let current = original.selectedSpaceID
            XCTAssertFalse(try request(owner, detached: true, source: current, enabled: true).flag("available"))
            XCTAssertFalse(try request(owner).flag("enabled"))
            try owner.mutate { workspace in
                workspace.spaces[0].tabs[0].pinnedURL = URL(fileURLWithPath: "/tmp/local-only")
            }
            XCTAssertFalse(try request(owner, source: current, enabled: true).flag("available"))
            try owner.mutate { $0.spaces[0].tabs = [] }
            XCTAssertTrue(try request(owner, source: current, enabled: true).flag("changed"))
            let empty = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertTrue(empty.spaces.allSatisfy { !$0.tabs.contains(where: \.isEssential) })
            try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("saved"))
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            let failure = try request(owner, source: current, enabled: false)
            XCTAssertTrue(failure.flag("enabled"))
            XCTAssertFalse(failure.flag("changed"))
            XCTAssertFalse(failure.string("error").isEmpty)
            XCTAssertEqual(owner.rawSnapshot, empty)
        }
    }
}
