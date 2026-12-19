import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfileSettingsTests: XCTestCase {
    func testPinsRequireAnAvailableActionAndAnAccessibleProfile() throws {
        try withWorkspace { owner, _ in
            let id = try XCTUnwrap(owner.snapshot?.profiles.first?.id.uuidString)
            let item = String(repeating: "a", count: 32)
            XCTAssertEqual(desktopProfileExtensionPins(handle(owner), id, "", item, nil, nil), 0)
            XCTAssertEqual(desktopProfileExtensionPins(handle(owner), id, item, item, nil, nil), 1)
            XCTAssertEqual(owner.snapshot?.profiles.first?.preferences?.pinnedExtensionIDs, [item])
            XCTAssertEqual(desktopProfileExtensionPins(handle(owner), id, item, item, nil, nil), 1)
            XCTAssertEqual(owner.snapshot?.profiles.first?.preferences?.pinnedExtensionIDs ?? [], [])
        }
    }

    private final class Read {
        var rows: [(String, String, String, Int64, Bool)] = []
        var profile = "", document = ""
        var hours: Int32 = -1
        var count: Int64 = -1
    }
    private func withWorkspace(_ seed: Workspace = Workspace(), _ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("Workspace.json")
        try JSONEncoder().encode(seed).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }
    private func handle(_ owner: DesktopWorkspace) -> UnsafeMutableRawPointer {
        Unmanaged.passUnretained(owner).toOpaque()
    }
    private func draft(_ owner: DesktopWorkspace, _ kind: Int32, _ id: UUID? = nil) throws -> UnsafeMutableRawPointer {
        try XCTUnwrap(
            id.map { id in
                id.uuidString.withCString {
                    openDesktopProfileSettingsDraft(handle(owner), $0, kind)
                }
            } ?? openDesktopProfileSettingsDraft(handle(owner), nil, kind))
    }
    private func edit(_ draft: UnsafeMutableRawPointer, name: String, icon: String) {
        XCTAssertEqual(
            name.withCString { name in icon.withCString { editDesktopProfileSettingsDraft(draft, name, $0) } }, 1)
    }
    private func save(_ draft: UnsafeMutableRawPointer) -> (String?, Int32) {
        var status: Int32 = -1
        let result = saveDesktopProfileSettingsDraft(draft, &status, nil)
        defer { disposeString(result) }
        return (result.map { String(cString: $0) }, status)
    }
    private func read(_ owner: DesktopWorkspace, _ id: UUID) -> Read {
        let result = Read()
        XCTAssertEqual(
            id.uuidString.withCString {
                visitDesktopProfileSettings(
                    handle(owner), $0,
                    Unmanaged.passUnretained(result).toOpaque(),
                    { context, id, name, icon, spaces, accessible in
                        Unmanaged<Read>.fromOpaque(context!).takeUnretainedValue().rows.append(
                            (String(cString: id), String(cString: name), String(cString: icon), spaces, accessible == 1)
                        )
                    },
                    { context, id, hours, document, count, _ in
                        let result = Unmanaged<Read>.fromOpaque(context!).takeUnretainedValue()
                        result.profile = String(cString: id); result.hours = hours
                        result.document = String(cString: document); result.count = count
                    })
            }, 1)
        return result
    }
    private func page(_ owner: DesktopWorkspace, _ id: UUID, _ page: Int32) -> String? {
        let result = id.uuidString.withCString { desktopProfileSettingsPageURL(handle(owner), $0, page) }
        defer { disposeString(result) }; return result.map { String(cString: $0) }
    }

    func testProfilePresetSurvivesCreationEditAndReload() throws {
        try withWorkspace { owner, path in
            let create = try draft(owner, 0)
            defer { closeDesktopProfileSettingsDraft(create) }
            edit(create, name: "Work", icon: "briefcase.fill")
            let id = try XCTUnwrap(save(create).0.flatMap(UUID.init(uuidString:)))
            XCTAssertEqual(read(owner, id).rows.last?.2, "briefcase.fill")
            let change = try draft(owner, 1, id)
            defer { closeDesktopProfileSettingsDraft(change) }
            edit(change, name: "Work", icon: "leaf.fill")
            XCTAssertEqual(save(change).1, 0)
            let restored = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            try restored.validate()
            XCTAssertEqual(restored.profiles.first { $0.id == id }?.icon, "leaf.fill")
        }
    }

    func testDefaultsRowsEmojiSpaceCountsAndMissingProfileRefusal() throws {
        var seed = Workspace(); seed.profiles[0].icon = "👩🏽‍💻"
        try withWorkspace(seed) { owner, _ in
            let id = seed.profiles[0].id, state = read(owner, id)
            XCTAssertEqual(state.hours, 12); XCTAssertEqual(state.document, "https://docs.new")
            XCTAssertEqual(state.rows.first?.2, "👩🏽‍💻")
            XCTAssertEqual(state.rows.first?.3, Int64(seed.spaces.filter { $0.profileID == id }.count))
            XCTAssertEqual(
                UUID().uuidString.withCString {
                    visitDesktopProfileSettings(
                        handle(owner), $0, nil, { _, _, _, _, _, _ in XCTFail("Stale profile row") },
                        { _, _, _, _, _, _ in XCTFail("Stale profile state") })
                }, 0)
        }
    }
    func testCreateEditCancelAndRemovalRetainSiteData() throws {
        try withWorkspace { owner, path in
            let bytes = try Data(contentsOf: path)
            let cancelled = try draft(owner, 0); edit(cancelled, name: "Cancelled", icon: "🟢")
            closeDesktopProfileSettingsDraft(cancelled)
            XCTAssertEqual(try Data(contentsOf: path), bytes)
            let create = try draft(owner, 0); defer { closeDesktopProfileSettingsDraft(create) }
            edit(create, name: "  Work  ", icon: " 👩🏽‍💻 ")
            let result = save(create); XCTAssertEqual(result.1, 0)
            let id = try XCTUnwrap(result.0.flatMap(UUID.init(uuidString:)))
            XCTAssertEqual(read(owner, id).rows.last?.1, "Work")
            XCTAssertEqual(read(owner, id).rows.last?.2, "👩🏽‍💻")
            XCTAssertEqual(read(owner, id).rows.last?.3, 0)
            let editDraft = try draft(owner, 1, id); defer { closeDesktopProfileSettingsDraft(editDraft) }
            edit(editDraft, name: "Renamed", icon: "")
            XCTAssertEqual(save(editDraft).1, 0)
            XCTAssertEqual(owner.rawSnapshot?.profiles.first { $0.id == id }?.name, "Renamed")
            let retained = path.deletingLastPathComponent().appendingPathComponent("site-data-retention-witness")
            try Data("owned synthetic retention witness".utf8).write(to: retained)
            let remove = try draft(owner, 2, id); defer { closeDesktopProfileSettingsDraft(remove) }
            XCTAssertEqual(save(remove).1, 0)
            XCTAssertFalse(owner.rawSnapshot!.profiles.contains { $0.id == id })
            XCTAssertEqual(try Data(contentsOf: retained), Data("owned synthetic retention witness".utf8))
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path)), owner.rawSnapshot)
        }
    }
    func testInvalidStaleAndReentrantDraftSavesPreserveEntireDurableState() throws {
        try withWorkspace { owner, path in
            let id = owner.rawSnapshot!.profiles[0].id
            let invalid = try draft(owner, 1, id); defer { closeDesktopProfileSettingsDraft(invalid) }
            edit(invalid, name: " \n ", icon: "🟢🟢")
            var bytes = try Data(contentsOf: path)
            XCTAssertNotEqual(save(invalid).1, 0); XCTAssertEqual(try Data(contentsOf: path), bytes)
            let stale = try draft(owner, 1, id); defer { closeDesktopProfileSettingsDraft(stale) }
            try owner.mutate { $0.profiles[0].name = "Changed elsewhere" }
            bytes = try Data(contentsOf: path)
            edit(stale, name: "Old dialog", icon: "")
            XCTAssertNotEqual(save(stale).1, 0); XCTAssertEqual(try Data(contentsOf: path), bytes)
            let blocked = try draft(owner, 1, id); defer { closeDesktopProfileSettingsDraft(blocked) }
            edit(blocked, name: "Should refuse", icon: "")
            let snapshot = owner.rawSnapshot
            owner.visitSnapshot { _ in XCTAssertNotEqual(save(blocked).1, 0) }
            XCTAssertEqual(owner.rawSnapshot, snapshot); XCTAssertEqual(try Data(contentsOf: path), bytes)
        }
    }
    func testRemoveRefusesSpacesTabsLiveGlancesAndArchiveAndStaleDeletedProfile() throws {
        try withWorkspace { owner, path in
            let id = owner.rawSnapshot!.profiles[0].id
            let used = try draft(owner, 2, id); defer { closeDesktopProfileSettingsDraft(used) }
            let original = try Data(contentsOf: path)
            XCTAssertNotEqual(save(used).1, 0); XCTAssertEqual(try Data(contentsOf: path), original)
            var profile = AvenProfile(name: "Unused")
            profile.icon = "🟢"
            try owner.mutate { $0.profiles.append(profile) }
            let remove = try draft(owner, 2, profile.id); defer { closeDesktopProfileSettingsDraft(remove) }
            let glance = UUID(), instance = UUID()
            XCTAssertTrue(
                owner.glances.register(
                    glance, in: owner.primaryWindowID, profile: profile.id,
                    page: instance, independent: true))
            let bytes = try Data(contentsOf: path)
            XCTAssertNotEqual(save(remove).1, 0); XCTAssertEqual(try Data(contentsOf: path), bytes)
            XCTAssertTrue(owner.glances.discard(glance, page: instance))
            let archive = ArchivedTab(
                tab: AvenTab(url: URL(string: "https://retained.test/")!),
                spaceID: owner.rawSnapshot!.spaces[0].id, profileID: profile.id)
            try owner.mutate { $0.archivedTabs = [archive] }
            XCTAssertNotEqual(save(remove).1, 0)
            try owner.mutate { $0.archivedTabs = nil }
            let editor = try draft(owner, 1, profile.id); defer { closeDesktopProfileSettingsDraft(editor) }
            XCTAssertEqual(save(remove).1, 0)
            let removed = try Data(contentsOf: path)
            edit(editor, name: "Revive deleted", icon: "")
            XCTAssertNotEqual(save(editor).1, 0); XCTAssertEqual(try Data(contentsOf: path), removed)
        }
    }
    func testProfilePreferenceCompareAndSetPersistsAndDrivesDocumentIntent() throws {
        try withWorkspace { owner, path in
            let id = owner.rawSnapshot!.profiles[0].id
            for hours: Int32 in [0, 12, 24, 168, 720] {
                let expected = read(owner, id).hours
                XCTAssertEqual(
                    id.uuidString.withCString {
                        setDesktopProfileArchiveHours(handle(owner), $0, expected, hours, nil)
                    }, 0)
                XCTAssertEqual(read(owner, id).hours, hours)
            }
            for document in ["https://notion.new", "https://sheets.new", "https://slides.new", "https://docs.new"] {
                let old = read(owner, id).document
                XCTAssertEqual(
                    id.uuidString.withCString { id in
                        old.withCString { old in
                            document.withCString {
                                setDesktopProfileNewDocument(handle(owner), id, old, $0, nil)
                            }
                        }
                    }, 0)
                XCTAssertEqual(page(owner, id, 8), document)
            }
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(
                id.uuidString.withCString { setDesktopProfileArchiveHours(handle(owner), $0, -1, 12, nil) }, 0)
            XCTAssertNotEqual(
                id.uuidString.withCString { setDesktopProfileArchiveHours(handle(owner), $0, 12, 17, nil) }, 0)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: before).profiles, owner.rawSnapshot!.profiles)
        }
    }
    func testFixedManagerDestinationsAndStaleSourceTransactionRefusal() throws {
        try withWorkspace { owner, path in
            let profile = AvenProfile(name: "Standalone")
            try owner.mutate { $0.profiles.append(profile) }
            for destination: Int32 in 0...7 {
                XCTAssertTrue(page(owner, profile.id, destination)?.hasPrefix("chrome://") == true)
            }
            XCTAssertEqual(page(owner, profile.id, 9), "chrome://settings/")
            XCTAssertEqual(page(owner, profile.id, 10), "chrome://extensions/")
            XCTAssertNil(page(owner, UUID(), 10))
            XCTAssertNil(page(owner, UUID(), 9))
            XCTAssertNil(page(owner, profile.id, -1)); XCTAssertNil(page(owner, profile.id, 99))
            let source = owner.rawSnapshot!.selectedSpaceID
            let before = try Data(contentsOf: path)
            XCTAssertThrowsError(
                try owner.openProfileSettingsPage(
                    from: nil, expectedSpace: UUID(), expectedTab: nil,
                    profile: profile.id, page: .passwords))
            XCTAssertEqual(try Data(contentsOf: path), before)
            let tab = try owner.openProfileSettingsPage(
                from: nil, expectedSpace: source, expectedTab: nil,
                profile: profile.id, page: .passwords)
            let state = try XCTUnwrap(owner.rawSnapshot)
            let target = try XCTUnwrap(state.spaces.first { $0.profileID == profile.id })
            XCTAssertEqual(target.selectedTabID, tab)
            XCTAssertEqual(
                target.tabs.first { $0.id == tab }?.url.absoluteString, "chrome://password-manager/passwords")
        }
    }
    func testArchiveClearIsProfileScopedAndStaleConfirmationRefuses() throws {
        try withWorkspace { owner, path in
            let profile = owner.rawSnapshot!.profiles[0].id
            let other = AvenProfile(name: "Other")
            let open = AvenTab(url: URL(string: "https://open.test/")!)
            let closed = AvenTab(url: URL(string: "https://closed.test/")!)
            let retained = AvenTab(url: URL(string: "https://other.test/")!)
            let space = owner.rawSnapshot!.spaces[0].id
            let navigation = try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://open.test/previous", open.url.absoluteString], "selectedIndex": 1,
                ]))
            try owner.mutate {
                $0.profiles.append(other); $0.spaces[0].tabs = [open]; $0.spaces[0].selectedTabID = open.id
                $0.archivedTabs = [
                    ArchivedTab(tab: closed, spaceID: space, profileID: profile),
                    ArchivedTab(tab: retained, spaceID: space, profileID: other.id),
                ]
                $0.tabNavigation = [open.id: navigation, closed.id: navigation, retained.id: navigation]
            }
            let stale = try draft(owner, 3, profile); defer { closeDesktopProfileSettingsDraft(stale) }
            try owner.mutate {
                $0.archivedTabs?.append(ArchivedTab(tab: AvenTab(url: closed.url), spaceID: space, profileID: profile))
            }
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(save(stale).1, 0); XCTAssertEqual(try Data(contentsOf: path), before)
            let clear = try draft(owner, 3, profile); defer { closeDesktopProfileSettingsDraft(clear) }
            XCTAssertEqual(save(clear).1, 0)
            XCTAssertEqual(owner.rawSnapshot?.archivedTabs?.map(\.tab.id), [retained.id])
            XCTAssertNotNil(owner.rawSnapshot?.tabNavigation?[open.id])
            XCTAssertNotNil(owner.rawSnapshot?.tabNavigation?[retained.id])
            XCTAssertNil(owner.rawSnapshot?.tabNavigation?[closed.id])
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs, [open])
        }
    }
    func testArchiveClearCancelAndBlockedPersistencePreserveState() throws {
        try withWorkspace { owner, path in
            let profile = owner.rawSnapshot!.profiles[0].id
            let space = owner.rawSnapshot!.spaces[0].id
            let closed = AvenTab(url: URL(string: "https://closed.test/")!)
            try owner.mutate {
                $0.archivedTabs = [ArchivedTab(tab: closed, spaceID: space, profileID: profile)]
            }
            let before = try Data(contentsOf: path)
            let snapshot = owner.rawSnapshot
            let cancelled = try draft(owner, 3, profile)
            closeDesktopProfileSettingsDraft(cancelled)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(owner.rawSnapshot, snapshot)

            let clear = try draft(owner, 3, profile)
            defer { closeDesktopProfileSettingsDraft(clear) }
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertEqual(save(clear).1, WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(owner.rawSnapshot, snapshot)
            XCTAssertEqual(read(owner, profile).count, 1)

            try FileManager.default.removeItem(at: path)
            try before.write(to: path)
            XCTAssertEqual(save(clear).1, 0)
            XCTAssertEqual(read(owner, profile).count, 0)
            XCTAssertNil(owner.rawSnapshot?.archivedTabs)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path)), owner.rawSnapshot)
        }
    }
    func testAutomaticArchiveUsesSharedAgeAndSelectionPolicyAndRetainsSavedNavigation() throws {
        try withWorkspace { owner, path in
            let now = Date(timeIntervalSince1970: 2_000_000_000)
            var old = AvenTab(url: URL(string: "https://old.test/")!);
            old.lastVisitedAt = now.addingTimeInterval(-13 * 3600)
            var selected = old; selected.id = UUID()
            var pinned = old; pinned.id = UUID(); pinned.pinned = true
            let profile = owner.rawSnapshot!.profiles[0].id, space = owner.rawSnapshot!.spaces[0].id
            let navigation = try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://old.test/previous", old.url.absoluteString], "selectedIndex": 1,
                ]))
            try owner.mutate {
                $0.spaces[0].tabs = [selected, old, pinned]; $0.spaces[0].selectedTabID = selected.id;
                $0.tabNavigation = [old.id: navigation]
            }
            final class Candidates { var ids: [String] = [] }
            let result = Candidates()
            XCTAssertEqual(
                visitDesktopSettingsArchiveCandidates(
                    handle(owner), now.timeIntervalSince1970,
                    Unmanaged.passUnretained(result).toOpaque(),
                    { context, id, _, _, _, _ in
                        Unmanaged<Candidates>.fromOpaque(context!).takeUnretainedValue().ids.append(String(cString: id))
                    }), 1)
            XCTAssertEqual(result.ids, [old.id.uuidString])
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 3, target: old.id.uuidString)
            let guarded = try Data(contentsOf: path)
            XCTAssertNotEqual(
                old.id.uuidString.withCString { tab in
                    space.uuidString.withCString { space in
                        profile.uuidString.withCString { profile in
                            old.url.absoluteString.withCString {
                                archiveDesktopSettingsCandidate(
                                    handle(owner), tab, space, profile, $0, old.lastVisitedAt!.timeIntervalSince1970,
                                    now.timeIntervalSince1970, nil)
                            }
                        }
                    }
                }, 0)
            XCTAssertEqual(try Data(contentsOf: path), guarded)
            try owner.selectRegularWindow(id: child.id, action: 3, target: selected.id.uuidString)
            // Selecting in the child correctly renews recency; restore the
            // synthetic old visit before exercising the later eligible pass.
            try owner.mutate { workspace in
                let index = workspace.spaces[0].tabs.firstIndex { $0.id == old.id }!
                workspace.spaces[0].tabs[index].lastVisitedAt = old.lastVisitedAt
            }
            let before = try Data(contentsOf: path)
            XCTAssertNotEqual(
                selected.id.uuidString.withCString { tab in
                    space.uuidString.withCString { space in
                        profile.uuidString.withCString { profile in
                            selected.url.absoluteString.withCString {
                                archiveDesktopSettingsCandidate(
                                    handle(owner), tab, space, profile, $0,
                                    selected.lastVisitedAt!.timeIntervalSince1970, now.timeIntervalSince1970, nil)
                            }
                        }
                    }
                }, 0)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(
                old.id.uuidString.withCString { tab in
                    space.uuidString.withCString { space in
                        profile.uuidString.withCString { profile in
                            old.url.absoluteString.withCString {
                                archiveDesktopSettingsCandidate(
                                    handle(owner), tab, space, profile, $0, old.lastVisitedAt!.timeIntervalSince1970,
                                    now.timeIntervalSince1970, nil)
                            }
                        }
                    }
                }, 0)
            XCTAssertEqual(owner.rawSnapshot?.archivedTabs?.last?.tab.id, old.id)
            XCTAssertNotNil(owner.rawSnapshot?.tabNavigation?[old.id])
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].selectedTabID, selected.id)
        }
    }

    func testNewDocumentCommandOptInPreservesRowsAndRefusesStaleSplitAndProviderSubmission() throws {
        var seed = Workspace()
        seed.spaces[0].tabs = [AvenTab(url: URL(string: "https://selected.test/")!)]
        seed.spaces[0].selectedTabID = seed.spaces[0].tabs[0].id
        try withWorkspace(seed) { owner, _ in
            final class Rows { var ids: [String] = [] }
            func rows(_ bar: UnsafeMutableRawPointer) -> [String] {
                let probe = Rows()
                visitCommandBar(
                    bar, Unmanaged.passUnretained(probe).toOpaque(),
                    { sink, _, id, _, _, _, _, _ in
                        Unmanaged<Rows>.fromOpaque(sink!).takeUnretainedValue().ids.append(String(cString: id))
                    })
                return probe.ids
            }
            func submit(_ bar: UnsafeMutableRawPointer, _ index: Int, provider: Bool = false) -> (Int32, String?) {
                var kind: Int32 = -1
                let value = submitCommandBar(bar, Int64(index), provider ? 1 : 0, &kind)
                defer { disposeString(value) }
                return (kind, value.map { String(cString: $0) })
            }
            let bar = try XCTUnwrap(openCommandBar(handle(owner), 0)); defer { closeCommandBar(bar) }
            let original = rows(bar)
            XCTAssertFalse(original.contains(BrowserCommand.newDocument.rawValue))
            XCTAssertEqual(enableDesktopNewDocumentCommand(bar), 1)
            let withCommand = rows(bar)
            XCTAssertEqual(Array(withCommand.dropLast()), original)
            XCTAssertEqual(withCommand.last, BrowserCommand.newDocument.rawValue)
            XCTAssertEqual(submit(bar, withCommand.count - 1, provider: true).0, 0)
            let result = submit(bar, withCommand.count - 1)
            XCTAssertEqual(result.0, 4); XCTAssertEqual(result.1, BrowserCommand.newDocument.rawValue)
            "Document".withCString { setCommandBarQuery(bar, $0) }
            XCTAssertEqual(submit(bar, withCommand.count - 1).0, 0)
            XCTAssertEqual(rows(bar).last, BrowserCommand.newDocument.rawValue)
            moveCommandBarSelection(bar, Int32.max)
            XCTAssertEqual(submit(bar, -1).0, 4)
            "unrelated search".withCString { setCommandBarQuery(bar, $0) }
            XCTAssertFalse(rows(bar).contains(BrowserCommand.newDocument.rawValue))
            let split = try XCTUnwrap(openSplitCommandBar(handle(owner))); defer { closeCommandBar(split) }
            XCTAssertEqual(enableDesktopNewDocumentCommand(split), 0)
            XCTAssertFalse(rows(split).contains(BrowserCommand.newDocument.rawValue))
            let privateOwner = try XCTUnwrap(openDesktopPrivateWindow(handle(owner), nil, nil, nil))
            defer { closeDesktopPrivateWindow(privateOwner) }
            let privateBar = try XCTUnwrap(openPrivateWindowCommandBar(privateOwner, 0));
            defer { closeCommandBar(privateBar) }
            XCTAssertFalse(rows(privateBar).contains(BrowserCommand.newDocument.rawValue))
            XCTAssertEqual(enableDesktopNewDocumentCommand(privateBar), 1)
            let privateRows = rows(privateBar)
            XCTAssertEqual(privateRows.last, BrowserCommand.newDocument.rawValue)
            let privateResult = submit(privateBar, privateRows.count - 1)
            XCTAssertEqual(privateResult.0, 4); XCTAssertEqual(privateResult.1, "https://docs.new")
            "New Document".withCString { setCommandBarQuery(bar, $0) }
            let stale = rows(bar)
            let other = AvenSpace(name: "Other", profileID: seed.profiles[0].id)
            try owner.mutate {
                $0.spaces.append(other); $0.selectedSpaceID = other.id
            }
            XCTAssertEqual(submit(bar, stale.count - 1).0, 0)
        }
    }

    func testPrivateNewDocumentInheritsProfileAndUsesEphemeralNavigationWithoutRegularWrites() throws {
        var seed = Workspace(); seed.profiles[0].preferences = ProfilePreferences()
        seed.profiles[0].preferences?.newDocument = "https://notion.new"
        try withWorkspace(seed) { owner, path in
            let privateHandle = try XCTUnwrap(openDesktopPrivateWindow(handle(owner), nil, nil, nil))
            defer { closeDesktopPrivateWindow(privateHandle) }
            let privateWindow = DesktopPrivateWindow.fromHandle(privateHandle)
            let space = try XCTUnwrap(privateWindow.snapshot?.spaces.first)
            func destination(_ generation: UUID, _ selected: UUID?) -> String? {
                let result = generation.uuidString.withCString { generation in
                    selected.map {
                        $0.uuidString.withCString { desktopPrivateNewDocumentURL(privateHandle, generation, $0) }
                    }
                        ?? desktopPrivateNewDocumentURL(privateHandle, generation, nil)
                }
                defer { disposeString(result) }; return result.map { String(cString: $0) }
            }
            let before = try Data(contentsOf: path)
            XCTAssertNil(destination(UUID(), nil))
            XCTAssertNil(destination(privateWindow.generation, UUID()))
            let address = try XCTUnwrap(destination(privateWindow.generation, nil))
            XCTAssertEqual(address, "https://notion.new")
            let tab = try XCTUnwrap(
                try privateWindow.apply(.addTab, id: space.id.uuidString, value: address, argument: ""))
            XCTAssertEqual(privateWindow.snapshot?.spaces[0].tabs.first?.url.absoluteString, address)
            XCTAssertEqual(privateWindow.snapshot?.spaces[0].selectedTabID, tab)
            XCTAssertNil(destination(privateWindow.generation, nil))
            XCTAssertEqual(destination(privateWindow.generation, tab), address)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(owner.rawSnapshot, seed)
        }
    }

    #if !os(Windows)
        func testLockedProfileReadersRedactMetadataAndRefuseChangesWithoutAuthentication() throws {
            var seed = Workspace()
            seed.profiles[0].name = "Owned private name"; seed.profiles[0].icon = "🔐"
            seed.profiles[0].preferences = ProfilePreferences();
            seed.profiles[0].preferences?.newDocument = "https://notion.new"
            seed.spaces[0].protection = .init(method: .password); seed.version = 2
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let path = directory.appendingPathComponent("workspace.json")
            try JSONEncoder().encode(seed).write(to: path)
            let owner = try DesktopWorkspace(path: path.path, supportsProtection: true)
            let before = try Data(contentsOf: path), id = seed.profiles[0].id
            let state = read(owner, id)
            XCTAssertEqual(state.rows[0].1, "Private Profile"); XCTAssertEqual(state.rows[0].2, "")
            XCTAssertFalse(state.rows[0].4); XCTAssertEqual(state.document, "https://docs.new")
            XCTAssertNil(id.uuidString.withCString { openDesktopProfileSettingsDraft(handle(owner), $0, 1) })
            XCTAssertNotEqual(
                id.uuidString.withCString { setDesktopProfileArchiveHours(handle(owner), $0, 12, 24, nil) }, 0)
            XCTAssertNil(page(owner, id, 3))
            let target = id.uuidString.withCString { desktopProfileSettingsLockedSpace(handle(owner), $0) }
            defer { disposeString(target) }
            XCTAssertEqual(target.map { String(cString: $0) }, seed.spaces[0].id.uuidString)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    #endif
}
