import AvenCore
import Foundation

enum DesktopSpaceChangeOperation: Int32 {
    case profile, deleteSpace, protectSpace, createPrivateSpace, removeProtection, createSpace, transfer, groupTabs
    case moveToSpace = 8, checkTransfer = 9
    case closeSelection = 10, moveSelection = 11, checkGroupTabs = 13, resetSpacePins = 14

    var isPreview: Bool { self == .checkTransfer || self == .checkGroupTabs }

    var isSelection: Bool { self == .closeSelection || self == .moveSelection }
}

private struct DesktopSpaceDraft: Decodable {
    let name: String
    let symbol: String
    let profileName: String?
    let profileIcon: String?

    var valid: Bool {
        let fields = [name, symbol, profileName, profileIcon].compactMap { $0 }
        return fields.allSatisfy { !$0.contains("\0") && !BrowserEditorInput.name($0).isEmpty }
            && (profileIcon == nil || profileName != nil)
    }
}

extension DesktopWorkspace {
    // Stage the anchor in a copy. Both the sidebar and manager must complete
    // the moving tab's transfer before publishing the new folder.
    func stagePinGroup(
        in workspace: Workspace, source: UUID, destination: UUID, moving: UUID, anchor: UUID, name: String
    ) throws -> (workspace: Workspace, folder: UUID) {
        guard let group = TabGrouping(moving: moving, beside: anchor, name: name, in: workspace),
            group.sourceID == source, group.destinationID == destination,
            let from = workspace.spaces.first(where: { $0.id == source }),
            let to = workspace.spaces.first(where: { $0.id == destination }),
            protectedAccess.isAccessible(from), protectedAccess.isAccessible(to),
            from.split(containing: moving) == nil, to.split(containing: anchor) == nil,
            let tab = from.tabs.first(where: { $0.id == moving }),
            let pin = to.tabs.first(where: { $0.id == anchor }),
            !tab.isEssential, tab.pendingWebNavigation != true, pin.pendingWebNavigation != true,
            isDesktopPage(tab.url), canManageTab(moving, in: source, workspace: workspace),
            canManageTab(anchor, in: destination, workspace: workspace)
        else { throw WorkspaceStatus.invalid }
        var staged = workspace
        let folder = group.addFolder(to: &staged)
        let transfer = TabTransfer(
            tabID: anchor, destinationID: destination, placement: .folder(folder), before: nil, activate: false)
        guard case .ready(let plan) = transfer.decide(in: staged, isPrivate: false, hasLivePage: false),
            let result = plan.applying(to: staged, replacementID: anchor, hasLivePage: false)
        else { throw WorkspaceStatus.invalid }
        return (result, folder)
    }

