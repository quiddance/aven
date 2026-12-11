import AvenCore
import Foundation

final class WeakGlanceLinkPlan {
    weak var value: DesktopGlanceLinkPlan?
    init(_ value: DesktopGlanceLinkPlan) { self.value = value }
}

// An owned, UI-sequence intent. It survives only the exact source preview's
// consented replacement; it never grants authority from a regular tab/window.
final class DesktopGlanceLinkPlan {
    weak var owner: DesktopWorkspace?
    let id = UUID()
    let sourceID: UUID, sourcePage: UUID, sourceProfile: UUID
    let sourceRevision: UInt64, sourceURL: URL
    let ownerID: UUID, ownerPage: UUID
    let ownerRevision: UInt64
    let address: URL, flags: UInt32, quickView: Bool
    let record: GlanceRecord
    let sourceWasPreview: Bool
    var replacementCloseToken: UUID?
    var sourceClosedWithConsent = false
    var consumed = false

    init?(
        owner: DesktopWorkspace, sourceID: UUID, sourcePage: UUID, profile: UUID,
        revision: UInt64, sourceURL: URL, address: URL, flags: UInt32
    ) {
        guard !owner.visiting, flags & ~UInt32(31) == 0, (flags & 19).nonzeroBitCount <= 1,
            owner.profileIsAccessible(profile), let workspace = owner.snapshot,
            let source = owner.glances.openContext(for: sourceID, page: sourcePage), source.profile == profile,
            source.navigationRevision == revision, source.navigation?.url == sourceURL,
            let ownerID = owner.glances.owner(of: sourceID),
            let root = source.kind.isQuickView ? owner.glances.openContextByID(ownerID) : source,
            !root.kind.isQuickView, root.independent,
            let quick = Self.presentation(workspace, address: address, flags: flags),
            case .create(let record) = workspace.auxiliaryOpen(
                address, profileID: profile,
                quickView: quick, isPrivate: false, onboarding: false, webLink: true, existingGlances: []),
            workspace.profiles.contains(where: { $0.id == record.profileID }),
            owner.profileIsAccessible(record.profileID)
        else { return nil }
        self.owner = owner; self.sourceID = sourceID; self.sourcePage = sourcePage; sourceProfile = profile
        sourceRevision = revision; self.sourceURL = sourceURL; self.ownerID = ownerID
        ownerPage = root.page; ownerRevision = root.navigationRevision
        self.address = address; self.flags = flags; quickView = quick; self.record = record
        sourceWasPreview = source.kind.isQuickView
    }
    deinit { owner?.glances.linkPlans.removeValue(forKey: id) }
    static func presentation(_ workspace: Workspace, address: URL, flags: UInt32) -> Bool? {
        guard ["http", "https"].contains(address.scheme?.lowercased() ?? ""), address.host != nil else { return nil }
        let mode = (workspace.preferences ?? BrowserPreferences()).linkPresentation(
            address, openerPinned: false,
            glanceChord: flags & 16 != 0, shiftOnly: flags & 1 != 0, noModifiers: flags & 2 != 0,
            fromContextMenu: flags & 8 != 0, opensNewPage: flags & 4 != 0)
        if let mode { return mode == .quickView }
        // Mac's auxiliaryPageCreated keeps ordinary/context-menu new pages in
        // independent Glances even when no preview modifier was selected.
        return flags & 4 != 0 ? false : nil
    }
    func valid() -> Bool {
        guard !consumed, let owner, !owner.visiting, let workspace = owner.snapshot,
            owner.profileIsAccessible(sourceProfile), owner.profileIsAccessible(record.profileID),
            let root = owner.glances.openContext(for: ownerID, page: ownerPage),
            root.navigationRevision == ownerRevision, !root.kind.isQuickView,
            Self.presentation(workspace, address: address, flags: flags) == quickView,
            case .create(let current) = workspace.auxiliaryOpen(
                address, profileID: sourceProfile,
                quickView: quickView, isPrivate: false, onboarding: false, webLink: true, existingGlances: []),
            current.profileID == record.profileID
        else { return false }
        if sourceWasPreview && sourceClosedWithConsent { return true }
        guard let source = owner.glances.openContext(for: sourceID, page: sourcePage) else { return false }
        return source.profile == sourceProfile && source.navigationRevision == sourceRevision
            && source.navigation?.url == sourceURL
    }
}

