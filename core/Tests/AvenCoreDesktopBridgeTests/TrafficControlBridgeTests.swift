import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class TrafficControlBridgeTests: XCTestCase {
    private final class Probe {
        var valid = false
        var fallback = ""
        var preview = ""
        var testURL = ""
        var unavailable = ""
        var rules: [(id: String, pattern: String, space: String)] = []
        var spaces: [String] = []
        var destination: (kind: Int32, space: String, profile: String, available: Bool)?
        var draft: UnsafeMutableRawPointer?
        var reentry: Int32?
    }

    private static let state: DesktopTrafficStateVisitor = { context, fallback, testURL, preview, unavailable, valid in
        let probe = Unmanaged<Probe>.fromOpaque(context!).takeUnretainedValue()
        probe.valid = valid != 0
        probe.fallback = String(cString: fallback)
        probe.preview = String(cString: preview)
        probe.testURL = String(cString: testURL)
        probe.unavailable = String(cString: unavailable)
        if let draft = probe.draft { probe.reentry = editDesktopTrafficControl(draft, 0, nil, nil) }
    }
    private static let space: DesktopTrafficSpaceVisitor = { context, id, _, _, _ in
        Unmanaged<Probe>.fromOpaque(context!).takeUnretainedValue().spaces.append(String(cString: id))
    }
    private static let rule: DesktopTrafficRuleVisitor = { context, id, _, pattern, space, _ in
        Unmanaged<Probe>.fromOpaque(context!).takeUnretainedValue().rules.append(
            (String(cString: id), String(cString: pattern), String(cString: space)))
    }
    private static let destination: DesktopExternalDestinationVisitor = { context, kind, space, profile, available in
        Unmanaged<Probe>.fromOpaque(context!).takeUnretainedValue().destination =
            (kind, String(cString: space), String(cString: profile), available != 0)
    }

    private func withWorkspace(
        configure: (inout Workspace) -> Void = { _ in },
        _ body: (DesktopWorkspace, URL) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let profile = AvenProfile(name: "Work")
        workspace.profiles.append(profile)
        workspace.spaces.append(AvenSpace(name: "Work", profileID: profile.id))
        configure(&workspace)
        #if os(Windows)
            if let space = workspace.spaces.first(where: { $0.protection != nil }) {
                // Exercise a retained private rule like WindowsEncryptedStorageTests.
                // Only the sealed workspace goes to disk. No real mount is involved.
                let id = space.id
                XCTAssertTrue(
                    workspace.setSpaceProtection(.password, space: id, profile: space.profileID, storageVersion: 2))
                workspace.unsealedSpaces.insert(id)
                let payload = try ProtectedSpacePayload(workspace: workspace, space: id)
                let identity = try XCTUnwrap(ProtectedSpaceIdentity(payload.space))
                let sealed = try workspace.sealingSpaces([id])
                try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true).write(to: path)
                let owner = try DesktopWorkspace(path: path.path, supportsProtection: true, encrypted: true)
                try owner.enableProtection()
                try owner.enableWindowsCustosStorageV2()
                let storage = try XCTUnwrap(owner.file.encryptedStorage)
                storage.rememberVerifiedPayload(payload)
                try storage.retainWithdrawnPayload(payload, identity: identity)
                try owner.mutate(in: owner.primaryWindowID, changingProtection: id) { $0 = workspace }
                let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
                XCTAssertTrue(saved.preferences?.trafficRules.isEmpty != false)
                try body(owner, path)
                return
            }
        #endif
        try JSONEncoder().encode(workspace).write(to: path)
        try body(DesktopWorkspace(path: path.path, supportsProtection: true), path)
    }

    private func read(_ draft: UnsafeMutableRawPointer) throws -> Probe {
        let probe = Probe()
        probe.draft = draft
        XCTAssertEqual(
            visitDesktopTrafficControl(
                draft, Unmanaged.passUnretained(probe).toOpaque(), Self.state, Self.space, Self.rule), 1)
        XCTAssertEqual(probe.reentry, 0)
        return probe
    }

    @discardableResult
    private func edit(_ draft: UnsafeMutableRawPointer, _ action: Int32, _ id: String = "", _ value: String = "")
        -> Int32
    {
        id.withCString { id in value.withCString { editDesktopTrafficControl(draft, action, id, $0) } }
    }

    func testDraftCancelAndSavePreserveOtherPreferencesAndPersistOrderedRules() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: path)
            let draft = try XCTUnwrap(openDesktopTrafficControl(handle, nil))
            XCTAssertEqual(edit(draft, 0), 1)
            let id = try XCTUnwrap(try read(draft).rules.first?.id)
            XCTAssertFalse(try read(draft).valid)
            XCTAssertEqual(edit(draft, 6, id, "example.test"), 1)
            XCTAssertEqual(edit(draft, 5, id, "0"), 1)
            XCTAssertEqual(edit(draft, 8, "", "current"), 1)
            XCTAssertEqual(try Data(contentsOf: path), before)
            closeDesktopTrafficControl(draft)
            XCTAssertEqual(try Data(contentsOf: path), before)

            let saved = try XCTUnwrap(openDesktopTrafficControl(handle, nil))
            defer { closeDesktopTrafficControl(saved) }
            XCTAssertTrue(try read(saved).rules.isEmpty)
            XCTAssertEqual(edit(saved, 0), 1)
            let first = try XCTUnwrap(try read(saved).rules.first?.id)
            XCTAssertEqual(edit(saved, 6, first, "first"), 1)
            XCTAssertEqual(edit(saved, 0), 1)
            let second = try XCTUnwrap(try read(saved).rules.last?.id)
            XCTAssertEqual(edit(saved, 6, second, "second"), 1)
            XCTAssertEqual(edit(saved, 2, second), 1)
            XCTAssertEqual(edit(saved, 8, "", "current"), 1)
            try owner.mutate {
                $0.preferences = BrowserPreferences(); $0.preferences?.showFullURL = true
            }
            XCTAssertEqual(saveDesktopTrafficControl(saved, nil), 0)
            let reopened = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertEqual(reopened.preferences?.trafficRules.map(\.pattern), ["second", "first"])
            XCTAssertEqual(reopened.preferences?.showFullURL, true)
            XCTAssertEqual(reopened.preferences?.externalLinksInGlance, false)
        }
    }

    func testDisabledBlankAndDeletedNamedFallbackRefuseSaveWithoutDiscardingDraft() throws {
        try withWorkspace { owner, path in
            let draft = try XCTUnwrap(openDesktopTrafficControl(Unmanaged.passUnretained(owner).toOpaque(), nil))
            defer { closeDesktopTrafficControl(draft) }
            XCTAssertEqual(edit(draft, 0), 1)
            let id = try XCTUnwrap(try read(draft).rules.first?.id)
            XCTAssertEqual(edit(draft, 4, id, "0"), 1)
            XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            XCTAssertEqual(edit(draft, 6, id, "kept"), 1)
            let other = try XCTUnwrap(owner.snapshot?.spaces.last?.id.uuidString)
            XCTAssertEqual(edit(draft, 8, "", other), 1)
            try owner.mutate { $0.spaces.removeLast() }
            let before = try Data(contentsOf: path)
            XCTAssertFalse(try read(draft).valid)
            XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(try read(draft).rules.first?.pattern, "kept")
            XCTAssertEqual(edit(draft, 8, "", "current"), 1)
            XCTAssertEqual(saveDesktopTrafficControl(draft, nil), 0)
        }
    }

    func testRoutingUsesExactRuleSpaceAndProfileAndDoesNotMutateOrAcceptNonWeb() throws {
        try withWorkspace { owner, path in
            let other = try XCTUnwrap(owner.snapshot?.spaces.last)
            try owner.mutate {
                $0.preferences = BrowserPreferences()
                $0.preferences?.trafficRules = [TrafficRule(pattern: "example", spaceID: other.id)]
            }
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: path)
            let probe = Probe()
            let context = Unmanaged.passUnretained(probe).toOpaque()
            XCTAssertEqual(
                "https://example.test/".withCString {
                    desktopExternalDestination(handle, nil, $0, 1, context, Self.destination)
                }, 1)
            XCTAssertEqual(probe.destination?.kind, 0)
            XCTAssertEqual(probe.destination?.space, other.id.uuidString)
            XCTAssertEqual(probe.destination?.profile, other.profileID.uuidString)
            XCTAssertEqual(probe.destination?.available, true)
            for address in ["file:///example", "javascript:alert(1)", "about:blank", "https://"] {
                XCTAssertEqual(
                    address.withCString {
                        desktopExternalDestination(handle, nil, $0, 0, context, Self.destination)
                    }, 0)
            }
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testRegisteredChildCurrentSpaceIsIndependentAndRetiredChildRefuses() throws {
        try withWorkspace { owner, _ in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let original = try XCTUnwrap(owner.snapshot?.selectedSpaceID)
            let other = try XCTUnwrap(owner.snapshot?.spaces.last?.id)
            let child = try XCTUnwrap(openDesktopRegularWindow(handle, nil))
            defer { closeDesktopRegularWindow(child) }
            XCTAssertEqual(
                other.uuidString.withCString {
                    selectDesktopRegularWindow(child, Action.selectSpace.rawValue, $0, nil)
                }, 0)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original)
            let draft = try XCTUnwrap(openDesktopTrafficControl(handle, child))
            defer { closeDesktopTrafficControl(draft) }
            XCTAssertEqual(edit(draft, 0), 1)
            let row = try XCTUnwrap(try read(draft).rules.first)
            XCTAssertEqual(row.space, other.uuidString)
            XCTAssertEqual(edit(draft, 6, row.id, "not-a-match"), 1)
            XCTAssertEqual(edit(draft, 8, "", "current"), 1)
            XCTAssertEqual(saveDesktopTrafficControl(draft, nil), 0)
            let probe = Probe()
            let context = Unmanaged.passUnretained(probe).toOpaque()
            XCTAssertEqual(
                "https://example.test/".withCString {
                    desktopExternalDestination(handle, child, $0, 0, context, Self.destination)
                }, 1)
            XCTAssertEqual(probe.destination?.space, other.uuidString)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original)
            let id = DesktopRegularWindow.fromHandle(child).id
            owner.closeRegularWindow(id)
            XCTAssertEqual(edit(draft, 0), 0)
            XCTAssertEqual(visitDesktopTrafficControl(draft, context, Self.state, Self.space, Self.rule), 0)
            XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            XCTAssertEqual(
                "https://example.test/".withCString {
                    desktopExternalDestination(handle, child, $0, 0, context, Self.destination)
                }, 0)
        }
    }

    func testLockedRulePreservesExactTargetAndNeverFallsThroughToGlance() throws {
        try withWorkspace(configure: { workspace in
            workspace.version = 2
            workspace.spaces[1].protection = .init(method: .password)
            var preferences = BrowserPreferences()
            preferences.externalLinksInGlance = true
            preferences.trafficRules = [TrafficRule(pattern: "example", spaceID: workspace.spaces[1].id)]
            workspace.preferences = preferences
        }) { owner, path in
            let target = try XCTUnwrap(owner.rawSnapshot?.spaces[1])
            let before = try Data(contentsOf: path)
            let probe = Probe()
            XCTAssertEqual(
                "https://example.test/".withCString {
                    desktopExternalDestination(
                        Unmanaged.passUnretained(owner).toOpaque(), nil, $0, 1,
                        Unmanaged.passUnretained(probe).toOpaque(), Self.destination)
                }, 1)
            XCTAssertEqual(probe.destination?.kind, 0)
            XCTAssertEqual(probe.destination?.space, target.id.uuidString)
            XCTAssertEqual(probe.destination?.profile, target.profileID.uuidString)
            XCTAssertEqual(probe.destination?.available, false)
            let draft = try XCTUnwrap(openDesktopTrafficControl(Unmanaged.passUnretained(owner).toOpaque(), nil))
            defer { closeDesktopTrafficControl(draft) }
            let hidden = try read(draft)
            XCTAssertEqual(hidden.unavailable, "Unlock protected Spaces to edit Traffic Control.")
            XCTAssertTrue(hidden.rules.isEmpty)
            XCTAssertTrue(hidden.spaces.isEmpty)
            XCTAssertFalse(hidden.valid)
            XCTAssertEqual(edit(draft, 0), 0)
            XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testExternalPagePreparesWebsiteProfileThenCommitsOnlyExactLivePolicy() throws {
        try withWorkspace { owner, path in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let space = try XCTUnwrap(owner.snapshot?.spaces.first)
            let website = try XCTUnwrap(owner.snapshot?.profiles.last?.id)
            try owner.mutate { $0.websiteProfiles = ["example.test": website] }
            func page(_ ready: String = "", commit: Int32 = 0) -> String? {
                "https://example.test/".withCString { url in
                    space.id.uuidString.withCString { target in
                        space.profileID.uuidString.withCString { profile in
                            ready.withCString {
                                let value = desktopExternalPage(handle, nil, url, target, profile, $0, commit, nil, nil)
                                defer { disposeString(value) }
                                return value.map { String(cString: $0) }
                            }
                        }
                    }
                }
            }
            let before = try Data(contentsOf: path)
            XCTAssertEqual(page(), website.uuidString)
            XCTAssertEqual(try Data(contentsOf: path), before)
            let tab = try XCTUnwrap(page(website.uuidString, commit: 1).flatMap(UUID.init(uuidString:)))
            XCTAssertEqual(owner.snapshot?.spaces.first?.selectedTabID, tab)
            XCTAssertEqual(owner.snapshot?.spaces.first?.tabs.first?.profileID, website)
            try owner.mutate { $0.websiteProfiles = nil }
            let after = try Data(contentsOf: path)
            XCTAssertNil(page(website.uuidString, commit: 1))
            XCTAssertEqual(try Data(contentsOf: path), after)
        }
    }

    func testLockDuringAnOpenDraftImmediatelyHidesRulesAndRequiresReopen() throws {
        try withWorkspace(configure: { workspace in
            workspace.version = 2
            workspace.spaces[1].protection = .init(method: .password)
            var preferences = BrowserPreferences()
            preferences.trafficRules = [TrafficRule(pattern: "protected-pattern", spaceID: workspace.spaces[1].id)]
            workspace.preferences = preferences
        }) { owner, path in
            let workspace = try XCTUnwrap(owner.rawSnapshot)
            let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[1]))
            XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
            let draft = try XCTUnwrap(openDesktopTrafficControl(Unmanaged.passUnretained(owner).toOpaque(), nil))
            defer { closeDesktopTrafficControl(draft) }
            XCTAssertEqual(try read(draft).rules.first?.pattern, "protected-pattern")
            let before = try Data(contentsOf: path)
            owner.protectedAccess.lock(identity.space)
            XCTAssertTrue(try read(draft).rules.isEmpty)
            XCTAssertEqual(edit(draft, 0), 0)
            XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
            XCTAssertFalse(try read(draft).unavailable.isEmpty)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testLockHidesUnsavedDestinationsAndTestInputBeforeAnySavedRuleExists() throws {
        try withWorkspace(configure: { workspace in
            workspace.version = 2
            workspace.spaces[1].protection = .init(method: .password)
        }) { owner, path in
            let workspace = try XCTUnwrap(owner.rawSnapshot)
            let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[1]))
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let before = try Data(contentsOf: path)
            let target = identity.space.uuidString
            for action: Int32 in [7, 8] {
                XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
                let draft = try XCTUnwrap(openDesktopTrafficControl(handle, nil))
                defer { closeDesktopTrafficControl(draft) }
                XCTAssertEqual(edit(draft, 0), 1)
                let id = try XCTUnwrap(try read(draft).rules.first?.id)
                XCTAssertEqual(edit(draft, 6, id, "secret"), 1)
                XCTAssertEqual(edit(draft, action, id, target), 1)
                XCTAssertEqual(edit(draft, 9, "", "https://secret.test/"), 1)
                XCTAssertTrue(try read(draft).valid)
                owner.protectedAccess.lock(identity.space)
                let hidden = try read(draft)
                XCTAssertFalse(hidden.unavailable.isEmpty)
                XCTAssertTrue(hidden.rules.isEmpty)
                XCTAssertTrue(hidden.spaces.isEmpty)
                XCTAssertTrue(hidden.testURL.isEmpty)
                XCTAssertTrue(hidden.preview.isEmpty)
                XCTAssertTrue(hidden.fallback.isEmpty)
                XCTAssertFalse(hidden.valid)
                XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            }
            let locked = try XCTUnwrap(openDesktopTrafficControl(handle, nil))
            defer { closeDesktopTrafficControl(locked) }
            XCTAssertFalse(try read(locked).spaces.contains(target))
            XCTAssertEqual(edit(locked, 8, "", target), 0)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testStaleDraftCannotReplaceRulesRestoredWhileOpen() throws {
        try withWorkspace { owner, path in
            let draft = try XCTUnwrap(openDesktopTrafficControl(Unmanaged.passUnretained(owner).toOpaque(), nil))
            defer { closeDesktopTrafficControl(draft) }
            let target = try XCTUnwrap(owner.snapshot?.spaces.last?.id)
            try owner.mutate {
                $0.preferences = BrowserPreferences()
                $0.preferences?.trafficRules = [TrafficRule(pattern: "restored", spaceID: target)]
            }
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(saveDesktopTrafficControl(draft, nil), 0)
            XCTAssertFalse(try read(draft).unavailable.isEmpty)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testOverlappingRulesPreviewAndOpenTheSameSpaceWithExactHostAssignmentAfterRestart() throws {
        try withWorkspace { owner, path in
            let current = try XCTUnwrap(owner.snapshot?.spaces.first)
            let other = try XCTUnwrap(owner.snapshot?.spaces.last)
            try owner.mutate {
                var host = TrafficRule(pattern: "example.test", spaceID: current.id)
                host.match = .host
                var disabled = TrafficRule(pattern: "example", spaceID: other.id)
                disabled.enabled = false
                $0.preferences = BrowserPreferences()
                $0.preferences?.trafficRules = [disabled, host, TrafficRule(pattern: "example", spaceID: other.id)]
                $0.websiteProfiles = ["example.test": other.profileID]
            }
            let cold = path.deletingLastPathComponent().appendingPathComponent("restart.json")
            try FileManager.default.copyItem(at: path, to: cold)
            for session in [owner, try DesktopWorkspace(path: cold.path, supportsProtection: true)] {
                let handle = Unmanaged.passUnretained(session).toOpaque()
                let draft = try XCTUnwrap(openDesktopTrafficControl(handle, nil))
                defer { closeDesktopTrafficControl(draft) }
                for (url, expected) in [("https://example.test/", other), ("https://sub.example.test/", current)] {
                    XCTAssertEqual(edit(draft, 9, "", url), 1)
                    XCTAssertEqual(try read(draft).preview, current.name)
                    let probe = Probe()
                    let context = Unmanaged.passUnretained(probe).toOpaque()
                    XCTAssertEqual(desktopExternalDestination(handle, nil, url, 1, context, Self.destination), 1)
                    let route = try XCTUnwrap(probe.destination)
                    XCTAssertEqual(route.space, current.id.uuidString)
                    XCTAssertEqual(route.profile, current.profileID.uuidString)
                    XCTAssertTrue(route.available)
                    func open(_ ready: String, commit: Int32) -> String? {
                        let result = desktopExternalPage(
                            handle, nil, url, route.space, route.profile, ready, commit, nil, nil)
                        defer { disposeString(result) }
                        return result.map { String(cString: $0) }
                    }
                    let ready = try XCTUnwrap(open("", commit: 0))
                    XCTAssertEqual(ready, expected.profileID.uuidString)
                    let tab = try XCTUnwrap(open(ready, commit: 1).flatMap(UUID.init(uuidString:)))
                    XCTAssertEqual(session.snapshot?.spaces.first?.selectedTabID, tab)
                    XCTAssertEqual(session.snapshot?.profile(forTab: tab), expected.profileID)
                }
            }
        }
    }

    func testExternalGlanceAllowsWebsiteProfileButRefusesChangedDestination() throws {
        try withWorkspace { owner, _ in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let website = try XCTUnwrap(owner.snapshot?.profiles.last?.id)
            try owner.mutate { $0.websiteProfiles = ["example.test": website] }
            let page = UUID().uuidString
            func begin() -> String? {
                "https://example.test/".withCString { url in
                    website.uuidString.withCString { profile in
                        page.withCString {
                            let value = beginDesktopExternalGlance(handle, nil, url, profile, $0, 0)
                            defer { disposeString(value) }
                            return value.map { String(cString: $0) }
                        }
                    }
                }
            }
            let id = try XCTUnwrap(begin())
            XCTAssertEqual(
                id.withCString { glance in
                    page.withCString { discardWorkspaceGlance(handle, glance, $0) }
                }, 1)
            try owner.mutate {
                var preferences = BrowserPreferences()
                preferences.trafficRules = [TrafficRule(pattern: "example", spaceID: $0.spaces[0].id)]
                $0.preferences = preferences
            }
            XCTAssertNil(begin())
        }
    }

    func testGlanceProtectedPromotionIgnoresPublicBindingAndRequiresFreshAccess() throws {
        try withWorkspace(configure: { workspace in
            workspace.version = 2
            workspace.spaces[1].protection = .init(method: .password)
            XCTAssertTrue(
                workspace.setWebsiteProfile(workspace.profiles[0].id, for: "draft.owned.test", isPrivate: false))
        }) { owner, path in
            let workspace = try XCTUnwrap(owner.rawSnapshot)
            let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[1]))
            let url = try XCTUnwrap(URL(string: "https://draft.owned.test/"))
            try owner.enableProtection()
            let profile = workspace.spaces[1].profileID
            let page = UUID()
            XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
            owner.protectedAccessChanged()
            let id = try XCTUnwrap(
                owner.beginGlance(from: nil, profile: profile, page: page, independent: true, externalURL: url))
            XCTAssertTrue(owner.glances.update(id, page: page, navigation: .init(url: url, title: "Draft")))
            let before = try Data(contentsOf: path)
            var global: UInt64 = 0
            var rows: UInt64 = 0
            var navigation: UInt64 = 0
            func promote(_ prepared: String?) throws -> String {
                try owner.promoteGlance(
                    id, page: page, profile: profile, from: nil, to: identity.space, preparedURL: prepared,
                    workspaceRevision: &global, rowsRevision: &rows, navigationRevision: &navigation)
            }
            let prepared = try promote(nil)
            owner.protectedAccess.lock(identity.space)
            owner.protectedAccessChanged()
            XCTAssertThrowsError(try promote(prepared))
            XCTAssertThrowsError(try promote(nil))
            XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
            owner.protectedAccessChanged()
            XCTAssertThrowsError(try promote(prepared))
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
            XCTAssertEqual(try Data(contentsOf: path), before)
            let retry = try promote(nil)
            XCTAssertEqual(retry, url.absoluteString)
            #if os(Windows)
                // This fixture retains a withdrawn payload without a writable mount.
                XCTAssertThrowsError(try promote(retry))
                XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
            #else
                XCTAssertEqual(try promote(retry), id.uuidString)
                XCTAssertNil(owner.glances.openContext(for: id, page: page))
                XCTAssertEqual(owner.rawSnapshot?.spaces[1].selectedTabID, id)
            #endif
        }
    }

    func testGlanceCrossProfileConsentInvalidAfterDestinationLocks() throws {
        try withWorkspace(configure: { workspace in
            workspace.version = 2
            workspace.spaces[1].protection = .init(method: .password)
        }) { owner, path in
            try owner.enableProtection()
            let workspace = try XCTUnwrap(owner.rawSnapshot)
            let identity = try XCTUnwrap(ProtectedSpaceIdentity(workspace.spaces[1]))
            let url = try XCTUnwrap(URL(string: "https://draft.owned.test/"))
            let profile = workspace.spaces[0].profileID
            let page = UUID()
            let id = try XCTUnwrap(
                owner.beginGlance(from: nil, profile: profile, page: page, independent: true, externalURL: url))
            XCTAssertTrue(owner.glances.update(id, page: page, navigation: .init(url: url, title: "Draft")))
            let before = try Data(contentsOf: path)
            func plan() -> DesktopGlanceReload? {
                DesktopGlanceReload(owner: owner, source: id, page: page, profile: profile, space: identity.space)
            }
            XCTAssertNil(plan())
            XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
            owner.protectedAccessChanged()
            let pending = try XCTUnwrap(plan())
            owner.protectedAccess.lock(identity.space)
            owner.protectedAccessChanged()
            XCTAssertFalse(pending.sourceValid())
            XCTAssertThrowsError(try pending.save(in: nil))
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
            owner.protectedAccessChanged()
            XCTAssertFalse(pending.sourceValid())
            let retry = try XCTUnwrap(plan())
            XCTAssertTrue(retry.sourceValid())
            #if !os(Windows)
                // The Windows test fixture has a withdrawn vault and no writable mount.
                let saved = try retry.save(in: nil)
                XCTAssertTrue(retry.ready())
                owner.protectedAccess.lock(identity.space)
                owner.protectedAccessChanged()
                XCTAssertFalse(retry.ready())
                XCTAssertTrue(owner.protectedAccess.grant(identity, in: workspace))
                owner.protectedAccessChanged()
                XCTAssertFalse(retry.ready())
                XCTAssertNotNil(owner.rawSnapshot?.tabLocation(saved))
                XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
            #endif
        }
    }

    func testExternalIndependentGlanceCanCloseAndPromoteAfterSourceWindowRetires() throws {
        try withWorkspace { owner, _ in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let profile = try XCTUnwrap(owner.snapshot?.profiles.first?.id)
            let space = try XCTUnwrap(owner.snapshot?.spaces.first?.id)
            let child = try XCTUnwrap(openDesktopRegularWindow(handle, nil))
            let page = UUID()
            let address = "https://independent.test/"
            let result = address.withCString { url in
                profile.uuidString.withCString { profile in
                    page.uuidString.withCString { beginDesktopExternalGlance(handle, child, url, profile, $0, 0) }
                }
            }
            let id = try XCTUnwrap(result.flatMap { UUID(uuidString: String(cString: $0)) })
            disposeString(result)
            closeDesktopRegularWindow(child)
            XCTAssertEqual(
                address.withCString { url in
                    id.uuidString.withCString { id in
                        page.uuidString.withCString { page in
                            profile.uuidString.withCString { checkWorkspaceGlanceNavigation(handle, id, page, $0, url) }
                        }
                    }
                }, 1)
            XCTAssertTrue(
                owner.glances.update(
                    id, page: page,
                    navigation: .init(
                        url: try XCTUnwrap(URL(string: address)), title: "Independent")))
            let close = try XCTUnwrap(owner.glances.requestClose(id, page: page))
            XCTAssertTrue(owner.glances.finishClose(id, page: page, token: close, closed: false))
            var global: UInt64 = 0
            var rows: UInt64 = 0
            var navigation: UInt64 = 0
            let prepared = try owner.promoteGlance(
                id, page: page, profile: profile, from: nil, to: space, preparedURL: nil,
                workspaceRevision: &global, rowsRevision: &rows, navigationRevision: &navigation)
            let tab = try owner.promoteGlance(
                id, page: page, profile: profile, from: nil, to: space, preparedURL: prepared,
                workspaceRevision: &global, rowsRevision: &rows, navigationRevision: &navigation)
            XCTAssertEqual(owner.snapshot?.spaces.first?.selectedTabID?.uuidString, tab)
            XCTAssertEqual(owner.snapshot?.spaces.first?.tabs.first?.url.absoluteString, address)
        }
    }
}
