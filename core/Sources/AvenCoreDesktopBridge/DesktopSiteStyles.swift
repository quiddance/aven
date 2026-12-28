import AvenCore
import Foundation

final class DesktopSiteStyles {
    weak var owner: DesktopWorkspace?
    var scriptsAttached = false
    var catalog: SiteStyleCatalog
    var hosts: Set<String>
    var revision: UInt64 = 0
    var policy: SiteStyleUpdatePolicy
    var lastChecked: Date?
    var error = ""
    var visiting = false
    fileprivate var pending: DesktopStyleRequest?

    init(owner: DesktopWorkspace?, styles: Data, cleanup: Data, cache: Data) throws {
        self.owner = owner
        if let cached = SiteStyleUpdatePolicy.loadCache(cache) {
            catalog = cached.catalog
            hosts = catalog.hosts
            policy = SiteStyleUpdatePolicy(saved: cached.cache)
            lastChecked = cached.cache.checkedAt
            return
        }
        let styles = try JSONDecoder().decode([String: String].self, from: styles)
        let cleanup = try JSONDecoder().decode([String: [SiteCleanupFeature]].self, from: cleanup)
        guard !styles.isEmpty || !cleanup.isEmpty,
            Set(styles.keys).union(cleanup.keys).count <= 5_000,
            styles.allSatisfy({
                SiteTransparencyRule.normalizedHost($0.key) == $0.key && $0.value.utf8.count <= 100_000
            }),
            cleanup.allSatisfy({ host, features in
                SiteTransparencyRule.normalizedHost(host) == host && features.count <= 256
                    && features.allSatisfy { !$0.id.isEmpty && $0.id.utf8.count <= 512 && $0.css.utf8.count <= 100_000 }
            })
        else { throw WorkspaceStatus.invalid }
        catalog = SiteStyleCatalog(styles: styles, cleanup: cleanup)
        hosts = catalog.hosts
        policy = SiteStyleUpdatePolicy()
    }

    fileprivate func finish(_ request: DesktopStyleRequest, error: String) {
        guard pending === request else { return }
        policy.finish(request.request)
        pending = nil
        self.error = error
    }
}

final class DesktopStyleDraft {
    weak var styles: DesktopSiteStyles?
    var rule = SiteTransparencyRule(host: "")
    var script: DesktopScriptBinding?
    var originalRules: [SiteTransparencyRule] = []
    var revision: UInt64 = 0
    var useCSS = false
    var requiresCurrentStyles = false
    var visiting = false
    init(styles: DesktopSiteStyles, host: String, preferences: BrowserPreferences) {
        self.styles = styles
        rebase(styles: styles, host: host, preferences: preferences)
    }

    func rebase(styles: DesktopSiteStyles, host: String, preferences: BrowserPreferences) {
        originalRules = preferences.siteTransparencyRules
        revision = styles.revision
        let initial = styles.catalog.appearanceDraft(for: host, inheriting: preferences.siteTransparencyRule(for: host))
        rule = initial
        useCSS = initial.editingCSS(transparent: preferences.transparentWebContent).customCSSEnabled == true
    }
    var valid: Bool { SiteTransparencyRule.normalizedHost(rule.host) != nil && rule.hasValidContent }
}

private final class DesktopStyleRequest {
    weak var owner: DesktopSiteStyles?
    let request: SiteStyleUpdatePolicy.Request
    let policy: SiteStyleUpdatePolicy
    let catalog: SiteStyleCatalog
    init(owner: DesktopSiteStyles, request: SiteStyleUpdatePolicy.Request) {
        self.owner = owner
        self.request = request
        policy = owner.policy
        catalog = owner.catalog
    }
}

private final class DesktopPreparedStyles {
    let request: DesktopStyleRequest
    let catalog: SiteStyleCatalog
    let cache: SiteStyleUpdatePolicy.Cache
    let encoded: Data
    init(request: DesktopStyleRequest, catalog: SiteStyleCatalog, cache: SiteStyleUpdatePolicy.Cache) throws {
        self.request = request
        self.catalog = catalog
        self.cache = cache
        encoded = try JSONEncoder().encode(cache)
    }
}

