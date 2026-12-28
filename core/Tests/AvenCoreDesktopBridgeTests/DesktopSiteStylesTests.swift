import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSiteStylesTests: XCTestCase {
    private let bundled = Data(
        #"{"example.test":"html{background:transparent!important}","sub.example.test":"body{background:transparent!important}"}"#
            .utf8)
    private let cleanup = Data(
        #"{"example.test":[{"id":"no-banner$Optional banner","css":".banner{display:none}"}]}"#.utf8)
    private final class Result {
        var enabled = false, automatic = false, updating = false, transparent = false
        var checked = 0.0, count: Int64 = 0
        var error = "", css = "", host = "", etag = "", url = ""
        var exact = false, valid = false
        var rows: [String] = []
    }
    private let state: DesktopSiteStyleStateVisitor = { context, enabled, automatic, updating, checked, count, error in
        let value = Unmanaged<Result>.fromOpaque(context!).takeUnretainedValue()
        value.enabled = enabled == 1; value.automatic = automatic == 1; value.updating = updating == 1
        value.checked = checked; value.count = count; value.error = String(cString: error)
    }
    private let row: DesktopSiteStyleRowVisitor = { context, host, _, _ in
        Unmanaged<Result>.fromOpaque(context!).takeUnretainedValue().rows.append(String(cString: host))
    }
    private let css: DesktopSiteStyleCSSVisitor = { context, css, transparent in
        let value = Unmanaged<Result>.fromOpaque(context!).takeUnretainedValue()
        value.css = String(cString: css); value.transparent = transparent == 1
    }
    private let draft: DesktopSiteStyleDraftVisitor = { context, host, enabled, css, exact, valid in
        let value = Unmanaged<Result>.fromOpaque(context!).takeUnretainedValue()
        value.host = String(cString: host); value.enabled = enabled == 1; value.css = String(cString: css)
        value.exact = exact == 1; value.valid = valid == 1
    }
    private let request: DesktopSiteStyleRequestVisitor = { context, url, etag in
        let value = Unmanaged<Result>.fromOpaque(context!).takeUnretainedValue()
        value.url = String(cString: url); value.etag = String(cString: etag)
    }
    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), directory)
    }
    private func open(_ owner: DesktopWorkspace, cache: Data = Data(), missingBundle: Bool = false) throws
        -> UnsafeMutableRawPointer
    {
        let a = missingBundle ? Data() : bundled, b = missingBundle ? Data() : cleanup
        return try a.withUnsafeBytes { a in
            try b.withUnsafeBytes { b in
                try cache.withUnsafeBytes { cache in
                    try XCTUnwrap(
                        openDesktopSiteStyles(
                            Unmanaged.passUnretained(owner).toOpaque(),
                            a.bindMemory(to: UInt8.self).baseAddress, a.count, b.bindMemory(to: UInt8.self).baseAddress,
                            b.count,
                            cache.bindMemory(to: UInt8.self).baseAddress, cache.count))
                }
            }
        }
    }
    private func read(_ service: UnsafeMutableRawPointer, query: String = "") -> Result {
        let result = Result()
        XCTAssertEqual(
            query.withCString {
                visitDesktopSiteStyles(
                    service, $0,
                    Unmanaged.passUnretained(result).toOpaque(), state, row)
            }, 1)
        return result
    }
    private func resolve(_ service: UnsafeMutableRawPointer, _ url: String, privatePage: Bool = false) -> Result {
        let result = Result()
        XCTAssertEqual(
            url.withCString {
                resolveDesktopSiteStyles(
                    service, $0, privatePage ? 1 : 0,
                    Unmanaged.passUnretained(result).toOpaque(), css)
            }, 1)
        return result
    }
    private func edit(_ service: UnsafeMutableRawPointer, host: String, enabled: Bool, css: String) throws
        -> UnsafeMutableRawPointer
    {
        let initial = SiteTransparencyRule.normalizedHost(host) == nil ? "" : host
        let handle = try XCTUnwrap(initial.withCString { openDesktopSiteStyleDraft(service, $0) })
        XCTAssertEqual(
            host.withCString { host in css.withCString { editDesktopSiteStyleDraft(handle, host, enabled ? 1 : 0, $0) }
            }, 1)
        return handle
    }
    private func begin(_ service: UnsafeMutableRawPointer, force: Bool = true) -> (UnsafeMutableRawPointer?, Result) {
        let result = Result()
        return (
            beginDesktopSiteStyleUpdate(
                service, force ? 1 : 0,
                Unmanaged.passUnretained(result).toOpaque(), request), result
        )
    }
    private func prepare(
        _ request: UnsafeMutableRawPointer, url: String, status: Int32 = 200, bytes: Data,
        etag: String = "tag-one"
    ) -> UnsafeMutableRawPointer? {
        url.withCString { url in
            etag.withCString { etag in
                bytes.withUnsafeBytes { bytes in
                    prepareDesktopSiteStyleUpdate(
                        request, url, status, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, etag)
                }
            }
        }
    }

    func testCleanupOnlyAcceptsFeaturesOfTheDraftHost() throws {
        try withWorkspace { owner, _ in
            let service = try open(owner)
            defer { closeDesktopSiteStyles(service) }
            let draft = try XCTUnwrap(openDesktopSiteStyleDraft(service, "example.test"))
            defer { closeDesktopSiteStyleDraft(draft) }
            XCTAssertEqual(desktopSiteStyleCleanup(draft, "unknown", 1, nil, nil), 0)
            XCTAssertEqual(desktopSiteStyleCleanup(draft, "no-banner", 1, nil, nil), 1)
            XCTAssertEqual(saveDesktopSiteStyleDraft(draft, 0, nil), 0)
            let result = try XCTUnwrap(openDesktopSiteStyleDraft(service, "example.test"))
            defer { closeDesktopSiteStyleDraft(result) }
            var seen: Int32 = 0
            let read: DesktopCleanupVisitor = { context, _, _, _, on in
                context?.assumingMemoryBound(to: Int32.self).pointee = on
            }
            XCTAssertEqual(desktopSiteStyleCleanup(result, nil, 0, &seen, read), 1)
            XCTAssertEqual(seen, 1)
        }
    }

    func testDetachedBundleHasNoWorkspaceUntilGuardedUIAttachment() throws {
        try withWorkspace { owner, _ in
            let service = try bundled.withUnsafeBytes { a in
                try cleanup.withUnsafeBytes { b in
                    try XCTUnwrap(
                        openDesktopSiteStyles(
                            nil, a.bindMemory(to: UInt8.self).baseAddress, a.count,
                            b.bindMemory(to: UInt8.self).baseAddress, b.count, nil, 0))
                }
            }
            defer { closeDesktopSiteStyles(service) }
            let result = Result()
            XCTAssertEqual(
                visitDesktopSiteStyles(service, nil, Unmanaged.passUnretained(result).toOpaque(), state, row), 0)
            XCTAssertTrue(result.rows.isEmpty)
            XCTAssertNil(begin(service).0)
            XCTAssertEqual(attachDesktopSiteStyles(service, Unmanaged.passUnretained(owner).toOpaque()), 1)
            XCTAssertEqual(attachDesktopSiteStyles(service, Unmanaged.passUnretained(owner).toOpaque()), 0)
            XCTAssertEqual(read(service).count, 2)
        }
    }

    func testDefaultsSearchHostInheritanceAndPrivateInternalExclusions() throws {
        try withWorkspace { owner, _ in
            let service = try open(owner); defer { closeDesktopSiteStyles(service) }
            XCTAssertFalse(read(service).enabled)
            XCTAssertFalse(read(service).automatic)
            XCTAssertEqual(read(service, query: "SUB.EXAMPLE").rows, ["sub.example.test"])
            XCTAssertEqual(resolve(service, "https://example.test/").css, "")
            XCTAssertEqual(setDesktopBrowserPreference(Unmanaged.passUnretained(owner).toOpaque(), 5, 1, nil), 0)
            let style = resolve(service, "https://www.deep.example.test/path")
            XCTAssertTrue(style.transparent)
            XCTAssertTrue(style.css.hasPrefix("html{background:transparent!important}"))
            XCTAssertTrue(style.css.hasSuffix(".banner{display:none}"))
            XCTAssertFalse(resolve(service, "https://example.test/", privatePage: true).transparent)
            XCTAssertEqual(resolve(service, "https://example.test/", privatePage: true).css, "")
            XCTAssertEqual(resolve(service, "chrome://settings/").css, "")
            XCTAssertEqual(resolve(service, "https://unsupported.test/").css, "")
        }
    }

    func testDraftCancelSaveResetAndCleanupWithGlobalTransparencyOff() throws {
        try withWorkspace { owner, _ in
            let service = try open(owner); defer { closeDesktopSiteStyles(service) }
            let handle = try edit(service, host: "https://www.example.test/a", enabled: true, css: "main{opacity:.9}")
            closeDesktopSiteStyleDraft(handle)
            XCTAssertNil(owner.rawSnapshot?.preferences?.siteTransparencyRules.first)
            let saved = try edit(service, host: "https://www.example.test/a", enabled: true, css: "main{opacity:.9}")
            defer { closeDesktopSiteStyleDraft(saved) }
            XCTAssertEqual(saveDesktopSiteStyleDraft(saved, 0, nil), 0)
            XCTAssertEqual(owner.rawSnapshot?.preferences?.siteTransparencyRules.first?.host, "example.test")
            XCTAssertEqual(setDesktopBrowserPreference(Unmanaged.passUnretained(owner).toOpaque(), 5, 1, nil), 0)
            XCTAssertTrue(resolve(service, "https://sub.example.test/").css.hasSuffix("main{opacity:.9}"))
            try owner.mutate { workspace in
                workspace.preferences?.siteTransparencyRules[0].enabled = false
                workspace.preferences?.siteTransparencyRules[0].cleanup = ["no-banner": true]
            }
            XCTAssertFalse(resolve(service, "https://sub.example.test/").transparent)
            XCTAssertEqual(resolve(service, "https://sub.example.test/").css, ".banner{display:none}")
            XCTAssertEqual(setDesktopBrowserPreference(Unmanaged.passUnretained(owner).toOpaque(), 5, 0, nil), 0)
            XCTAssertEqual(resolve(service, "https://sub.example.test/").css, ".banner{display:none}")
            let reset = try XCTUnwrap("example.test".withCString { openDesktopSiteStyleDraft(service, $0) })
            defer { closeDesktopSiteStyleDraft(reset) }
            XCTAssertEqual(saveDesktopSiteStyleDraft(reset, 1, nil), 0)
            XCTAssertEqual(resolve(service, "https://example.test/").css, "")
            XCTAssertTrue(owner.rawSnapshot?.preferences?.siteTransparencyRules.isEmpty == true)
        }
    }

    func testDesktopEditPreservesIndependentStylesAndHiddenElements() throws {
        try withWorkspace { owner, _ in
            let host = "example.test"
            var rule = SiteTransparencyRule(host: host, enabled: false, css: "main{color:red}")
            rule.customCSSEnabled = true
            let path = try XCTUnwrap(SiteElementPath("body>aside:nth-child(2):nth-last-child(1)"))
            XCTAssertTrue(rule.hide(path))
            try owner.mutate { workspace in
                var preferences = BrowserPreferences()
                preferences.siteTransparencyRules = [rule]
                workspace.preferences = preferences
            }
            let service = try open(owner)
            defer { closeDesktopSiteStyles(service) }
            let draft = try edit(service, host: host, enabled: false, css: "main{color:blue}")
            defer { closeDesktopSiteStyleDraft(draft) }
            XCTAssertEqual(saveDesktopSiteStyleDraft(draft, 0, nil), 0)
            let result = resolve(service, "https://sub.example.test/")
            XCTAssertFalse(result.transparent)
            XCTAssertEqual(result.css, "\(path.selector) { display: none !important; }\nmain{color:blue}")
            XCTAssertEqual(resolve(service, "https://example.test/", privatePage: true).css, "")
        }
    }

    func testAppearancePreviewAndPickerRequireUnchangedStyles() throws {
        try withWorkspace { owner, _ in
            let service = try open(owner)
            defer { closeDesktopSiteStyles(service) }
            let first = try XCTUnwrap(openDesktopSiteStyleDraft(service, "www.plain.test"))
            defer { closeDesktopSiteStyleDraft(first) }
            let result = Result()
            let sink = Unmanaged.passUnretained(result).toOpaque()
            XCTAssertEqual(visitDesktopSiteStyleDraft(first, sink, draft), 1)
            XCTAssertFalse(result.enabled)
            XCTAssertEqual(result.host, "plain.test")
            XCTAssertEqual(desktopSiteAppearance(first, -1, nil, nil), 1)
            XCTAssertEqual(editDesktopSiteStyleDraft(first, "plain.test", 0, "body{color:red}"), 1)
            XCTAssertEqual(desktopSiteAppearance(first, 1, nil, nil), 1)
            let path = "body>div:nth-child(1):nth-last-child(1)"
            XCTAssertEqual(desktopSiteElement(first, ".banner", 1), 0)
            XCTAssertEqual(desktopSiteElement(first, path, 1), 1)
            XCTAssertEqual(desktopSiteElement(first, path, 1), 0)
            XCTAssertEqual(desktopSitePreview(first, "https://sub.plain.test/", sink, css), 0)
            XCTAssertEqual(desktopSitePreview(first, "https://plain.test/", sink, css), 1)
            XCTAssertFalse(result.transparent)
            XCTAssertEqual(result.css, "\(path) { display: none !important; }\nbody{color:red}")
            XCTAssertEqual(resolve(service, "https://plain.test/").css, "")
            XCTAssertEqual(saveDesktopSiteStyleDraft(first, 0, nil), 0)
            XCTAssertEqual(resolve(service, "https://sub.plain.test/").css, result.css)
            let second = try XCTUnwrap(openDesktopSiteStyleDraft(service, "plain.test"))
            defer { closeDesktopSiteStyleDraft(second) }
            XCTAssertEqual(
                desktopSiteAppearance(second, 0, sink) { context, _, label in
                    Unmanaged<Result>.fromOpaque(context!).takeUnretainedValue().rows.append(String(cString: label))
                }, 0)
            XCTAssertEqual(result.rows, ["div"])
            XCTAssertEqual(desktopSiteElement(second, path, 0), 1)
            XCTAssertEqual(desktopSitePreview(second, "https://plain.test/", sink, css), 1)
            XCTAssertEqual(result.css, "")
            let unrelated = try XCTUnwrap(openDesktopSiteStyleDraft(service, "example.test"))
            defer { closeDesktopSiteStyleDraft(unrelated) }
            XCTAssertEqual(saveDesktopSiteStyleDraft(unrelated, 0, nil), 0)
            XCTAssertEqual(desktopSitePreview(second, "https://plain.test/", sink, css), 0)
            XCTAssertNotEqual(saveDesktopSiteStyleDraft(second, 0, nil), 0)
            XCTAssertTrue(resolve(service, "https://plain.test/").css.contains(path))
        }
    }

    func testInvalidAndRefusedSavePreserveDraftAndEntireDurableState() throws {
        try withWorkspace { owner, directory in
            let service = try open(owner); defer { closeDesktopSiteStyles(service) }
            let invalid = try edit(service, host: "not a domain", enabled: true, css: "body{}")
            defer { closeDesktopSiteStyleDraft(invalid) }
            XCTAssertEqual(saveDesktopSiteStyleDraft(invalid, 0, nil), WorkspaceStatus.invalid.rawValue)
            let tooLarge = try edit(
                service, host: "example.test", enabled: true, css: String(repeating: "x", count: 100_001))
            defer { closeDesktopSiteStyleDraft(tooLarge) }
            XCTAssertEqual(saveDesktopSiteStyleDraft(tooLarge, 0, nil), WorkspaceStatus.invalid.rawValue)
            let valid = try edit(service, host: "example.test", enabled: true, css: "main{}")
            defer { closeDesktopSiteStyleDraft(valid) }
            let before = owner.rawSnapshot
            let path = directory.appendingPathComponent("workspace.json")
            let durableBefore = try Data(contentsOf: path)
            owner.visitSnapshot { _ in
                XCTAssertNotEqual(saveDesktopSiteStyleDraft(valid, 0, nil), WorkspaceStatus.ok.rawValue)
            }
            XCTAssertEqual(try Data(contentsOf: path), durableBefore)
            XCTAssertEqual(owner.rawSnapshot, before)
            let state = Result()
            XCTAssertEqual(visitDesktopSiteStyleDraft(valid, Unmanaged.passUnretained(state).toOpaque(), draft), 1)
            XCTAssertEqual(state.css, "main{}")
            XCTAssertTrue(state.valid)
        }
    }

    func testUpdatesValidatePublishCache304AndLoadOffline() throws {
        try withWorkspace { owner, directory in
            let service = try open(owner); defer { closeDesktopSiteStyles(service) }
            let (request, info) = begin(service)
            let pending = try XCTUnwrap(request); defer { closeDesktopSiteStyleUpdate(pending) }
            XCTAssertEqual(info.url, "https://raw.githubusercontent.com/sameerasw/my-internet/main/styles.json")
            XCTAssertTrue(read(service).updating)
            XCTAssertNil(begin(service).0)
            let bytes = Data(
                #"{"website":{"new.test.css":{"transparency":"html{background:transparent!important}"}}}"#.utf8)
            let prepared = try XCTUnwrap(prepare(pending, url: info.url, bytes: bytes))
            defer { closeDesktopPreparedSiteStyles(prepared) }
            let cache = directory.appendingPathComponent("site-styles-cache.json")
            XCTAssertEqual(cache.path.withCString { commitDesktopSiteStyleUpdate(service, pending, prepared, $0) }, 1)
            XCTAssertEqual(read(service).rows, ["new.test"])
            XCTAssertFalse(read(service).updating)
            XCTAssertGreaterThan(read(service).checked, 0)
            XCTAssertNil(begin(service, force: false).0)
            let offline = try open(owner, cache: Data(contentsOf: cache), missingBundle: true)
            defer { closeDesktopSiteStyles(offline) }
            XCTAssertEqual(read(offline).rows, ["new.test"])
            let (secondValue, secondInfo) = begin(service)
            let second = try XCTUnwrap(secondValue); defer { closeDesktopSiteStyleUpdate(second) }
            let unchanged = try XCTUnwrap(prepare(second, url: secondInfo.url, status: 304, bytes: Data(), etag: ""))
            defer { closeDesktopPreparedSiteStyles(unchanged) }
            XCTAssertEqual(cache.path.withCString { commitDesktopSiteStyleUpdate(service, second, unchanged, $0) }, 1)
            XCTAssertEqual(read(service).rows, ["new.test"])
        }
    }

    func testCorruptCacheAndInvalidUpdateLeaveBundledSitesAvailableForRetry() throws {
        try withWorkspace { owner, _ in
            let service = try open(owner, cache: Data("truncated".utf8))
            defer { closeDesktopSiteStyles(service) }
            let sites = ["example.test", "sub.example.test"]
            XCTAssertEqual(read(service).rows, sites)
            let (first, info) = begin(service)
            let pending = try XCTUnwrap(first)
            defer { closeDesktopSiteStyleUpdate(pending) }
            for css in ["   ", String(repeating: "x", count: 100_001)] {
                let data = Data(#"{"website":{"new.test.css":{"transparency":"\#(css)"}}}"#.utf8)
                XCTAssertNil(prepare(pending, url: info.url, bytes: data))
            }
            cancelDesktopSiteStyleUpdate(service, pending, 1)
            XCTAssertEqual(read(service).rows, sites)
            XCTAssertFalse(read(service).error.isEmpty)
            XCTAssertFalse(read(service).updating)
            let retry = try XCTUnwrap(begin(service).0)
            defer { closeDesktopSiteStyleUpdate(retry) }
            XCTAssertTrue(read(service).error.isEmpty)
            XCTAssertFalse(read(service).automatic)
            cancelDesktopSiteStyleUpdate(service, retry, 0)
        }
    }

    func testCancelledMalformedForeignAndFailedCacheDoNotReplaceCurrentCatalog() throws {
        try withWorkspace { owner, directory in
            let service = try open(owner); defer { closeDesktopSiteStyles(service) }
            let original = read(service).rows
            let (first, info) = begin(service)
            let pending = try XCTUnwrap(first); defer { closeDesktopSiteStyleUpdate(pending) }
            XCTAssertNil(prepare(pending, url: "https://foreign.test/styles.json", bytes: Data("{}".utf8)))
            XCTAssertNil(prepare(pending, url: info.url, bytes: Data("not json".utf8)))
            let bytes = Data(#"{"website":{"new.test.css":{"transparency":"body{background:transparent}"}}}"#.utf8)
            let prepared = try XCTUnwrap(prepare(pending, url: info.url, bytes: bytes))
            defer { closeDesktopPreparedSiteStyles(prepared) }
            cancelDesktopSiteStyleUpdate(service, pending, 0)
            let cache = directory.appendingPathComponent("cancelled.json")
            XCTAssertEqual(cache.path.withCString { commitDesktopSiteStyleUpdate(service, pending, prepared, $0) }, 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
            XCTAssertEqual(read(service).rows, original)
            let (nextValue, nextInfo) = begin(service)
            let next = try XCTUnwrap(nextValue); defer { closeDesktopSiteStyleUpdate(next) }
            let nextPrepared = try XCTUnwrap(prepare(next, url: nextInfo.url, bytes: bytes))
            defer { closeDesktopPreparedSiteStyles(nextPrepared) }
            XCTAssertEqual(
                directory.path.withCString { commitDesktopSiteStyleUpdate(service, next, nextPrepared, $0) }, 0)
            XCTAssertEqual(read(service).rows, original)
            XCTAssertFalse(read(service).error.isEmpty)
            XCTAssertFalse(read(service).updating)
        }
    }

    func testRedirectPolicyAndPreferenceValidationRemainShared() throws {
        let from = "https://raw.githubusercontent.com/a"
        XCTAssertEqual(
            from.withCString { from in
                "https://raw.githubusercontent.com/b".withCString { desktopSiteStyleRedirectAllowed(from, $0) }
            }, 1)
        for next in [
            "http://raw.githubusercontent.com/b", "https://elsewhere.test/b",
            "https://user:secret@raw.githubusercontent.com/b", "https://raw.githubusercontent.com:444/b",
        ] {
            XCTAssertEqual(
                from.withCString { from in next.withCString { desktopSiteStyleRedirectAllowed(from, $0) } }, 0)
        }
        try withWorkspace { owner, _ in
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            XCTAssertEqual(setDesktopBrowserPreference(handle, 6, 1, nil), 0)
            XCTAssertEqual(owner.rawSnapshot?.preferences?.automaticSiteStyleUpdates, true)
            XCTAssertEqual(setDesktopBrowserPreference(handle, 6, 3, nil), WorkspaceStatus.invalid.rawValue)
        }
    }
}
