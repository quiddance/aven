import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class SpaceProfileUnloadTests: XCTestCase {
    private func withSpace(
        mixed: Bool, inactive: Bool = false, _ body: (DesktopWorkspace, Workspace, URL) throws -> Void
    ) throws {
        var model = Workspace()
        let space = model.selectedSpaceID
        let profile = model.spaces[0].profileID
        model.profiles.append(AvenProfile(name: "Destination"))
        if mixed {
            let address = try XCTUnwrap(URL(string: "https://ordinary.example.test/"))
            _ = model.appendNavigationTab(address, profileID: nil, inSpace: 0)
            _ = model.appendNavigationTab(address.appendingPathComponent("bound"), profileID: profile, inSpace: 0)
        }
        let source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(model.configureLiveFolder(source, inSpace: space))
        let url = try XCTUnwrap(URL(string: "https://github.com/example/private/pull/42"))
        XCTAssertTrue(
            model.refreshLiveFolder(
                folder, inSpace: space, revision: source.revision,
                items: [LiveFolderItem(key: "42", url: url, title: "Private review")], openTabs: []))
        let managed = try XCTUnwrap(model.spaces[0].tabs.last?.id)
        model.spaces[0].selectedTabID = managed
        if mixed {
            let first = model.spaces[0].tabs[0].id
            XCTAssertTrue(
                model.spaces[0].applySplit([first, managed], layout: .sideBySide, focus: managed, beside: nil))
        }
        if inactive {
            let other = AvenSpace(name: "Foreground", profileID: profile)
            model.spaces.append(other)
            model.selectedSpaceID = other.id
        }
        try model.validate()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(model).write(to: file)
        func exercise() throws -> Workspace {
            let owner = try DesktopWorkspace(path: file.path, supportsProtection: true)
            try owner.enableProtection()
            try body(owner, XCTUnwrap(owner.rawSnapshot), file)
            return try XCTUnwrap(owner.rawSnapshot)
        }
        let expected = try exercise()
        let restarted = try DesktopWorkspace(path: file.path, supportsProtection: true)
        XCTAssertEqual(restarted.rawSnapshot, expected)
    }

    func testMixedInactiveSpaceVisitorAndDurableCommitExcludeManagedDataAndPreserveBinding() throws {
        try withSpace(mixed: true, inactive: true) { owner, original, file in
            let space = original.spaces[0]
            let target = original.profiles[1]
            let managed = space.tabs[2]
            var ticket: UInt64 = 0
            typealias Row = (previous: String, next: String, address: String, profile: String)
            var rows: [Row] = []
            func change(_ phase: Int32) -> Int32 {
                rows.removeAll()
                return withUnsafeMutablePointer(to: &rows) { sink in
                    changeWorkspaceSpaceProfileInManager(
                        Unmanaged.passUnretained(owner).toOpaque(), nil, phase, space.id.uuidString,
                        space.profileID.uuidString, target.id.uuidString, nil, nil, &ticket, sink,
                        { context, previous, next, address, profile in
                            context?.assumingMemoryBound(to: [Row].self).pointee.append(
                                (
                                    String(cString: previous), String(cString: next), String(cString: address),
                                    String(cString: profile)
                                ))
                        }, nil)
                }
            }
            XCTAssertEqual(change(0), WorkspaceStatus.unsupported.rawValue)
            XCTAssertEqual(ticket, 0)
            XCTAssertEqual(change(3), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(rows.map(\.previous), ["", space.tabs[0].id.uuidString, managed.id.uuidString])
            let next = try XCTUnwrap(UUID(uuidString: rows[1].next))
            XCTAssertEqual(rows[2].next, "")
            XCTAssertEqual(rows[2].address, managed.url.absoluteString)
            XCTAssertTrue(rows.allSatisfy { $0.profile == target.id.uuidString })
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(change(1), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(ticket, 0)
            XCTAssertEqual(rows.map(\.next), ["", next.uuidString, ""])
            var saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(saved, owner.rawSnapshot)
            XCTAssertEqual(saved.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(saved.spaces[0].profileID, target.id)
            XCTAssertEqual(saved.spaces[0].tabs.map(\.id), [next, space.tabs[1].id])
            XCTAssertEqual(saved.spaces[0].tabs[1], space.tabs[1])
            XCTAssertTrue(saved.spaces[0].splits.isEmpty)
            XCTAssertTrue(saved.spaces[0].folders.isEmpty)
            XCTAssertEqual(saved.profiles, original.profiles)
            let folder = try XCTUnwrap(space.folders.first)
            XCTAssertFalse(
                saved.refreshLiveFolder(
                    folder.id, inSpace: space.id, revision: try XCTUnwrap(folder.live?.revision),
                    items: [try XCTUnwrap(managed.liveItem)], openTabs: []))
            XCTAssertEqual(saved, owner.rawSnapshot)
        }
    }

    func testAllManagedRetirementHasNoReplacementAndFailedSaveLeavesOwnerUntouched() throws {
        try withSpace(mixed: false) { owner, original, file in
            let space = original.spaces[0]
            var ticket: UInt64 = 0
            func change(_ operation: Int32) throws {
                try owner.changeSpaceProfile(
                    operation: operation, from: nil, space: space.id, sourceProfile: space.profileID,
                    targetProfile: original.profiles[1].id, name: "", icon: nil, ticket: &ticket
                ) { _, rows in
                    XCTAssertEqual(rows.map { $0.0 }, [space.tabs[0].id])
                    XCTAssertNil(rows.first?.1)
                }
            }
            try change(0)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertThrowsError(try change(1))
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertThrowsError(try change(1))
            try FileManager.default.removeItem(at: file)
            try JSONEncoder().encode(original).write(to: file)
            ticket = 0
            try change(0)
            try change(1)
            let result = try XCTUnwrap(owner.rawSnapshot?.spaces.first)
            XCTAssertEqual(result.profileID, original.profiles[1].id)
            XCTAssertTrue(result.tabs.isEmpty)
            XCTAssertNil(result.selectedTabID)
        }
    }

    func testChildLateVetoClosedOwnerAndStaleRevisionCannotCommit() throws {
        try withSpace(mixed: true) { owner, original, file in
            let space = original.spaces[0]
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let before = try Data(contentsOf: file)
            var ticket: UInt64 = 0
            func change(_ operation: Int32, in window: DesktopRegularWindow?) throws {
                try owner.changeSpaceProfile(
                    operation: operation, from: window, space: space.id, sourceProfile: space.profileID,
                    targetProfile: original.profiles[1].id, name: "", icon: nil, ticket: &ticket
                ) { _, rows in
                    XCTAssertEqual(rows.count, 2)
                    XCTAssertNotNil(rows.first?.1)
                    XCTAssertNil(rows.last?.1)
                }
            }
            try change(0, in: child)
            var consent = ClosePreflight(pageCount: 2)
            XCTAssertTrue(consent.receive(true, at: 0))
            XCTAssertTrue(consent.receive(false, at: 1))
            XCTAssertEqual(consent.next, .finished(false))
            try change(2, in: child)
            XCTAssertThrowsError(try change(1, in: child))
            try change(0, in: child)
            XCTAssertThrowsError(try change(1, in: nil))
            owner.closeRegularWindow(child.id)
            XCTAssertThrowsError(try change(1, in: child))
            XCTAssertEqual(owner.rawSnapshot, original)
            XCTAssertEqual(try Data(contentsOf: file), before)
            ticket = 0
            try change(0, in: nil)
            try owner.mutate { $0.spaces[0].name = "Changed elsewhere" }
            XCTAssertThrowsError(try change(1, in: nil))
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs, space.tabs)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].profileID, space.profileID)
        }
    }

    #if !os(Windows)
        func testAllManagedProtectionRequiresDetachAwarePrepareBeforeAuthentication() throws {
            try withSpace(mixed: false) { owner, original, _ in
                let space = original.spaces[0]
                var ticket: UInt64 = 0
                var retired: [String] = []
                func protect(_ phase: Int32) -> Int32 {
                    withUnsafeMutablePointer(to: &retired) { sink in
                        changeDesktopSpace(
                            Unmanaged.passUnretained(owner).toOpaque(), nil, phase,
                            DesktopSpaceChangeOperation.protectSpace.rawValue, space.id.uuidString,
                            "", 0, 2, nil, nil, nil, nil, 0, &ticket, 0, sink,
                            { context, _, _, _, _, _, previous, next, _, _ in
                                guard previous.pointee != 0 else { return }
                                XCTAssertEqual(String(cString: next), "")
                                context?.assumingMemoryBound(to: [String].self).pointee.append(
                                    String(cString: previous))
                            }, nil)
                    }
                }
                XCTAssertEqual(protect(0), WorkspaceStatus.unsupported.rawValue)
                XCTAssertEqual(ticket, 0)
                XCTAssertNil(owner.spaceAuthentication)
                XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
                XCTAssertEqual(protect(3), WorkspaceStatus.ok.rawValue)
                XCTAssertNotEqual(ticket, 0)
                XCTAssertEqual(retired, [space.tabs[0].id.uuidString])
                XCTAssertEqual(protect(2), WorkspaceStatus.ok.rawValue)
                XCTAssertNil(owner.spaceAuthentication)
                XCTAssertEqual(owner.rawSnapshot, original)
            }
        }

        func testPrivateEnrollmentAlsoProtectsRetiringManagedRows() throws {
            try withSpace(mixed: true) { owner, original, _ in
                let space = original.spaces[0]
                let plan = try owner.prepareSpaceChange(
                    in: nil, operation: .protectSpace, space: space.id, name: "", method: .password)
                XCTAssertEqual(plan.retiring, space.tabs.map(\.id))
                XCTAssertEqual(plan.detachedLiveFolderTabs, [space.tabs[2].id])
                XCTAssertEqual(plan.replacements.count, 2)
                _ = try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
                XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.count, 2)
                XCTAssertTrue(owner.rawSnapshot?.spaces[0].folders.isEmpty == true)
            }
        }
    #endif
}
