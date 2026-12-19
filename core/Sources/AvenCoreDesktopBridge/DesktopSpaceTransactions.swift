import AvenCore
import Foundation

enum DesktopSpaceChangeOperation: Int32 {
    case profile, deleteSpace, protectSpace, createPrivateSpace, removeProtection, createSpace, transfer, groupTabs
    case moveToSpace, resetSpacePins, closeSelection, moveSelection
}

extension DesktopWorkspace {
    // The bounded UTF-8 field of the existing transaction carries UUIDs only.
    // A minus prefix marks a pin verified as unloaded by its native owner.
    private func sidebarBatch(_ text: String, source: AvenSpace, workspace: Workspace) throws
        -> (ids: [UUID], remove: Set<UUID>)
    {
        var members = Set<UUID>()
        var remove = Set<UUID>()
        for field in text.split(separator: ",", omittingEmptySubsequences: false) {
            let unloaded = field.first == "-"
            guard let id = UUID(uuidString: String(field.dropFirst(unloaded ? 1 : 0))),
                members.insert(id).inserted, canManageTab(id, in: source.id, workspace: workspace),
                let tab = source.tabs.first(where: { $0.id == id }), tab.pendingWebNavigation != true,
                !unloaded || tab.pinned
            else { throw WorkspaceStatus.invalid }
            if unloaded { remove.insert(id) }
        }
        let ids = source.selectionOrder(includingHidden: true).filter(members.contains)
        guard !ids.isEmpty, ids.count == members.count, Set(ids) == members else { throw WorkspaceStatus.invalid }
        return (ids, remove)
    }