private func styleData(_ bytes: UnsafePointer<UInt8>?, _ count: Int, limit: Int) -> Data? {
    guard (0...limit).contains(count) else { return nil }
    if count == 0 { return Data() }
    return bytes.map { Data(bytes: $0, count: count) }
}

public typealias DesktopSiteStyleStateVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, Int32, Int32, Double, Int64, UnsafePointer<CChar>
    ) -> Void
public typealias DesktopSiteStyleRowVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32, Int32
    ) -> Void
public typealias DesktopSiteStyleCSSVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32
    ) -> Void
public typealias DesktopSiteStyleDraftVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, Int32, Int32
    ) -> Void
public typealias DesktopSiteStyleRequestVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>
    ) -> Void

@c(aven_core_site_styles_open)
public func openDesktopSiteStyles(
    _ workspace: UnsafeMutableRawPointer?, _ styles: UnsafePointer<UInt8>?, _ styleCount: Int,
    _ cleanup: UnsafePointer<UInt8>?, _ cleanupCount: Int, _ cache: UnsafePointer<UInt8>?, _ cacheCount: Int
) -> UnsafeMutableRawPointer? {
    guard let styles = styleData(styles, styleCount, limit: 8_000_000),
        let cleanup = styleData(cleanup, cleanupCount, limit: 8_000_000), styles.count + cleanup.count <= 8_000_000,
        let cache = styleData(cache, cacheCount, limit: 12_000_000),
        let value = try? DesktopSiteStyles(
            owner: workspace.map { Unmanaged<DesktopWorkspace>.fromOpaque($0).takeUnretainedValue() },
            styles: styles, cleanup: cleanup, cache: cache)
    else { return nil }
    return Unmanaged.passRetained(value).toOpaque()
}

// Bundle parsing can be independent of the workspace. Only a surviving UI
// owner attaches its weak workspace before any policy/read/write operation.
@c(aven_core_site_styles_attach)
public func attachDesktopSiteStyles(_ handle: UnsafeMutableRawPointer?, _ workspace: UnsafeMutableRawPointer?) -> Int32
{
    guard let handle, let workspace else { return 0 }
    let styles = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard styles.owner == nil, !styles.visiting, styles.pending == nil else { return 0 }
    styles.owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    return 1
}

@c(aven_core_site_styles_close)
public func closeDesktopSiteStyles(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopSiteStyles>.fromOpaque(handle).release() }
}

@c(aven_core_site_styles_visit)
public func visitDesktopSiteStyles(
    _ handle: UnsafeMutableRawPointer?, _ query: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?,
    _ state: DesktopSiteStyleStateVisitor?, _ row: DesktopSiteStyleRowVisitor?
) -> Int32 {
    guard let handle, let state, let row, let query = query.map({ String(validatingCString: $0) }) ?? "",
        query.utf8.count <= 16_384
    else { return 0 }
    let styles = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !styles.visiting, let owner = styles.owner, !owner.visiting else { return 0 }
    styles.visiting = true
    defer { styles.visiting = false }
    var visited = false
    owner.visitSnapshot { workspace in
        let preferences = workspace.preferences ?? BrowserPreferences()
        styles.error.withCString {
            state(
                context, preferences.transparentWebContent ? 1 : 0, preferences.automaticSiteStyleUpdates ? 1 : 0,
                styles.pending == nil ? 0 : 1, styles.lastChecked?.timeIntervalSince1970 ?? 0,
                Int64(styles.hosts.count), $0)
        }
        for host in preferences.transparencyHosts(catalog: styles.hosts, matching: query) {
            let custom = preferences.customTransparencyRule(for: host)
            host.withCString { row(context, $0, custom == nil ? 0 : 1, custom?.enabled == false ? 0 : 1) }
        }
        visited = true
    }
    return visited ? 1 : 0
}