    func prepareSpaceChange(
        in window: UUID?, operation: DesktopSpaceChangeOperation, space requested: UUID?, name: String,
        method: SpaceProtection?, target: UUID? = nil, moving: UUID? = nil,
        placement: TabPlacement? = nil, before: UUID? = nil, afterPinnedSibling: Bool = false,
        symbol: String = "circle.fill",
        newProfile: AvenProfile? = nil, supportsDetach: Bool = true
    ) throws -> SpaceProfilePlan {
        let checking = operation.isPreview
        let operation: DesktopSpaceChangeOperation =
            operation == .checkTransfer ? .transfer : operation == .checkGroupTabs ? .groupTabs : operation
        guard !visiting, spaceAuthentication == nil, nextSpaceProfileToken < UInt64.max,
            let original = rawCommandSnapshot(in: window), operation != .profile,
            operation.isSelection || operation == .resetSpacePins
                || [.deleteSpace, .createSpace, .transfer, .groupTabs, .moveToSpace].contains(operation)
                || (supportsProtection && protectionReady)
        else { throw WorkspaceStatus.invalid }
        if afterPinnedSibling {
            guard operation == .transfer || operation == .moveSelection, before != nil else {
                throw WorkspaceStatus.invalid
            }
        }
        let sourceWindow = window ?? primaryWindowID
        var updated = original
        var replacements: [(previous: UUID, next: UUID)] = []
        var retiring: [UUID] = []
        let space: UUID
        let profile: UUID
        let protection: SpaceProtectionSettings?
        let purpose: DesktopSpaceAuthentication.Purpose?
        var transferPlacement = placement
        var transferBefore = before
        var beforeFolder: UUID?
        var selection: DesktopSidebarBatch?
        if operation.isSelection {
            guard method == nil, moving == nil, let requested, let index = original.spaceIndex(requested)
            else { throw WorkspaceStatus.invalid }
            let source = original.spaces[index]
            let batch = try DesktopSidebarBatch(name, in: source)
            try batch.validate(in: original, destination: target ?? source.id, owner: self)
            selection = batch
            protection = nil
            purpose = nil
            if operation == .closeSelection {
                guard target == nil, placement == nil, before == nil else { throw WorkspaceStatus.invalid }
                space = requested
                profile = source.profileID
                retiring = batch.ids
                try batch.close(in: &updated, index: index)
            } else {
                guard let target, let placement, let destination = original.spaces.first(where: { $0.id == target })
                else { throw WorkspaceStatus.invalid }
                space = target
                profile = destination.profileID
                let result = try batch.move(
                    in: original, to: destination, placement: placement, before: before,
                    afterPinnedSibling: afterPinnedSibling)
                updated = result.workspace
                for id in batch.ids {
                    if let next = result.replacements[id] {
                        retiring.append(id)
                        replacements.append((id, next))
                    }
                }
            }
        } else if operation == .groupTabs {
            guard method == nil, let requested, let moving, let before, let target,
                placement == .pins, let destination = original.spaces.first(where: { $0.id == target })
            else { throw WorkspaceStatus.invalid }
            let group = try stagePinGroup(
                in: original, source: requested, destination: target, moving: moving, anchor: before, name: name)
            updated = group.workspace
            space = destination.id
            profile = destination.profileID
            protection = nil
            purpose = nil
            transferPlacement = .folder(group.folder)
            transferBefore = nil
        } else if operation == .transfer || operation == .moveToSpace {
            guard method == nil, let requested, let target, let moving,
                let source = original.spaces.first(where: { $0.id == requested }),
                let destination = original.spaces.first(where: { $0.id == target }),
                protectedAccess.isAccessible(source), protectedAccess.isAccessible(destination)
            else { throw WorkspaceStatus.invalid }
            if operation == .moveToSpace {
                guard requested == original.selectedSpaceID, target != requested, placement == nil, before == nil
                else { throw WorkspaceStatus.invalid }
            }
            if let before {
                guard let placement, before != moving else { throw WorkspaceStatus.invalid }
                let anchor = try destination.desktopAnchor(
                    before, in: placement, excluding: [moving], after: afterPinnedSibling)
                transferBefore = anchor.tab
                beforeFolder = anchor.folder
                if let tab = anchor.tab,
                    !destination.dropMembers(in: placement, excluding: moving).contains(where: { $0.id == tab })
                {
                    throw WorkspaceStatus.invalid
                }
            }
            space = target
            profile = destination.profileID
            protection = nil
            purpose = nil
        } else if operation == .createSpace {
            guard requested == nil, method == nil else { throw WorkspaceStatus.invalid }
            let title = BrowserEditorInput.name(name)
            guard !title.isEmpty else { throw WorkspaceStatus.invalid }
            if let target {
                guard profileIsAccessible(target), original.protectedSpace(forProfile: target) == nil else {
                    throw WorkspaceStatus.unsupported
                }
            } else if newProfile == nil {
                guard original.profiles.allSatisfy({ original.protectedSpace(forProfile: $0.id) != nil }) else {
                    throw WorkspaceStatus.invalid
                }
            }
            guard
                let created = updated.createSpace(
                    name: title, symbol: symbol, profileID: target, newProfile: newProfile, isPrivate: false)
            else { throw WorkspaceStatus.invalid }
            profile = created.profile
            space = created.space
            updated.selectedSpaceID = space
            protection = nil
            purpose = nil
        } else if operation == .createPrivateSpace {
            guard requested == nil, let method else { throw WorkspaceStatus.invalid }
            let title = BrowserEditorInput.name(name)
            guard !title.isEmpty else { throw WorkspaceStatus.invalid }
            let created = AvenProfile(name: title + " (Private)")
            let createdSpace = AvenSpace(name: title, profileID: created.id)
            #if os(Windows)
                guard file.encryptedStorage?.sdkStorageEnabled == true else {
                    throw WorkspaceStatus.unsupported
                }
                let settings = SpaceProtectionSettings(method: method, storageVersion: 2)
            #else
                let settings = SpaceProtectionSettings(
                    method: method, storageVersion: supportsEncryptedStorage ? 2 : nil)
            #endif
            protection = settings
            updated.profiles.append(created)
            updated.spaces.append(createdSpace)
            space = createdSpace.id
            profile = created.id
            purpose = .enrollNew
            updated.selectedSpaceID = space
            guard
                updated.setSpaceProtection(
                    method, space: space, profile: profile, credentialID: settings.credentialID,
                    storageVersion: settings.storageVersion)
            else { throw WorkspaceStatus.invalid }
        } else {
            guard let requested, let index = original.spaceIndex(requested) else { throw WorkspaceStatus.invalid }
            let source = original.spaces[index]
            space = requested
            switch operation {
            case .resetSpacePins:
                guard name.isEmpty, method == nil, moving == nil, target == nil, placement == nil, before == nil
                else { throw WorkspaceStatus.invalid }
                let batch = try DesktopSidebarBatch(resettingPinsIn: source)
                try batch.validate(in: original, destination: space, owner: self)
                // Reset keeps every saved row, even sleeping and live-folder pins.
                // A selection close could instead unpin and archive those rows.
                for id in batch.ids {
                    guard let pin = source.tabs.first(where: { $0.id == id }),
                        updated.finishClosing(pin, selectNext: false) != nil
                    else { throw WorkspaceStatus.invalid }
                }
                selection = batch
                retiring = batch.ids
                profile = source.profileID
                protection = nil
                purpose = nil
            case .deleteSpace:
                guard original.canDeleteSpace, source.protection == nil, protectedAccess.isAccessible(source) else {
                    throw WorkspaceStatus.unsupported
                }
                for tab in source.tabs where !canManageTab(tab.id, in: space, workspace: original) {
                    throw WorkspaceStatus.busy
                }
                retiring = source.tabs.map(\.id)
                updated.deleteSpace(at: index)
                profile = source.profileID
                protection = nil
                purpose = nil
            case .protectSpace:
                guard source.protection == nil, let method else { throw WorkspaceStatus.invalid }
                guard supportsDetach || source.liveFolderTabIDs.isEmpty else { throw WorkspaceStatus.unsupported }
                for tab in source.tabs where !canManageTab(tab.id, in: space, workspace: original) {
                    throw WorkspaceStatus.busy
                }
                let created = AvenProfile(name: source.name + " (Private)")
                updated.profiles.append(created)
                #if os(Windows)
                    guard file.encryptedStorage?.sdkStorageEnabled == true else {
                        throw WorkspaceStatus.unsupported
                    }
                    let settings = SpaceProtectionSettings(method: method, storageVersion: 2)
                #else
                    let settings = SpaceProtectionSettings(
                        method: method, storageVersion: supportsEncryptedStorage ? 2 : nil)
                #endif
                protection = settings
                guard let result = updated.prepareProtectedSpace(space, profile: created.id, protection: settings)
                else { throw WorkspaceStatus.invalid }
                replacements = result
                retiring = source.tabs.map(\.id)
                profile = created.id
                purpose = .enrollExisting
            case .removeProtection:
                // Encrypted removal needs a verified native copy into a fresh ordinary profile.
                #if os(Windows)
                    throw WorkspaceStatus.unsupported
                #else
                    guard !supportsEncryptedStorage else { throw WorkspaceStatus.unsupported }
                #endif
                guard let existing = source.protection else { throw WorkspaceStatus.invalid }
                profile = source.profileID
                protection = existing
                purpose = .removeProtection
                guard updated.setSpaceProtection(nil, space: space, profile: profile) else {
                    throw WorkspaceStatus.invalid
                }
            case .profile, .createPrivateSpace, .createSpace, .transfer, .groupTabs, .checkGroupTabs, .moveToSpace,
                .checkTransfer, .closeSelection, .moveSelection:
                throw WorkspaceStatus.invalid
            }
        }
        var transferReplacement: (previous: UUID, next: UUID)?
        let splitMove: Bool
        if operation == .transfer, let moving, let source = original.spaces.first(where: { $0.id == requested }),
            placement != nil || source.id == target,
            let split = source.split(containing: moving), split.anchor == moving
        {
            guard target == source.id, placement == nil || placement == .tabs,
                split.tabIDs.allSatisfy({ canManageTab($0, in: source.id, workspace: original) }),
                updated.reorderSplit(moving, before: before, inSpace: source.id)
            else { throw WorkspaceStatus.invalid }
            splitMove = true
        } else {
            splitMove = false
        }
        if let moving, !splitMove {
            guard [.createPrivateSpace, .createSpace, .transfer, .groupTabs, .moveToSpace].contains(operation),
                let location = original.tabLocation(moving),
                original.spaces[location.space].tabs[location.tab].pendingWebNavigation != true,
                canManageTab(moving, in: original.spaces[location.space].id, workspace: original),
                ![.transfer, .groupTabs, .moveToSpace].contains(operation)
                    || original.spaces[location.space].id == requested
            else { throw WorkspaceStatus.invalid }
            let transfer = TabTransfer(
                tabID: moving, destinationID: space, placement: transferPlacement, before: transferBefore,
                activate: [.moveToSpace, .createSpace, .createPrivateSpace].contains(operation),
                beforeFolder: beforeFolder)
            switch transfer.decide(in: updated, isPrivate: false, hasLivePage: false) {
            case .ready(let transferPlan):
                // A browser settings or picked file tab must stay in its original profile.
                if !isDesktopPage(original.spaces[location.space].tabs[location.tab].url) {
                    guard transferPlacement == nil || transferPlacement == .tabs, !transferPlan.replacesIdentity else {
                        throw WorkspaceStatus.unsupported
                    }
                }
                let next = transferPlan.replacesIdentity ? UUID() : moving
                guard let result = transferPlan.applying(to: updated, replacementID: next, hasLivePage: false) else {
                    throw WorkspaceStatus.invalid
                }
                updated = result
                if next != moving {
                    retiring = [moving]
                    replacements = [(moving, next)]
                    transferReplacement = (moving, next)
                }
            case .unchanged: break
            default: throw WorkspaceStatus.unsupported
            }
        }
        if supportsEncryptedStorage && [.protectSpace, .createPrivateSpace].contains(operation) {
            #if !os(Windows)
                guard method == .password else { throw WorkspaceStatus.unsupported }
            #endif
            updated.unsealedSpaces.insert(space)
        }
        // Menu and drag previews must not replace another pending unload.
        if !checking { nextSpaceProfileToken += 1 }
        var plan = SpaceProfilePlan(
            token: checking ? 0 : nextSpaceProfileToken, revision: revision,
            rows: commandRevisions(in: window)?.rows ?? 0,
            original: original, updated: updated, space: space, profile: profile, replacements: replacements)
        plan.operation = operation
        plan.protection = protection
        plan.retiring = retiring
        plan.selection = selection
        if operation == .groupTabs, let requested, let moving, let before {
            plan.grouping = (requested, moving, before)
        }
        plan.transferReplacement = transferReplacement
        if checking { return plan }
        spaceProfilePlans[sourceWindow] = plan
        if let protection, let purpose {
            let enrollment = operation == .removeProtection ? original : updated
            guard let source = enrollment.spaces.first(where: { $0.id == space }),
                source.protection == protection, let identity = ProtectedSpaceIdentity(source)
            else { throw WorkspaceStatus.invalid }
            spaceAuthentication = DesktopSpaceAuthentication(
                token: plan.token, window: window, identity: identity, purpose: purpose, transaction: true)
        }
        return plan
    }