private func auxiliaryOwner(_ handle: UnsafeMutableRawPointer?) -> DesktopWorkspace? {
    handle.map { Unmanaged<DesktopWorkspace>.fromOpaque($0).takeUnretainedValue() }
}
private func auxiliaryUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
}
private func auxiliaryURL(_ value: UnsafePointer<CChar>?) -> URL? {
    guard let value, let string = String(validatingCString: value), string.utf8.count <= 16_384,
        let url = URL(string: string), isDesktopPage(url)
    else { return nil }
    return url
}
@c(aven_core_links_auxiliary_revision)
public func desktopGlanceLinkRevision(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ revision: UnsafeMutablePointer<UInt64>?
) -> Int32 {
    guard let owner = auxiliaryOwner(handle), !owner.visiting, let id = auxiliaryUUID(id),
        let page = auxiliaryUUID(page),
        let profile = auxiliaryUUID(profile), owner.profileIsAccessible(profile), let revision,
        let source = owner.glances.openContext(for: id, page: page), source.profile == profile
    else { return 0 }
    revision.pointee = source.navigationRevision
    return 1
}
@c(aven_core_links_auxiliary_child)
public func desktopGlancePreviewChild(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let owner = auxiliaryOwner(handle), !owner.visiting, let id = auxiliaryUUID(id),
        let page = auxiliaryUUID(page),
        let source = owner.glances.openContext(for: id, page: page), owner.profileIsAccessible(source.profile),
        let child = owner.glances.preview(for: id)
    else { return nil }
    return copyString(child.uuidString)
}
@c(aven_core_links_auxiliary_plan)
public func createDesktopGlanceLinkPlan(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ revision: UInt64,
    _ sourceURL: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?, _ flags: UInt32,
    _ resolvedMode: UnsafeMutablePointer<Int32>?
) -> UnsafeMutableRawPointer? {
    resolvedMode?.pointee = 0
    guard let owner = auxiliaryOwner(handle), let address = auxiliaryURL(address), flags & ~UInt32(31) == 0,
        (flags & 19).nonzeroBitCount <= 1, let workspace = owner.snapshot,
        let quick = DesktopGlanceLinkPlan.presentation(workspace, address: address, flags: flags)
    else { return nil }
    resolvedMode?.pointee = quick ? 1 : 2
    guard let id = auxiliaryUUID(id), let page = auxiliaryUUID(page),
        let profile = auxiliaryUUID(profile), let sourceURL = auxiliaryURL(sourceURL),
        let plan = DesktopGlanceLinkPlan(
            owner: owner, sourceID: id, sourcePage: page, profile: profile,
            revision: revision, sourceURL: sourceURL, address: address, flags: flags)
    else { return nil }
    owner.glances.linkPlans[plan.id] = WeakGlanceLinkPlan(plan)
    return Unmanaged.passRetained(plan).toOpaque()
}
public typealias DesktopGlanceLinkVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32,
        UnsafePointer<CChar>, UnsafePointer<CChar>
    ) -> Void
@c(aven_core_links_auxiliary_plan_visit)
public func visitDesktopGlanceLinkPlan(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?,
    _ visit: DesktopGlanceLinkVisitor?
) -> Int32 {
    guard let handle, let visit else { return 0 }
    let plan = Unmanaged<DesktopGlanceLinkPlan>.fromOpaque(handle).takeUnretainedValue()
    guard plan.valid() else { return 0 }
    plan.record.profileID.uuidString.withCString { profile in
        plan.ownerID.uuidString.withCString {
            visit(context, plan.quickView ? 1 : 2, profile, $0)
        }
    }
    return 1
}
@c(aven_core_links_auxiliary_plan_begin)
public func beginDesktopGlanceLinkPlan(_ handle: UnsafeMutableRawPointer?, _ page: UnsafePointer<CChar>?)
    -> UnsafeMutablePointer<CChar>?
{
    guard let handle, let page = auxiliaryUUID(page) else { return nil }
    let plan = Unmanaged<DesktopGlanceLinkPlan>.fromOpaque(handle).takeUnretainedValue()
    return plan.owner?.beginGlanceLink(plan, page: page).map { copyString($0.uuidString) }
}
@c(aven_core_links_auxiliary_plan_destroy)
public func destroyDesktopGlanceLinkPlan(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopGlanceLinkPlan>.fromOpaque(handle).release() }
}