@c(aven_core_site_styles_resolve)
public func resolveDesktopSiteStyles(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ isPrivate: Int32,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSiteStyleCSSVisitor?
) -> Int32 {
    guard let handle, let visitor, isPrivate == 0 || isPrivate == 1 else { return 0 }
    let service = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !service.visiting, let owner = service.owner, !owner.visiting, let workspace = owner.snapshot else {
        return 0
    }
    var css = "", transparent = false
    if isPrivate == 0, let address = address.flatMap({ String(validatingCString: $0) }),
        let host = SiteTransparencyRule.normalizedHost(address)
    {
        let preferences = workspace.preferences ?? BrowserPreferences()
        if let rule = preferences.siteTransparencyRule(for: host) {
            css = service.catalog.resolvedCSS(for: rule, transparent: preferences.transparentWebContent)
            transparent = preferences.transparentWebContent && rule.enabled && !css.isEmpty
        } else if preferences.transparentWebContent {
            let hosts = service.hosts
            var candidate = host
            while !candidate.isEmpty {
                if hosts.contains(candidate) {
                    css = service.catalog.resolvedCSS(for: SiteTransparencyRule(host: candidate), transparent: true)
                    transparent = !css.isEmpty
                    break
                }
                guard let dot = candidate.firstIndex(of: ".") else { break }
                candidate = String(candidate[candidate.index(after: dot)...])
            }
        }
    }
    service.visiting = true
    defer { service.visiting = false }
    css.withCString { visitor(context, $0, transparent ? 1 : 0) }
    return 1
}

@c(aven_core_site_style_draft_open)
public func openDesktopSiteStyleDraft(
    _ handle: UnsafeMutableRawPointer?, _ requestedHost: UnsafePointer<CChar>?
) -> UnsafeMutableRawPointer? {
    guard let handle, let requested = requestedHost.map({ String(validatingCString: $0) }) ?? "" else { return nil }
    let styles = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !styles.visiting, let owner = styles.owner, !owner.visiting, let workspace = owner.snapshot else {
        return nil
    }
    guard requested.isEmpty || SiteTransparencyRule.normalizedHost(requested) != nil else { return nil }
    let host = SiteTransparencyRule.normalizedHost(requested) ?? ""
    return Unmanaged.passRetained(
        DesktopStyleDraft(
            styles: styles, host: host,
            preferences: workspace.preferences ?? BrowserPreferences())
    ).toOpaque()
}

@c(aven_core_site_style_draft_close)
public func closeDesktopSiteStyleDraft(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopStyleDraft>.fromOpaque(handle).release() }
}

@c(aven_core_site_style_draft_edit)
public func editDesktopSiteStyleDraft(
    _ handle: UnsafeMutableRawPointer?, _ host: UnsafePointer<CChar>?, _ enabled: Int32, _ css: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, enabled == 0 || enabled == 1,
        let host = host.flatMap({ String(validatingCString: $0) }), host.utf8.count <= 16_384,
        let css = css.flatMap({ String(validatingCString: $0) }), css.utf8.count <= 400_000
    else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting,
        let owner = styles.owner, !owner.visiting, owner.snapshot != nil
    else { return 0 }
    draft.rule.host = host
    draft.rule.enabled = enabled == 1
    draft.rule.css = css
    return 1
}

public typealias DesktopHiddenVisitor =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void

