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
            let snapshot: IntegrationData = [
                "url": job.string("url"), "title": "Inbox", "signedOut": false,
                "items": [
                    ["url": "https://mail.google.com/mail/u/0/#inbox/a", "title": "Scoped mail", "detail": "A"],
                    ["url": "https://other.example", "title": "Wrong service", "detail": "B"],
                ],
            ]
            _ = try api.perform(["op": "result", "ticket": job.string("ticket"), "snapshot": snapshot], owner: owner)
            let query = ["op": "preview", "id": tab.id.uuidString]
            let response = try api.perform(query, owner: owner)
            XCTAssertEqual((response["items"] as? [IntegrationData])?.map { $0.string("name") }, ["Scoped mail"])
            var edit = scope
            edit["op"] = "customize"
            edit["id"] = tab.id.uuidString
            edit["filter"] = "automatic"
            edit["limit"] = 12
            edit["enabled"] = true
            XCTAssertThrowsError(try api.perform(edit, owner: owner))
            edit["limit"] = 3
            _ = try api.perform(edit, owner: owner)
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs.first?.essentialPreview?.limit, 3)
            XCTAssertEqual((try api.perform(query, owner: owner)["items"] as? [IntegrationData])?.count, 0)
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
            edit["op"] = "assign"
            edit["id"] = saved.connections.first?.id.uuidString
            edit["enabled"] = true
            edit["direct"] = true
            _ = try api.perform(edit, owner: owner)
            let view = try api.perform(["op": "settings", "section": "vpn"], owner: owner)
            let rows = try XCTUnwrap(view["spaces"] as? [IntegrationData])
            let row = try XCTUnwrap(rows.first { $0.id("id") == scope.id("space") })
            XCTAssertEqual(row.id("selected"), saved.connections.first?.id)
            XCTAssertTrue(row.flag("direct"))
            let route = try VPNConfiguration.read(from: owner.file.vpnURL).spaces[try XCTUnwrap(scope.id("space"))]
            XCTAssertEqual(route?.enabled, false)
            XCTAssertEqual(route?.connectionID, saved.connections.first?.id)
        }
    }
}
