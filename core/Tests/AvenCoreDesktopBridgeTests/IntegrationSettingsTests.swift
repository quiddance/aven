import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class IntegrationSettingsTests: XCTestCase {
    private func exercise(_ action: (DesktopWorkspace, IntegrationData) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/")), pinned: true)
        tab.essential = true
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        try JSONEncoder().encode(workspace).write(to: url)
        let owner = try DesktopWorkspace(path: url.path)
        try action(owner, ["space": workspace.spaces[0].id.uuidString, "profile": workspace.profiles[0].id.uuidString])
    }

    func testClosedPlayerDoesNotBlockHiddenMailboxOrLaunchAnotherPlayer() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            var music = AvenTab(url: try XCTUnwrap(URL(string: "https://open.spotify.com/")), pinned: true)
            music.essential = true
            var mail = AvenTab(url: try XCTUnwrap(URL(string: "https://mail.aven.test/owa/")), pinned: true)
            mail.essential = true
            try owner.mutate { workspace in
                workspace.spaces[0].tabs = [music, mail]
                workspace.spaces[0].selectedTabID = mail.id
            }
            let page = ["id": mail.id.uuidString, "profile": scope.string("profile"), "url": mail.url.absoluteString]
            let poll: IntegrationData = ["op": "poll", "pages": [page]]
            let job = try api.perform(poll, owner: owner)
            XCTAssertEqual(job.string("url"), "https://mail.aven.test/owa/#path=/mail/inbox")
            XCTAssertNil(job["existing"])
            let player = try api.perform(["op": "preview", "id": music.id.uuidString], owner: owner)
            XCTAssertTrue(player.string("message").contains("player"))
            let link = "https://mail.aven.test/owa/?itemid=abc&exvsurl=1&path=/mail/deeplink/read"
            let data: IntegrationData = [
                "url": job.string("url"), "title": "Mailbox", "signedOut": false,
                "items": [
                    ["url": link, "title": "Test item", "detail": "Synthetic", "unread": true],
                    ["url": link + "&other=1", "title": "Read item", "detail": "Synthetic", "unread": false],
                ],
            ]
            _ = try api.perform(["op": "result", "ticket": job.string("ticket"), "snapshot": data], owner: owner)
            let result = try api.perform(["op": "preview", "id": mail.id.uuidString], owner: owner)
            XCTAssertEqual((result["items"] as? [IntegrationData])?.map { $0.string("name") }, ["Test item"])
            let next = try api.perform(poll, owner: owner)
            XCTAssertNil(next["ticket"])
            let playing: IntegrationData = [
                "op": "poll",
                "pages": [
                    ["id": music.id.uuidString, "profile": scope.string("profile"), "url": music.url.absoluteString]
                ],
            ]
            let playerJob = try api.perform(playing, owner: owner)
            XCTAssertEqual(playerJob.id("existing"), music.id)
        }
    }

    func testWebsiteResultRejectedAfterPause() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            var edit = scope
            edit["op"] = "liveSave"
            edit["session"] = true
            edit["service"] = "GitLab"
            edit["url"] = "https://work.example/"
            edit["issues"] = true
            edit["assigned"] = true
            _ = try api.perform(edit, owner: owner)
            let source = try XCTUnwrap(owner.snapshot?.spaces[0].folders.first?.live)
            let job = try api.perform(["op": "poll"], owner: owner)
            XCTAssertTrue(job.string("url").contains("/dashboard/issues"))
            edit["op"] = "pause"
            edit["id"] = source.connectionID.uuidString
            edit["revision"] = source.revision.uuidString
            _ = try api.perform(edit, owner: owner)
            let late: IntegrationData = [
                "url": job.string("url"), "signedIn": true, "signedOut": false, "title": "My issues",
                "account": String(repeating: "1", count: 64),
                "items": [
                    ["url": "https://work.example/group/project/-/issues/1", "title": "Stale issue", "detail": ""]
                ],
            ]
            let reply = try api.perform(
                ["op": "result", "ticket": job.string("ticket"), "snapshot": late], owner: owner)
            XCTAssertTrue(reply.isEmpty)
            XCTAssertFalse(owner.snapshot?.spaces[0].tabs.contains { $0.liveItem != nil } == true)
        }
    }

    func testDisabledServiceRejectsLateResultAndWrongProfile() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            let request = try api.perform(["op": "poll"], owner: owner)
            XCTAssertNotNil(request.id("ticket"))
            var edit = scope
            edit["op"] = "service"
            edit["service"] = EssentialService.gmail.rawValue
            edit["enabled"] = false
            _ = try api.perform(edit, owner: owner)
            let response = try api.perform(["op": "result", "ticket": request.string("ticket")], owner: owner)
            XCTAssertTrue(response.isEmpty)
            edit["profile"] = UUID().uuidString
            XCTAssertThrowsError(try api.perform(edit, owner: owner))
            XCTAssertEqual(owner.snapshot?.spaces[0].dynamicEssentials?.disabledServices, [.gmail])
        }
    }

    func testPreviewAdmissionAndCustomization() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            let tab = try XCTUnwrap(owner.snapshot?.spaces.first?.tabs.first)
            let job = try api.perform(["op": "poll"], owner: owner)
            let query = ["op": "preview", "id": tab.id.uuidString]
            let loading = try api.perform(query, owner: owner)
            XCTAssertEqual(loading.string("heading"), "Unread mail")
            XCTAssertEqual(loading["refreshing"] as? Bool, true)
            XCTAssertNil(loading["checked"])
            let snapshot: IntegrationData = [
                "url": job.string("url"), "title": "Inbox", "signedOut": false,
                "items": [
                    ["url": "https://mail.google.com/mail/u/0/#inbox/a", "title": "Scoped mail", "detail": "A"],
                    ["url": "https://other.example", "title": "Wrong service", "detail": "B"],
                ],
            ]
            _ = try api.perform(["op": "result", "ticket": job.string("ticket"), "snapshot": snapshot], owner: owner)
            let response = try api.perform(query, owner: owner)
            let checked = try XCTUnwrap(response["checked"] as? Double)
            XCTAssertGreaterThan(checked, 0)
            XCTAssertNil(response["refreshing"])
            XCTAssertEqual(response["stale"] as? Bool, false)
            _ = try api.perform(["op": "retry", "id": tab.id.uuidString], owner: owner)
            let retry = try api.perform(["op": "poll"], owner: owner)
            _ = try api.perform(["op": "result", "ticket": retry.string("ticket")], owner: owner)
            let stale = try api.perform(query, owner: owner)
            XCTAssertEqual(stale["checked"] as? Double, checked)
            XCTAssertEqual(stale["stale"] as? Bool, true)
            XCTAssertEqual((response["items"] as? [IntegrationData])?.map { $0.string("name") }, ["Scoped mail"])
            var edit = scope
            edit["op"] = "customize"
            edit["id"] = tab.id.uuidString
            edit["filter"] = "all"
            edit["limit"] = 12
            edit["enabled"] = true
            XCTAssertThrowsError(try api.perform(edit, owner: owner))
            edit["limit"] = 3
            _ = try api.perform(edit, owner: owner)
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs.first?.essentialPreview?.limit, 3)
            let updated = try api.perform(query, owner: owner)
            XCTAssertEqual((updated["items"] as? [IntegrationData])?.count, 0)
            XCTAssertEqual(updated.string("heading"), "Inbox")
            XCTAssertNil(updated["checked"])
        }
    }

    func testFeedAttachPauseRestoreAndStaleRevision() throws {
        try exercise { owner, scope in
            var edit = scope
            edit["op"] = "liveSave"
            edit["service"] = "Feeds"
            edit["feeds"] = "file:///bad"
            let api = owner.integrations
            XCTAssertThrowsError(try api.perform(edit, owner: owner))
            edit["feeds"] = "https://news.example/feed"
            _ = try api.perform(edit, owner: owner)
            let source = try XCTUnwrap(owner.snapshot?.spaces[0].folders.first?.live)
            edit["op"] = "pause"
            edit["id"] = source.connectionID.uuidString
            edit["revision"] = source.revision.uuidString
            _ = try api.perform(edit, owner: owner)
            XCTAssertEqual(owner.snapshot?.spaces[0].folders.first?.live?.paused, true)
            XCTAssertThrowsError(try api.perform(edit, owner: owner))
            edit["op"] = "restore"
            edit["revision"] = owner.snapshot?.spaces[0].folders.first?.live?.revision.uuidString
            _ = try api.perform(edit, owner: owner)
            XCTAssertTrue(owner.snapshot?.spaces[0].folders.first?.live?.dismissedItems.isEmpty == true)
        }
    }

    private func vpnAssignment(
        _ scope: IntegrationData, from current: SpaceVPNSettings = .init(), to connection: VPNConnection?, direct: Bool
    ) -> IntegrationData {
        [
            "op": "assign", "space": scope.string("space"), "profile": scope.string("profile"),
            "expectedId": current.connectionID?.uuidString.lowercased() ?? "",
            "expectedDirect": current.disconnectedTraffic == .allowDirect,
            "id": connection?.id.uuidString.lowercased() ?? "",
            "revision": connection?.revision.uuidString.lowercased() ?? "", "direct": direct,
        ]
    }

    func testVPNMetadataHasNoCredentialsAndCannotEnableARoute() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            _ = try api.perform(["op": "settings", "section": "vpn"], owner: owner)
            var edit = scope
            edit["op"] = "vpnValidate"
            edit["name"] = "Office"
            edit["service"] = "anyconnect"
            edit["url"] = "https://user:secret@vpn.example"
            XCTAssertFalse(try api.perform(edit, owner: owner).flag("valid"))
            edit["op"] = "vpnSave"
            XCTAssertThrowsError(try api.perform(edit, owner: owner))
            edit["url"] = "https://vpn.example"
            edit["op"] = "vpnValidate"
            XCTAssertTrue(try api.perform(edit, owner: owner).flag("valid"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: owner.file.vpnURL.path))
            edit["op"] = "vpnSave"
            edit["keepAlive"] = true
            _ = try api.perform(edit, owner: owner)
            let saved = try VPNConfiguration.read(from: owner.file.vpnURL)
            XCTAssertEqual(saved.connections.first?.keepAlive, true)
            edit = vpnAssignment(scope, to: saved.connections.first, direct: true)
            edit["enabled"] = true
            _ = try api.perform(edit, owner: owner)
            let view = try api.perform(["op": "settings", "section": "vpn"], owner: owner)
            let rows = try XCTUnwrap(view["spaces"] as? [IntegrationData])
            let row = try XCTUnwrap(rows.first { $0.id("id") == scope.id("space") })
            XCTAssertEqual(row.id("selected"), saved.connections.first?.id)
            XCTAssertTrue(row.flag("direct"))
            let route = try VPNConfiguration.read(from: owner.file.vpnURL).spaces[try XCTUnwrap(scope.id("space"))]
            XCTAssertEqual(route?.enabled, false)
            XCTAssertEqual(route?.connectionID, saved.connections.first?.id)
            let clear = vpnAssignment(scope, from: try XCTUnwrap(route), to: nil, direct: false)
            XCTAssertTrue(try api.perform(clear, owner: owner).flag("changed"))
            let cleared = try VPNConfiguration.read(from: owner.file.vpnURL)
            XCTAssertEqual(cleared.spaces[try XCTUnwrap(scope.id("space"))], SpaceVPNSettings())
            XCTAssertEqual(cleared.connections, saved.connections)
        }
    }

    func testVPNScopedAssignmentPreservesOtherSpaceOnSharedProfile() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            let selected = try XCTUnwrap(scope.id("space"))
            let profile = try XCTUnwrap(scope.id("profile"))
            let target = AvenSpace(name: "Second", profileID: profile)
            try owner.mutate { $0.spaces.append(target) }
            let connection = VPNConnection(name: "Office", gateway: "https://vpn.example")
            var saved = VPNConfiguration(connections: [connection])
            try saved.write(to: owner.file.vpnURL)

            var request: IntegrationData = ["op": "settings", "section": "vpn", "space": ""]
            XCTAssertEqual(try api.perform(request, owner: owner).id("space"), selected)
            request["space"] = target.id.uuidString.lowercased()
            XCTAssertEqual(try api.perform(request, owner: owner).id("space"), target.id)
            request["profile"] = profile.uuidString.lowercased()
            let view = try api.perform(request, owner: owner)
            XCTAssertEqual(view.id("space"), target.id)
            XCTAssertEqual(view.id("profile"), profile)
            let rows = try XCTUnwrap(view["spaces"] as? [IntegrationData])
            XCTAssertEqual(rows.compactMap { $0.id("id") }, [selected, target.id])
            XCTAssertEqual(rows.last?.string("name"), target.name)

            // A separate update to the other Space must survive this save.
            saved.spaces[selected] = .init(enabled: true, connectionID: connection.id)
            try saved.write(to: owner.file.vpnURL)
            let assign = vpnAssignment(request, to: connection, direct: true)
            XCTAssertTrue(try api.perform(assign, owner: owner).flag("changed"))
            saved.spaces[target.id] = .init(connectionID: connection.id, disconnectedTraffic: .allowDirect)
            XCTAssertEqual(try VPNConfiguration.read(from: owner.file.vpnURL), saved)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, selected)
        }
    }

    func testVPNAssignmentRejectsStaleDialogEvenAfterSettingsReread() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            let space = try XCTUnwrap(scope.id("space"))
            let original = VPNConnection(name: "Office", gateway: "https://office.example")
            let chosen = VPNConnection(name: "Home", gateway: "https://home.example")
            let initial = SpaceVPNSettings(connectionID: original.id)
            let saved = VPNConfiguration(connections: [original, chosen], spaces: [space: initial])
            let assign = vpnAssignment(scope, from: initial, to: chosen, direct: true)
            let settings = ["op": "settings", "section": "vpn"]

            func rejectChange(_ change: (inout VPNConfiguration) throws -> Void) throws {
                try saved.write(to: owner.file.vpnURL)
                _ = try api.perform(settings, owner: owner)
                var changed = saved
                try change(&changed)
                try changed.write(to: owner.file.vpnURL)
                XCTAssertThrowsError(try api.perform(assign, owner: owner))
                _ = try api.perform(settings, owner: owner)
                XCTAssertThrowsError(try api.perform(assign, owner: owner))
                XCTAssertEqual(try VPNConfiguration.read(from: owner.file.vpnURL), changed)
            }

            try rejectChange { $0.spaces[space]?.connectionID = nil }
            try rejectChange { $0.spaces[space]?.disconnectedTraffic = .allowDirect }
            try rejectChange { $0.spaces[space]?.enabled = true }
            try rejectChange { $0.removeConnection(chosen.id) }
            try rejectChange {
                var edited = chosen
                edited.gateway = "https://new.example"
                try $0.saveConnection(edited)
            }
        }
    }

    func testVPNAssignmentRequiresExplicitChoicesAndExactScope() throws {
        try exercise { owner, scope in
            let api = owner.integrations
            let connection = VPNConnection(name: "Office", gateway: "https://vpn.example")
            let saved = VPNConfiguration(connections: [connection])
            try saved.write(to: owner.file.vpnURL)
            var settings = scope
            settings["op"] = "settings"
            settings["section"] = "vpn"
            _ = try api.perform(settings, owner: owner)
            let assign = vpnAssignment(scope, to: nil, direct: true)
            for key in ["space", "profile", "id", "revision", "expectedId", "expectedDirect", "direct"] {
                var invalid = assign
                invalid[key] = nil
                XCTAssertThrowsError(try api.perform(invalid, owner: owner), key)
                invalid[key] = "invalid"
                XCTAssertThrowsError(try api.perform(invalid, owner: owner), key)
            }
            for key in ["space", "profile"] {
                for value in ["", "invalid", UUID().uuidString] {
                    var read = settings
                    read[key] = value
                    XCTAssertThrowsError(try api.perform(read, owner: owner))
                    var write = assign
                    write[key] = value
                    XCTAssertThrowsError(try api.perform(write, owner: owner))
                }
            }
            var orphan = assign
            orphan["revision"] = connection.revision.uuidString
            XCTAssertThrowsError(try api.perform(orphan, owner: owner))
            var unversioned = vpnAssignment(scope, to: connection, direct: false)
            unversioned["revision"] = ""
            XCTAssertThrowsError(try api.perform(unversioned, owner: owner))
            XCTAssertEqual(try VPNConfiguration.read(from: owner.file.vpnURL), saved)
        }
    }
}