// The optional choice distinguishes an explicit editor save from a cleanup or
// picker change. Those must preserve the legacy transparency dependency.
@c(aven_core_site_appearance)
public func desktopSiteAppearance(
    _ handle: UnsafeMutableRawPointer?, _ choice: Int32, _ context: UnsafeMutableRawPointer?,
    _ hidden: DesktopHiddenVisitor?
) -> Int32 {
    guard let handle, (-1...1).contains(choice) else { return -1 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, owner.snapshot != nil
    else { return -1 }
    if choice >= 0 {
        draft.useCSS = choice == 1
        draft.rule.customCSSEnabled = draft.useCSS
        draft.requiresCurrentStyles = true
    }
    draft.visiting = true
    defer { draft.visiting = false }
    if let hidden {
        for element in draft.rule.hiddenElements ?? [] {
            element.selector.withCString { selector in
                element.label.withCString { hidden(context, selector, $0) }
            }
        }
    }
    return draft.useCSS ? 1 : 0
}

@c(aven_core_site_element)
public func desktopSiteElement(
    _ handle: UnsafeMutableRawPointer?, _ selector: UnsafePointer<CChar>?, _ hide: Int32
) -> Int32 {
    guard let handle, let selector, let path = String(validatingCString: selector), let element = SiteElementPath(path)
    else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, let snapshot = owner.snapshot, draft.revision == styles.revision,
        draft.originalRules == (snapshot.preferences ?? BrowserPreferences()).siteTransparencyRules
    else { return 0 }
    draft.requiresCurrentStyles = true
    if hide == 1 { return draft.rule.hide(element) ? 1 : 0 }
    guard hide == 0, draft.rule.hiddenElements?.contains(element) == true else { return 0 }
    draft.rule.restore(element)
    return 1
}

@c(aven_core_site_tint_get)
public func getDesktopSiteTint(
    _ handle: UnsafeMutableRawPointer?, _ hue: UnsafeMutablePointer<Double>?, _ strength: UnsafeMutablePointer<Double>?
) -> Int32 {
    guard let handle, let hue, let strength else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, owner.snapshot != nil
    else { return 0 }
    hue.pointee = draft.rule.tint?.hue ?? 0
    strength.pointee = draft.rule.tint?.strength ?? 0
    return 1
}

@c(aven_core_site_tint_set)
public func setDesktopSiteTint(_ handle: UnsafeMutableRawPointer?, _ hue: Double, _ strength: Double) -> Int32 {
    guard let handle, let tint = SiteTint(hue: hue == 1 ? 0 : hue, strength: strength) else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, owner.snapshot != nil
    else { return 0 }
    draft.rule.tint = strength == 0 ? nil : tint
    draft.requiresCurrentStyles = true
    return 1
}

@c(aven_core_site_preview_allowed)
public func desktopSitePreviewAllowed(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let space, let profile, let spaceID = UUID(uuidString: String(cString: space)),
        let profileID = UUID(uuidString: String(cString: profile))
    else { return 0 }
    let service = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !service.visiting, let owner = service.owner, !owner.visiting, let workspace = owner.snapshot,
        let item = workspace.spaces.first(where: { $0.id == spaceID }), item.protection == nil,
        workspace.profiles.contains(where: { $0.id == profileID }),
        workspace.protectedSpace(forProfile: profileID) == nil
    else { return 0 }
    return 1
}

@c(aven_core_site_preview)
public func desktopSitePreview(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopSiteStyleCSSVisitor?
) -> Int32 {
    guard let handle, let visitor, let address, let url = String(validatingCString: address) else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, let snapshot = owner.snapshot, let rule = draft.rule.normalized(),
        rule.host == SiteTransparencyRule.normalizedHost(url), draft.revision == styles.revision
    else { return 0 }
    let preferences = snapshot.preferences ?? BrowserPreferences()
    guard draft.originalRules == preferences.siteTransparencyRules else { return 0 }
    draft.visiting = true
    defer { draft.visiting = false }
    let enabled = preferences.transparentWebContent
    let css = styles.catalog.resolvedCSS(for: rule, transparent: enabled)
    css.withCString { visitor(context, $0, enabled && rule.enabled && !css.isEmpty ? 1 : 0) }
    return 1
}

@c(aven_core_site_style_draft_visit)
public func visitDesktopSiteStyleDraft(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSiteStyleDraftVisitor?
) -> Int32 {
    guard let handle, let visitor else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, let workspace = owner.snapshot
    else { return 0 }
    draft.visiting = true
    defer { draft.visiting = false }
    let exact =
        SiteTransparencyRule.normalizedHost(draft.rule.host).flatMap {
            (workspace.preferences ?? BrowserPreferences()).customTransparencyRule(for: $0)
        } != nil
    draft.rule.host.withCString { host in
        draft.rule.css.withCString { css in
            visitor(context, host, draft.rule.enabled ? 1 : 0, css, exact ? 1 : 0, draft.valid ? 1 : 0)
        }
    }
    return 1
}

@c(aven_core_site_style_draft_save)
public func saveDesktopSiteStyleDraft(
    _ handle: UnsafeMutableRawPointer?, _ reset: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var result = WorkspaceStatus.invalid
    if let handle, reset == 0 || reset == 1 {
        let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
        if !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
            !owner.visiting, let host = SiteTransparencyRule.normalizedHost(draft.rule.host), reset == 1 || draft.valid
        {
            do {
                try owner.mutate { workspace in
                    let old = workspace.preferences ?? BrowserPreferences()
                    if draft.requiresCurrentStyles {
                        guard draft.originalRules == old.siteTransparencyRules, draft.revision == styles.revision else {
                            throw WorkspaceStatus.invalid
                        }
                    }
                    guard reset == 0 || old.customTransparencyRule(for: host) != nil else {
                        throw WorkspaceStatus.invalid
                    }
                    guard
                        workspace.updateBrowserPreferences({ preferences in
                            preferences.siteTransparencyRules.removeAll { $0.host == host }
                            if reset == 0 {
                                var rule = draft.rule
                                rule.host = host
                                preferences.siteTransparencyRules.append(rule)
                            }
                        }) != nil
                    else { throw WorkspaceStatus.invalid }
                }
                styles.revision &+= 1
                // The script tab may keep this draft open after a successful appearance save.
                let preferences = owner.snapshot?.preferences ?? BrowserPreferences()
                draft.rebase(styles: styles, host: host, preferences: preferences)
                result = .ok
            } catch { result = error as? WorkspaceStatus ?? .ioError }
        }
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

@c(aven_core_site_styles_update_begin)
public func beginDesktopSiteStyleUpdate(
    _ handle: UnsafeMutableRawPointer?, _ force: Int32, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopSiteStyleRequestVisitor?
) -> UnsafeMutableRawPointer? {
    guard let handle, force == 0 || force == 1, let visitor else { return nil }
    let styles = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !styles.visiting, styles.pending == nil, let owner = styles.owner, !owner.visiting,
        owner.snapshot != nil, let request = styles.policy.begin(force: force == 1, now: Date())
    else { return nil }
    let pending = DesktopStyleRequest(owner: styles, request: request)
    styles.pending = pending
    styles.error = ""
    styles.visiting = true
    SiteStyleUpdatePolicy.sourceURL.absoluteString.withCString { url in
        (request.etag ?? "").withCString { visitor(context, url, $0) }
    }
    styles.visiting = false
    return Unmanaged.passRetained(pending).toOpaque()
}

@c(aven_core_site_styles_update_cancel)
public func cancelDesktopSiteStyleUpdate(
    _ handle: UnsafeMutableRawPointer?, _ request: UnsafeMutableRawPointer?, _ failed: Int32
) {
    guard let handle, let request else { return }
    let styles = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !styles.visiting else { return }
    let pending = Unmanaged<DesktopStyleRequest>.fromOpaque(request).takeUnretainedValue()
    styles.finish(pending, error: failed == 1 ? "Couldn’t update styles. Your current styles are still available." : "")
}

@c(aven_core_site_styles_update_close)
public func closeDesktopSiteStyleUpdate(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopStyleRequest>.fromOpaque(handle).release() }
}

@c(aven_core_site_styles_update_prepare)
public func prepareDesktopSiteStyleUpdate(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ status: Int32,
    _ bytes: UnsafePointer<UInt8>?, _ count: Int, _ etag: UnsafePointer<CChar>?
) -> UnsafeMutableRawPointer? {
    guard let handle, let address = address.flatMap({ String(validatingCString: $0) }),
        let data = styleData(bytes, count, limit: SiteStyleUpdatePolicy.maximumCatalogSize)
    else { return nil }
    let request = Unmanaged<DesktopStyleRequest>.fromOpaque(handle).takeUnretainedValue()
    do {
        let payload = try request.policy.payload(url: URL(string: address), status: Int(status), data: data)
        let raw: Data, catalog: SiteStyleCatalog
        switch payload {
        case .unchanged(let bytes): raw = bytes; catalog = request.catalog
        case .replace(let bytes): raw = bytes; catalog = try SiteStyleCatalog.parse(bytes)
        }
        let cache = request.policy.cache(
            request.request, data: raw, status: Int(status),
            etag: etag.flatMap { String(validatingCString: $0) })
        return Unmanaged.passRetained(try DesktopPreparedStyles(request: request, catalog: catalog, cache: cache))
            .toOpaque()
    } catch { return nil }
}

@c(aven_core_site_styles_update_commit)
public func commitDesktopSiteStyleUpdate(
    _ handle: UnsafeMutableRawPointer?, _ request: UnsafeMutableRawPointer?, _ prepared: UnsafeMutableRawPointer?,
    _ cachePath: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let requestPointer = request, let preparedPointer = prepared,
        let path = cachePath.flatMap({ String(validatingCString: $0) }), !path.isEmpty
    else { return 0 }
    let styles = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    let request = Unmanaged<DesktopStyleRequest>.fromOpaque(requestPointer).takeUnretainedValue()
    let prepared = Unmanaged<DesktopPreparedStyles>.fromOpaque(preparedPointer).takeUnretainedValue()
    guard !styles.visiting, styles.pending === request, prepared.request === request,
        let owner = styles.owner, !owner.visiting, owner.snapshot != nil
    else { return 0 }
    do {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try prepared.encoded.write(to: url, options: .atomic)
        styles.policy.didWrite(prepared.cache)
        if styles.catalog != prepared.catalog { styles.revision &+= 1 }
        styles.catalog = prepared.catalog
        styles.hosts = prepared.catalog.hosts
        styles.lastChecked = prepared.cache.checkedAt
        styles.finish(request, error: "")
        return 1
    } catch {
        styles.finish(request, error: "Couldn’t update styles. Your current styles are still available.")
        return 0
    }
}

@c(aven_core_site_styles_prepared_close)
public func closeDesktopPreparedSiteStyles(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopPreparedStyles>.fromOpaque(handle).release() }
}

@c(aven_core_site_styles_redirect_allowed)
public func desktopSiteStyleRedirectAllowed(_ previous: UnsafePointer<CChar>?, _ next: UnsafePointer<CChar>?) -> Int32 {
    guard let previous = previous.flatMap({ String(validatingCString: $0) }),
        let next = next.flatMap({ String(validatingCString: $0) })
    else { return 0 }
    return SiteStyleUpdatePolicy.permitsRedirect(from: URL(string: previous), to: URL(string: next)) ? 1 : 0
}

public typealias DesktopCleanupVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32
    ) -> Void

