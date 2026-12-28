import AvenCore
import Foundation

public typealias DesktopSiteScriptHash =
    @convention(c) (UnsafePointer<UInt8>, Int, UnsafeMutablePointer<UInt8>) -> Void

public typealias DesktopSiteScriptVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, Int32, Int32
    ) -> Void

@c(aven_core_site_script_attach)
public func attachDesktopSiteScripts(_ handle: UnsafeMutableRawPointer?, _ hash: DesktopSiteScriptHash?) -> Int32 {
    guard let handle, let hash else { return 0 }
    let service = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard !service.visiting, let owner = service.owner, !owner.visiting, owner.snapshot != nil else { return 0 }
    // All ordinary windows of this workspace must observe the same revisions and revocations.
    if owner.file.siteScripts == nil {
        owner.visiting = true
        defer { owner.visiting = false }
        owner.file.siteScripts = SiteScripts(workspace: owner.file.url) { data in
            var digest = [UInt8](repeating: 0, count: 32)
            data.withUnsafeBytes { buffer in
                if let bytes = buffer.bindMemory(to: UInt8.self).baseAddress { hash(bytes, buffer.count, &digest) }
            }
            return Data(digest)
        }
    }
    service.scriptsAttached = owner.file.siteScripts?.available == true
    return service.scriptsAttached ? 1 : 0
}

// Never derive this scope from a CSS override. Chromium supplies a canonical
// security origin, the tab profile and the Space of the opening document.
struct DesktopScriptBinding {
    private enum Action: Int32 {
        case saveDisabled, enable, disable, delete, run
    }

    let space: UUID
    let key: SiteScriptKey
    private var original: SiteScripts.Entry?
    private var pending: (action: Action, source: String)?

    init?(
        _ service: DesktopSiteStyles, _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
        _ origin: UnsafePointer<CChar>?
    ) {
        guard let space, let profile, let origin,
            let id = UUID(uuidString: String(cString: space)),
            let profileID = UUID(uuidString: String(cString: profile)),
            let origin = String(validatingCString: origin),
            let key = SiteScriptKey(profile: profileID, origin: origin),
            let scripts = service.owner?.file.siteScripts
        else { return nil }
        self.space = id
        self.key = key
        original = scripts.entry(for: key)
        guard profileName(service) != nil else { return nil }
    }

    func profileName(_ service: DesktopSiteStyles) -> String? {
        guard service.scriptsAttached, !service.visiting, let owner = service.owner,
            !owner.visiting, let workspace = owner.snapshot,
            let current = workspace.spaces.first(where: { $0.id == space }),
            current.protection == nil, current.usesProfile(key.profile),
            workspace.protectedSpace(forProfile: key.profile) == nil,
            let scripts = owner.file.siteScripts, scripts.available, scripts.entry(for: key) == original
        else { return nil }
        return workspace.profiles.first { $0.id == key.profile }?.name
    }

    func visit(
        _ service: DesktopSiteStyles, _ context: UnsafeMutableRawPointer?,
        _ visitor: DesktopSiteScriptVisitor, approvedOnly: Bool
    ) -> Int32 {
        guard let label = profileName(service), let owner = service.owner,
            !approvedOnly || original?.enabled == true
        else { return 0 }
        owner.visiting = true
        defer { owner.visiting = false }
        let pending = owner.file.siteScripts?.pendingRevocations.contains(key) == true
        key.origin.withCString { origin in
            label.withCString { name in
                (original?.code ?? "").withCString {
                    visitor(
                        context, origin, name, $0, original == nil ? 0 : 1, original?.enabled == true ? 1 : 0,
                        pending ? 1 : 0)
                }
            }
        }
        return 1
    }

    mutating func change(
        _ scripts: SiteScripts, action value: Int32, source: UnsafePointer<CChar>?, confirmed: Int32
    ) throws -> Int32 {
        let request = pending
        pending = nil
        guard let action = Action(rawValue: value), confirmed == 0 || confirmed == 1 else {
            throw SiteScripts.Failure.invalid
        }
        let change: SiteScripts.Change
        switch action {
        case .disable: change = .disable
        case .delete: change = .delete
        case .saveDisabled, .enable, .run:
            guard let source, let code = String(validatingCString: source) else { throw SiteScripts.Failure.invalid }
            if action != .saveDisabled {
                let previous = confirmed == 1 && request?.action == action ? request?.source : nil
                let result = try scripts.runDecision(code, for: key, original: original, confirmed: previous)
                if result == .confirm {
                    pending = (action, code)
                    return 1
                }
                if action == .run { return 2 }
            }
            change = action == .enable ? .confirmed(code) : .saveDisabled(code)
        }
        // Include failed revocations so the same editor can retry the disabled record.
        defer { original = scripts.entry(for: key) }
        try scripts.apply(change, to: key, replacing: original)
        return 2
    }
}

@c(aven_core_site_script_bind)
public func bindDesktopSiteScript(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ origin: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, draft.script == nil, let service = draft.styles,
        let binding = DesktopScriptBinding(service, space, profile, origin),
        let host = binding.key.appearanceHost, host == SiteTransparencyRule.normalizedHost(draft.rule.host)
    else { return 0 }
    draft.script = binding
    return 1
}

@c(aven_core_site_script_read)
public func readDesktopSiteScript(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSiteScriptVisitor?
) -> Int32 {
    guard let handle, let visitor else { return 0 }
    let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let binding = draft.script, let service = draft.styles else { return 0 }
    return binding.visit(service, context, visitor, approvedOnly: false)
}

@c(aven_core_site_script_change)
public func changeDesktopSiteScript(
    _ handle: UnsafeMutableRawPointer?, _ value: Int32, _ source: UnsafePointer<CChar>?, _ confirmed: Int32,
    _ message: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    message?.pointee = nil
    do {
        guard let handle else { throw SiteScripts.Failure.invalid }
        let draft = Unmanaged<DesktopStyleDraft>.fromOpaque(handle).takeUnretainedValue()
        guard !draft.visiting, let service = draft.styles, var binding = draft.script,
            binding.profileName(service) != nil, let owner = service.owner, let scripts = owner.file.siteScripts
        else { throw SiteScripts.Failure.stale }
        owner.visiting = true
        defer {
            draft.script = binding
            owner.visiting = false
        }
        return try binding.change(scripts, action: value, source: source, confirmed: confirmed)
    } catch SiteScripts.Failure.stale {
        message?.pointee = copyString("This site or script changed. Reopen the editor to review it.")
    } catch SiteScripts.Failure.invalid {
        message?.pointee = copyString("Enter JavaScript up to 100,000 UTF-8 bytes.")
    } catch SiteScripts.Failure.revocationNotSaved {
        message?.pointee = copyString("Disabled for this session only. Retry before quitting or approval may return.")
    } catch {
        message?.pointee = copyString("Couldn’t save the local script. Check available storage and try again.")
    }
    return 0
}

@c(aven_core_site_script_approved)
public func approvedDesktopSiteScript(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ origin: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSiteScriptVisitor?
) -> Int32 {
    guard let handle, let visitor else { return 0 }
    let service = Unmanaged<DesktopSiteStyles>.fromOpaque(handle).takeUnretainedValue()
    guard let binding = DesktopScriptBinding(service, space, profile, origin) else { return 0 }
    return binding.visit(service, context, visitor, approvedOnly: true)
}