    func prepareSpaceChange(
        in window: UUID?, operation: DesktopSpaceChangeOperation, space requested: UUID?, name: String,
        method: SpaceProtection?, target: UUID? = nil, moving: UUID? = nil,
        placement: TabPlacement? = nil, before: UUID? = nil
    ) throws -> SpaceProfilePlan {
        guard !visiting, spaceAuthentication == nil, nextSpaceProfileToken < UInt64.max,
            let original = rawCommandSnapshot(in: window), operation != .profile,
            [
                .deleteSpace, .createSpace, .transfer, .groupTabs, .moveToSpace, .resetSpacePins,
                .closeSelection, .moveSelection,
            ].contains(operation)
                || (supportsProtection && protectionReady)
        else { throw WorkspaceStatus.invalid }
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
        if operation == .closeSelection || operation == .moveSelection {
            guard let requested, requested == original.selectedSpaceID, method == nil, moving == nil,
                let index = original.spaceIndex(requested), protectedAccess.isAccessible(original.spaces[index])
            else { throw WorkspaceStatus.invalid }
            let source = original.spaces[index]
            let batch = try sidebarBatch(name, source: source, workspace: original)
            protection = nil
            purpose = nil
            if operation == .closeSelection {
                guard target == nil, placement == nil, before == nil else { throw WorkspaceStatus.invalid }
                space = requested
                profile = source.profileID
                retiring = batch.ids
                for id in batch.ids {
                    guard let tab = source.tabs.first(where: { $0.id == id }),
                        updated.finishClosing(
                            batch.remove.contains(id) || tab.liveItem != nil ? tab.removedPin() : tab,
                            selectNext: false) != nil
                    else { throw WorkspaceStatus.invalid }
                }
                let closing = Set(batch.ids)
                if let active = source.selectedTabID, closing.contains(active) {
                    updated.spaces[index].selectedTabID =
                        updated.spaces[index].tabs.last(where: { !closing.contains($0.id) })?.id
                }
            } else {
                guard batch.remove.isEmpty, let target, let placement,
                    let destination = original.spaces.first(where: { $0.id == target }),
                    protectedAccess.isAccessible(destination), target == requested || placement == .tabs,
                    before.map({ !batch.ids.contains($0) }) ?? true
                else { throw WorkspaceStatus.invalid }
                space = target
                profile = destination.profileID
                let folderEdge = placement == .pins && destination.folders.contains(where: { $0.id == before })
                if let before, !folderEdge {
                    guard let anchor = destination.tabs.first(where: { $0.id == before }),
                        (anchor.isEssential ? TabPlacement.essentials : destination.dropPlacement(for: anchor))
                            == placement
                    else { throw WorkspaceStatus.invalid }
                }
                let transfer = TabBatchTransfer(
                    ids: batch.ids, destination: target, placement: placement, before: folderEdge ? nil : before,
                    beforeFolder: folderEdge ? before : nil)
                guard case .ready(let result) = transfer.decide(in: original, isPrivate: false)
                else { throw WorkspaceStatus.unsupported }
                updated = result.workspace
                for id in batch.ids {
                    if let replacement = result.replacements[id] {
                        retiring.append(id)
                        replacements.append((id, replacement))
                    }
                }
            }
        } else if operation == .groupTabs {
            guard method == nil, let requested, let moving, let before,
                let grouping = TabGrouping(moving: moving, beside: before, name: name, in: original),
                grouping.sourceID == requested,
                let source = original.spaces.first(where: { $0.id == requested }),
                let destination = original.spaces.first(where: { $0.id == grouping.destinationID }),
                protectedAccess.isAccessible(source), protectedAccess.isAccessible(destination),
                canManageTab(before, in: destination.id, workspace: original)
            else { throw WorkspaceStatus.invalid }
            let folder = grouping.addFolder(to: &updated)
            guard
                case .ready(let anchorPlan) = TabTransfer(
                    tabID: before, destinationID: destination.id,
                    placement: .folder(folder), before: nil, activate: false
                ).decide(in: updated, isPrivate: false, hasLivePage: false),
                let result = anchorPlan.applying(to: updated, replacementID: before, hasLivePage: false)
            else { throw WorkspaceStatus.invalid }
            updated = result
            space = destination.id
            profile = destination.profileID
            protection = nil
            purpose = nil
            transferPlacement = .folder(folder)
            transferBefore = nil
        } else if operation == .transfer || operation == .moveToSpace {
            if operation == .moveToSpace {
                guard requested == original.selectedSpaceID, target != requested, placement == nil, before == nil
                else { throw WorkspaceStatus.invalid }
            }
            guard method == nil, let requested, let target, let moving,
                let source = original.spaces.first(where: { $0.id == requested }),
                let destination = original.spaces.first(where: { $0.id == target }),
                protectedAccess.isAccessible(source), protectedAccess.isAccessible(destination)
            else { throw WorkspaceStatus.invalid }
            // The manager anchors a drop to a row, including folder headers.
            // Resolve against saved order even when only open children are visible.
            if operation == .transfer, let before, let placement {
                switch placement {
                case .pins:
                    if destination.pinnedItems.contains(.folder(before)) {
                        beforeFolder = before
                        transferBefore = nil
                    } else if !destination.pinnedItems.contains(.tab(before)) {
                        throw WorkspaceStatus.invalid
                    }
                case .folder(let folder):
                    let members = destination.dropMembers(in: placement, excluding: moving)
                    if before == folder {
                        transferBefore = members.first?.id
                    } else if !members.contains(where: { $0.id == before }) {
                        throw WorkspaceStatus.invalid
                    }
                case .tabs, .essentials: break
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
                profile = target
            } else {
                guard original.profiles.allSatisfy({ original.protectedSpace(forProfile: $0.id) != nil }),
                    let created = updated.addProfile(name: title, icon: nil, isPrivate: false)
                else { throw WorkspaceStatus.invalid }
                profile = created.id
            }
            guard let created = updated.addSpace(name: title, profileID: profile, isPrivate: false) else {
                throw WorkspaceStatus.invalid
            }
            space = created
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
                guard method == nil, moving == nil, target == nil, placement == nil, before == nil,
                    protectedAccess.isAccessible(source)
                else { throw WorkspaceStatus.invalid }
                let pins = source.tabs.filter(\.pinned)
                guard !pins.isEmpty else { throw WorkspaceStatus.unsupported }
                for pin in pins {
                    guard canManageTab(pin.id, in: space, workspace: original),
                        pin.pendingWebNavigation != true,
                        updated.finishClosing(pin, selectNext: false) != nil
                    else { throw WorkspaceStatus.busy }
                }
                retiring = pins.map(\.id)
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
                retiring = result.map(\.previous)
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
            case .profile, .createPrivateSpace, .createSpace, .transfer, .groupTabs, .moveToSpace, .closeSelection,
                .moveSelection:
                throw WorkspaceStatus.invalid
            }
        }
        var transferReplacement: (previous: UUID, next: UUID)?
        let splitMove: Bool
        if operation == .transfer, let moving, let source = original.spaces.first(where: { $0.id == requested }),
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
        nextSpaceProfileToken += 1
        var plan = SpaceProfilePlan(
            token: nextSpaceProfileToken, revision: revision, rows: commandRevisions(in: window)?.rows ?? 0,
            original: original, updated: updated, space: space, profile: profile, replacements: replacements)
        plan.operation = operation
        plan.protection = protection
        plan.retiring = retiring
        plan.transferReplacement = transferReplacement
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
        if plan.operation == .closeSelection || plan.operation == .moveSelection {
            guard let source = current.spaces.first(where: { $0.id == current.selectedSpaceID }),
                let destination = current.spaces.first(where: { $0.id == plan.space }),
                protectedAccess.isAccessible(source), protectedAccess.isAccessible(destination)
            else { throw WorkspaceStatus.invalid }
        }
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
        // A cross-profile move retires the old identities. Other windows
        // stay in their own Space and prune missing selections normally.
        // Session-wide replacement applies only to in-place profile changes.
        let replacements = plan.operation == .moveSelection ? [] : plan.replacements
        _ = try mutate(
            in: source,
            replacingOutside: plan.transferReplacement.map { pair in { _ in pair } },
            replacingOutsideTabs: plan.transferReplacement == nil ? { $0 } : nil,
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
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ phase: Int32, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?, _ nameCount: UInt64, _ method: Int32,
    _ row: UnsafePointer<CChar>?, _ target: UnsafePointer<CChar>?, _ folder: UnsafePointer<CChar>?,
    _ anchor: UnsafePointer<CChar>?, _ placement: Int32,
    _ ticket: UnsafeMutablePointer<UInt64>?, _ authenticated: Int32, _ context: UnsafeMutableRawPointer?,
    _ visitor: SpaceChangeVisitor?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let handle, let ticket, phase == 2 || visitor != nil,
            (0...2).contains(phase), (0...2).contains(method),
            authenticated == 0 || authenticated == 1,
            let operation = DesktopSpaceChangeOperation(rawValue: operation), operation != .profile,
            let rawSpace = argumentText(space), rawSpace.isEmpty || UUID(uuidString: rawSpace) != nil,
            let name = desktopSpacesManagerText(name, count: nameCount),
            let rawRow = argumentText(row), rawRow.isEmpty || UUID(uuidString: rawRow) != nil,
            let rawTarget = argumentText(target), rawTarget.isEmpty || UUID(uuidString: rawTarget) != nil,
            let rawFolder = argumentText(folder), rawFolder.isEmpty || UUID(uuidString: rawFolder) != nil,
            let rawAnchor = argumentText(anchor), rawAnchor.isEmpty || UUID(uuidString: rawAnchor) != nil,
            (0...4).contains(placement), placement != 3 || UUID(uuidString: rawFolder) != nil
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let child = source.flatMap { owner.regularWindow(for: $0) }
        guard source == nil || child != nil else { throw WorkspaceStatus.invalid }
        let prepared: DesktopWorkspace.SpaceProfilePlan
        if phase == 0 {
            guard ticket.pointee == 0, authenticated == 0 else { throw WorkspaceStatus.invalid }
            prepared = try owner.prepareSpaceChange(
                in: child?.id, operation: operation, space: UUID(uuidString: rawSpace), name: name,
                method: method == 0 ? nil : method == 1 ? .deviceOwner : .password,
                target: UUID(uuidString: rawTarget), moving: UUID(uuidString: rawRow),
                placement: placement == 0
                    ? nil
                    : placement == 1
                        ? .essentials
                        : placement == 2
                            ? .pins
                            : placement == 3 ? .folder(UUID(uuidString: rawFolder)!) : .tabs,
                before: UUID(uuidString: rawAnchor))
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