// Read the draft's own catalog. Never accept CSS or feature keys from another site.
@c(aven_core_site_style_cleanup)
public func desktopSiteStyleCleanup(
    _ handle: UnsafeMutableRawPointer?, _ key: UnsafePointer<CChar>?, _ enabled: Int32,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopCleanupVisitor?
) -> Int32 {
    guard let handle else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let styles = draft.styles, !styles.visiting, let owner = styles.owner,
        !owner.visiting, let workspace = owner.snapshot,
        let host = SiteTransparencyRule.normalizedHost(draft.rule.host)
    else { return 0 }
    let features = styles.catalog.cleanupFeatures(for: host)
    if let key {
        guard let id = String(validatingCString: key), enabled == 0 || enabled == 1,
            features.contains(where: { $0.preferenceID == id })
        else { return 0 }
        draft.rule.cleanup[id] = enabled == 1
    }
    guard let visitor else { return 1 }
    let defaultOn = (workspace.preferences ?? BrowserPreferences()).transparentWebContent
    draft.visiting = true
    defer { draft.visiting = false }
    for feature in features {
        let on = draft.rule.cleanupEnabled(feature, defaultEnabled: defaultOn)
        feature.preferenceID.withCString { id in
            feature.title.withCString { title in
                (feature.detail ?? "").withCString { visitor(context, id, title, $0, on ? 1 : 0) }
            }
        }
    }
    return 1
}
