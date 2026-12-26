import AvenCore
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class SiteScriptEditorTests: XCTestCase {
    func testEditorPreservesLiteralCodeInBothAppearances() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        store.navigate("https://example.test")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        page.url = tab.url
        page.siteScriptOrigin = "https://example.test"
        store.pages[tab.id] = page
        let key = try XCTUnwrap(store.currentSiteScript)
        let source = "const article = document.querySelector('article');\narticle?.classList.add('reading-mode');"
        try store.updateSiteScript(.saveDisabled(source), key: key, original: nil)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            let host = NSHostingView(rootView: SiteScriptEditor(store: store, key: key).background(.background))
            host.appearance = NSAppearance(named: appearance)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            func editor(_ view: NSView) -> NSTextView? {
                if let text = view as? NSTextView, text.isEditable { return text }
                return view.subviews.compactMap(editor).first
            }
            let text = try XCTUnwrap(editor(host))
            XCTAssertEqual(text.string, source)
            XCTAssertFalse(text.isAutomaticQuoteSubstitutionEnabled)
            XCTAssertFalse(text.isAutomaticDashSubstitutionEnabled)
            XCTAssertFalse(text.isRichText)
            XCTAssertNil(store.approvedSiteScript(page, origin: key.origin, profile: key.profile.uuidString))
            if let folder = ProcessInfo.processInfo.environment["AVEN_SCRIPT_RENDER"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("script-\(name).png"))
            }
        }
    }

    func testFailedDeletionRevokesPermissionAndKeepsProfileUntilDraftIsRemoved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: url)
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let profile = try XCTUnwrap(store.createProfile("Work"))
        let key = try XCTUnwrap(SiteScriptKey(profile: profile, origin: "https://example.test"))
        let scripts = store.siteScripts
        try scripts.apply(.confirmed("document.title = 'Test'"), to: key, replacing: nil)
        let original = try XCTUnwrap(scripts.entry(for: key))
        let drafts = url.appendingPathExtension("site-scripts").appendingPathComponent("drafts.json")
        let backup = drafts.appendingPathExtension("bak")
        try FileManager.default.moveItem(at: drafts, to: backup)
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: false)
        XCTAssertThrowsError(try scripts.apply(.delete, to: key, replacing: original))
        XCTAssertNil(scripts.approvedCode(for: key))
        XCTAssertEqual(scripts.entry(for: key)?.code, original.code)
        XCTAssertThrowsError(try scripts.apply(.confirmed(original.code), to: key, replacing: original))
        XCTAssertFalse(store.removeProfile(profile))
        XCTAssertTrue(store.error?.contains("site scripts") == true)
        XCTAssertTrue(store.workspace.profiles.contains { $0.id == profile })
        try FileManager.default.removeItem(at: drafts)
        try FileManager.default.moveItem(at: backup, to: drafts)
        XCTAssertTrue(store.removeProfile(profile))
        XCTAssertNil(SiteScripts(workspace: url).entry(for: key))
    }

    func testOnlyLiveRegularOwnerCanEnableAndReceiveScript() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: url)
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let origin = "https://example.test"
        store.navigate(origin)
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        page.url = tab.url
        store.pages[tab.id] = page
        XCTAssertNil(store.currentSiteScript)
        page.siteScriptOrigin = origin
        let key = try XCTUnwrap(store.currentSiteScript)
        let profile = key.profile.uuidString
        let code = "document.querySelector('main')?.classList.add('compact');"
        func request() -> String? { store.approvedSiteScript(page, origin: origin, profile: profile) }
        XCTAssertNil(request())
        try store.updateSiteScript(.confirmed(code), key: key, original: nil)
        XCTAssertEqual(request(), code)
        XCTAssertNil(store.approvedSiteScript(page, origin: origin, profile: UUID().uuidString))
        XCTAssertNil(store.approvedSiteScript(page, origin: origin + ":8080", profile: profile))
        page.accessLocked = true
        XCTAssertNil(request())
        page.accessLocked = false
        page.ignoresSiteStyles = true
        XCTAssertNil(request())
        page.ignoresSiteStyles = false
        page.siteScriptOrigin = "https://other.test"
        XCTAssertNil(request())
        let original = try XCTUnwrap(store.siteScripts.entry(for: key))
        XCTAssertThrowsError(try store.updateSiteScript(.confirmed("changed"), key: key, original: original))
        page.siteScriptOrigin = origin
        store.pages[tab.id] = QuickViewTestPage(page.identifier)
        XCTAssertNil(request())
        try store.updateSiteScript(.disable, key: key, original: original)
        XCTAssertNil(store.siteScripts.approvedCode(for: key))
        let other = AvenStore(
            engine: nil, stateURL: url, privateProfile: AvenProfile(name: "Private"), shared: store)
        defer { other.shutdown() }
        XCTAssertNil(other.siteScriptProfile)
        XCTAssertNil(other.siteScripts.entry(for: key))
    }
}