    func finishSpaceChange(in window: UUID?, token: UInt64, authenticated: Bool, commit: Bool) throws
        -> SpaceProfilePlan
    {
        let source = window ?? primaryWindowID
        guard !visiting, let plan = spaceProfilePlans[source], plan.token == token, plan.operation != .profile else {
            throw WorkspaceStatus.invalid
        }
        if !commit {
            spaceProfilePlans[source] = nil
            if spaceAuthentication?.token == token { spaceAuthentication = nil }
            return plan
        }
        defer {
            if spaceProfilePlans[source]?.token == token { spaceProfilePlans[source] = nil }
            if spaceAuthentication?.token == token { spaceAuthentication = nil }
        }
        guard let current = rawCommandSnapshot(in: window), current == plan.original else {
            throw WorkspaceStatus.invalid
        }
        if plan.operation == .groupTabs {
            guard let group = plan.grouping,
                let source = current.spaces.first(where: { $0.id == group.source }),
                let destination = current.spaces.first(where: { $0.id == plan.space }),
                protectedAccess.isAccessible(source), protectedAccess.isAccessible(destination),
                canManageTab(group.moving, in: group.source, workspace: current),
                canManageTab(group.anchor, in: plan.space, workspace: current)
            else { throw WorkspaceStatus.invalid }
        }
        try plan.selection?.validate(in: current, destination: plan.space, owner: self)
        if plan.protection != nil {
            guard authenticated, let request = spaceAuthentication, request.token == token, request.window == window,
                request.identity.space == plan.space, request.identity.profile == plan.profile,
                request.identity.protection == plan.protection
            else { throw WorkspaceStatus.invalid }
        } else {
            guard plan.revision == revision, plan.rows == commandRevisions(in: window)?.rows else {
                throw WorkspaceStatus.invalid
            }
        }
        // Access-only revocation during this exact device prompt does not alter
        // the independent creation draft or its original durable Workspace.
        // Cross-Space moves prune old selections. Only an in-place profile
        // change rekeys tab selections throughout the session.
        let replacements = plan.operation == .moveSelection ? [] : plan.replacements
        let resetPins =
            plan.operation == .closeSelection || plan.operation == .resetSpacePins
            ? plan.retiring.filter { plan.updated.tabLocation($0) != nil } : []
        _ = try mutate(
            in: source, deselectOutside: resetPins,
            replacingOutside: plan.transferReplacement.map { pair in { _ in pair } },
            replacingOutsideTabs: plan.transferReplacement == nil ? { $0 } : nil,
            detachingLiveFolderTabs: plan.detachedLiveFolderTabs,
            changingProtection: [.protectSpace, .createPrivateSpace, .removeProtection].contains(plan.operation)
                ? plan.space : nil
        ) { workspace in
            workspace = plan.updated
            return replacements
        }
        if plan.operation == .removeProtection {
            protectedAccess.lock(plan.space)
        } else if let protection = plan.protection,
            let space = rawSnapshot?.spaces.first(where: { $0.id == plan.space }),
            space.protection == protection, let identity = ProtectedSpaceIdentity(space)
        {
            _ = protectedAccess.grant(identity, in: plan.updated)
        }
        protectedAccessChanged()
        return plan
    }
}

public typealias SpaceChangeVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>
    ) -> Void

@c(aven_core_workspace_change_space)
public func changeDesktopSpace(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ requestedPhase: Int32, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?, _ nameCount: UInt64, _ method: Int32,
    _ row: UnsafePointer<CChar>?, _ target: UnsafePointer<CChar>?, _ folder: UnsafePointer<CChar>?,
    _ anchor: UnsafePointer<CChar>?, _ placement: Int32,
    _ ticket: UnsafeMutablePointer<UInt64>?, _ authenticated: Int32, _ context: UnsafeMutableRawPointer?,
    _ visitor: SpaceChangeVisitor?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        let supportsDetach = requestedPhase == 3 && operation == DesktopSpaceChangeOperation.protectSpace.rawValue
        let phase = supportsDetach ? 0 : requestedPhase
        guard let handle, let ticket, phase == 2 || visitor != nil,
            (0...2).contains(phase), (0...2).contains(method),
            authenticated == 0 || authenticated == 1,
            let change = operation == 12 ? .createSpace : DesktopSpaceChangeOperation(rawValue: operation),
            change != .profile,
            let rawSpace = argumentText(space), rawSpace.isEmpty || UUID(uuidString: rawSpace) != nil,
            let name = desktopSpacesManagerText(name, count: nameCount),
            let rawRow = argumentText(row), rawRow.isEmpty || UUID(uuidString: rawRow) != nil,
            let rawTarget = argumentText(target), rawTarget.isEmpty || UUID(uuidString: rawTarget) != nil,
            let rawFolder = argumentText(folder), rawFolder.isEmpty || UUID(uuidString: rawFolder) != nil,
            let rawAnchor = argumentText(anchor), rawAnchor.isEmpty || UUID(uuidString: rawAnchor) != nil,
            (0...5).contains(placement), placement != 3 || UUID(uuidString: rawFolder) != nil
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let child = source.flatMap { owner.regularWindow(for: $0) }
        guard source == nil || child != nil else { throw WorkspaceStatus.invalid }
        // CREATE_DRAFT has the same commit and cancellation semantics as CREATE_SPACE.
        let draft: DesktopSpaceDraft?
        if operation == 12 && phase == 0 {
            guard let decoded = try? JSONDecoder().decode(DesktopSpaceDraft.self, from: Data(name.utf8)),
                decoded.valid, rawTarget.isEmpty == (decoded.profileName != nil),
                rawFolder.isEmpty, rawAnchor.isEmpty, placement == 0
            else { throw WorkspaceStatus.invalid }
            draft = decoded
        } else {
            draft = nil
        }
        let operation = change
        let prepared: DesktopWorkspace.SpaceProfilePlan
        if phase == 0 {
            guard ticket.pointee == 0, authenticated == 0,
                (!operation.isSelection && operation != .resetSpacePins) || placement == 3 || placement == 5
                    || rawFolder.isEmpty
            else { throw WorkspaceStatus.invalid }
            let destination: TabPlacement?
            switch placement {
            case 0: destination = nil
            case 1: destination = .essentials
            case 2: destination = .pins
            case 3: destination = .folder(UUID(uuidString: rawFolder)!)
            case 5: destination = UUID(uuidString: rawFolder).map(TabPlacement.folder) ?? .pins
            default: destination = .tabs
            }
            prepared = try owner.prepareSpaceChange(
                in: child?.id, operation: operation, space: UUID(uuidString: rawSpace), name: draft?.name ?? name,
                method: method == 0 ? nil : method == 1 ? .deviceOwner : .password,
                target: UUID(uuidString: rawTarget), moving: UUID(uuidString: rawRow),
                placement: destination, before: UUID(uuidString: rawAnchor), afterPinnedSibling: placement == 5,
                symbol: draft?.symbol ?? "circle.fill",
                newProfile: draft?.profileName.map { AvenProfile(name: $0, icon: draft?.profileIcon) },
                supportsDetach: supportsDetach)
            if operation.isPreview {
                outcome(.ok, status: nil, error: error)
                return WorkspaceStatus.ok.rawValue
            }
            ticket.pointee = prepared.token
        } else {
            guard let current = owner.spaceProfilePlans[child?.id ?? owner.primaryWindowID],
                current.operation == operation, current.space == UUID(uuidString: rawSpace)
            else { throw WorkspaceStatus.invalid }
            prepared = current
        }
        var payload: [(previous: String, next: String, address: String, profile: String)] = []
        for previous in prepared.retiring {
            guard let location = prepared.original.tabLocation(previous),
                let profile = prepared.original.profile(forTab: previous)
            else { throw WorkspaceStatus.invalid }
            payload.append(
                (
                    previous.uuidString,
                    prepared.replacements.first(where: { $0.previous == previous })?.next.uuidString ?? "",
                    prepared.original.spaces[location.space].tabs[location.tab].url.absoluteString,
                    profile.uuidString
                ))
        }
        let plan =
            phase == 0
            ? prepared
            : try owner.finishSpaceChange(
                in: child?.id, token: ticket.pointee, authenticated: authenticated == 1, commit: phase == 1)
        if phase != 0 { ticket.pointee = 0 }
        if phase == 2 {
            outcome(.ok, status: nil, error: error)
            return WorkspaceStatus.ok.rawValue
        }
        guard let visitor else { throw WorkspaceStatus.invalid }
        owner.visiting = true
        defer { owner.visiting = false }
        func emit(previous: String = "", next: String = "", address: String = "", profile: String = "") {
            plan.space.uuidString.withCString { space in
                plan.profile.uuidString.withCString { target in
                    (plan.protection?.credentialID.uuidString ?? "").withCString { credential in
                        previous.withCString { previous in
                            next.withCString { next in
                                address.withCString { address in
                                    profile.withCString {
                                        visitor(
                                            context, plan.token, space, target, credential,
                                            plan.protection.map { $0.method == .deviceOwner ? 1 : 2 } ?? 0,
                                            previous, next, address, $0)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        emit()
        for value in payload {
            emit(
                previous: value.previous, next: value.next, address: value.address, profile: value.profile)
        }
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let result = failure as? WorkspaceStatus ?? .ioError
        outcome(result, status: nil, error: error)
        return result.rawValue
    }
}
