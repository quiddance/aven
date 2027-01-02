import AvenCore
import Foundation

public typealias SpacesManagerColumnVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UInt32, Int32
    ) -> Void

public typealias SpacesManagerRowVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, UInt32, Int32, Int32
    ) -> Void

public typealias SpacesManagerProfileVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>
    ) -> Void

enum DesktopSpacesManagerOperation: Int32 {
    case moveLeft, moveRight, createFolder, toggleFolder, renameFolder, folderIcon, removeFolder
    case renameTab, tabIcon, editPinnedURL, replacePinnedURL, toggleMute, exportSpace, createSpace
    case pinTab, unpinTab, makeEssential, openSplit, dissolveSplit, duplicateTab, websiteProfile
    case replaceWebsiteProfile, clearArchive, spaceLinks
    case folderOptions = 40, createSubfolder, moveFolder, indentFolder, outdentFolder
}

/// Shared with the regular sidebar. Preserve Space order, including identical path labels.
struct DesktopFolderOptions: Equatable {
    struct Destination: Equatable {
        let id: UUID
        let path: String
    }
    let create, top: Bool
    let destinations: [Destination]

    init?(_ space: AvenSpace, folder: UUID) {
        guard let source = space.folders.first(where: { $0.id == folder }), source.live == nil else { return nil }
        let tree = FolderTree(pathsIn: space)
        let allowed = tree.destinations(for: folder)
        destinations = space.folders.filter { allowed.contains($0.id) }.map {
            Destination(id: $0.id, path: tree.label($0.id))
        }
        create = tree.canContain(folder)
        top = source.parentID != nil
    }
}

extension AvenTab {
    // A live folder owns its destinations. Ordinary pins and Essentials use
    // the same saved-address policy in the sidebar and Spaces Manager.
    var canReplaceDesktopPinnedAddress: Bool {
        pinned && liveItem == nil && canReplacePinnedURL && pendingWebNavigation != true && isDesktopPage(url)
    }

    var desktopPinnedAddressFlags: UInt32 {
        guard pinned, liveItem == nil else { return 0 }
        let edit: UInt32 = 1 << 9
        let replace: UInt32 = 1 << 10
        return canReplaceDesktopPinnedAddress ? edit | replace : edit
    }

    var desktopRowActionFlags: UInt32 {
        let link: UInt32 = pendingWebNavigation != true && isDesktopPage(url) ? 1 << 15 : 0
        return desktopPinnedAddressFlags | link | desktopSharedEssentialFlag
    }

    var desktopSharedEssentialFlag: UInt32 {
        isSharedEssential ? 1 << 16 : 0
    }

    var canMoveDesktopTab: Bool {
        !isSharedEssential && liveItem == nil && pendingWebNavigation != true
    }

    var canSetDesktopWebsiteProfile: Bool {
        !isSharedEssential && liveItem == nil && folioID == nil && keepsSourceProfile != true
            && pendingWebNavigation != true
            && isDesktopPage(url) && assignableWebsiteHost != nil
    }
}

extension DesktopWorkspace {
    func applySpacesManager(
        in window: UUID?, revision expected: UInt64, rows expectedRows: UInt64,
        operation: DesktopSpacesManagerOperation, space id: UUID, row: UUID?, target: UUID?, text: String
    ) throws -> UUID? {
        guard !visiting, revision == expected, commandRevisions(in: window)?.rows == expectedRows else {
            throw WorkspaceStatus.invalid
        }
        // A leave-page prompt can outlive a Website Profile choice. This second
        // operation replaces the tab only if the chosen binding is still current.
        if operation == .replaceWebsiteProfile {
            guard let row, let target, let workspace = commandSnapshot(in: window),
                let index = workspace.spaceIndex(id), workspace.spaces[index].protection == nil,
                let tab = workspace.spaces[index].tabs.first(where: { $0.id == row }),
                tab.canSetDesktopWebsiteProfile, let source = workspace.profile(forTab: row),
                profileIsAccessible(target), spaceIsAccessible(id)
            else { throw WorkspaceStatus.invalid }
            return try replaceRendererTabForProfile(
                in: window, tab: row, owningSpace: id, sourceProfile: source,
                sourceAddress: tab.url.absoluteString, destination: tab.url.absoluteString, expectedTarget: target)
        }
        return try mutate(in: window ?? primaryWindowID) { workspace in
            guard self.revision == expected, self.commandRevisions(in: window)?.rows == expectedRows,
                let index = workspace.spaceIndex(id)
            else { throw WorkspaceStatus.invalid }
            let space = workspace.spaces[index]
            if operation != .createSpace {
                guard self.protectedAccess.isAccessible(space) else { throw WorkspaceStatus.unsupported }
            }
            func tab() throws -> UUID {
                guard let row, space.tabs.contains(where: { $0.id == row }),
                    self.canManageTab(row, in: id, workspace: workspace)
                else { throw WorkspaceStatus.invalid }
                return row
            }
            let changed: Bool
            switch operation {
            case .moveLeft, .moveRight:
                changed = workspace.moveSpace(id, by: operation == .moveLeft ? -1 : 1)
            case .createFolder:
                guard row == nil, workspace.addFolder(name: text, inSpace: id, isPrivate: false) else {
                    throw WorkspaceStatus.invalid
                }
                return workspace.spaces[index].folders.last?.id
            case .createSubfolder:
                guard let row, target == nil, text.isEmpty,
                    let created = workspace.createFolder(name: "New Folder", parent: row, inSpace: id, isPrivate: false)
                else { throw WorkspaceStatus.invalid }
                return created
            case .moveFolder, .indentFolder, .outdentFolder:
                guard let row, text.isEmpty else { throw WorkspaceStatus.invalid }
                let parent: UUID?
                if operation == .moveFolder {
                    parent = target
                } else {
                    guard target == nil, let move = space.folderIndentation(row, indent: operation == .indentFolder)
                    else { throw WorkspaceStatus.invalid }
                    parent = move.parent
                }
                changed = workspace.moveFolder(row, under: parent, inSpace: id, isPrivate: false)
            case .toggleFolder:
                guard let row else { throw WorkspaceStatus.invalid }
                changed = workspace.toggleFolder(row, inSpace: id)
            case .renameFolder:
                guard let row else { throw WorkspaceStatus.invalid }
                changed = workspace.renameFolder(row, name: text, inSpace: id)
            case .folderIcon:
                guard let row else { throw WorkspaceStatus.invalid }
                changed = workspace.setFolderIcon(row, icon: text, inSpace: id)
            case .removeFolder:
                guard let row, space.folders.contains(where: { $0.id == row }) else { throw WorkspaceStatus.invalid }
                changed = workspace.removeFolder(row, inSpace: id)
            case .renameTab: changed = workspace.renameTab(try tab(), name: text)
            case .tabIcon:
                guard desktopTabIconValid(text) else { throw WorkspaceStatus.invalid }
                changed = workspace.setTabIcon(try tab(), icon: text.isEmpty ? nil : text)
            case .editPinnedURL:
                guard desktopPinnedAddressValid(text) else { throw WorkspaceStatus.invalid }
                changed = workspace.editPinnedURL(try tab(), address: text)
            case .replacePinnedURL:
                let tab = try tab()
                guard let source = space.tabs.first(where: { $0.id == tab }),
                    source.canReplaceDesktopPinnedAddress
                else {
                    throw WorkspaceStatus.invalid
                }
                changed = workspace.editPinnedURL(tab, address: source.url.absoluteString)
            case .clearArchive:
                let profiles = Set(workspace.profiles.map(\.id).filter(self.profileIsAccessible))
                guard row == nil, target == nil, text.isEmpty, workspace.selectedSpaceID == id,
                    workspace.archivedTabs?.contains(where: { profiles.contains($0.profileID) }) == true
                else { throw WorkspaceStatus.invalid }
                workspace.clearArchivedTabs(in: profiles)
                return id
            case .toggleMute:
                guard workspace.toggleMute(try tab()) != nil else { throw WorkspaceStatus.invalid }
                return row
            case .pinTab, .unpinTab, .makeEssential:
                let tab = try tab()
                try self.move(
                    tab, to: operation == .pinTab ? .pins : operation == .unpinTab ? .tabs : .essentials,
                    in: index, workspace: &workspace)
                return tab
            case .openSplit:
                let tab = try tab()
                try self.validateSplitMembers([tab], in: workspace, space: index)
                workspace.selectedSpaceID = id
                return try workspace.openDesktopSplit(tab, in: index)
            case .dissolveSplit:
                guard let row, let split = space.splits.first(where: { $0.id == row }),
                    split.tabIDs.allSatisfy({ self.canManageTab($0, in: id, workspace: workspace) })
                else { throw WorkspaceStatus.invalid }
                changed = workspace.dissolveSplit(row, inSpace: id)
            case .duplicateTab:
                let tab = try tab()
                guard let source = space.tabs.first(where: { $0.id == tab }),
                    let copied = workspace.duplicateTab(
                        tab, websiteProfile: workspace.websiteProfile(for: source.url, isPrivate: false)),
                    workspace.selectTab(copied, visitedAt: Date())
                else { throw WorkspaceStatus.invalid }
                return copied
            case .replaceWebsiteProfile, .spaceLinks, .folderOptions:
                throw WorkspaceStatus.invalid
            case .websiteProfile:
                let tab = try tab()
                guard space.protection == nil, let source = space.tabs.first(where: { $0.id == tab }),
                    source.canSetDesktopWebsiteProfile, target.map(self.profileIsAccessible) ?? true,
                    workspace.setWebsiteProfile(target, for: source.url.absoluteString, isPrivate: false)
                else { throw WorkspaceStatus.invalid }
                if let target, workspace.profile(forTab: tab) == target,
                    let position = workspace.tabLocation(tab)
                {
                    workspace.spaces[position.space].tabs[position.tab].profileID = target
                }
                return tab
            case .exportSpace:
                guard let target, let destination = workspace.spaces.first(where: { $0.id == target }),
                    self.protectedAccess.isAccessible(destination), workspace.canExportSpace(space),
                    workspace.exportSpace(id, toSpace: target)
                else { throw WorkspaceStatus.invalid }
                workspace.selectedSpaceID = target
                return target
            case .createSpace:
                guard row == nil else { throw WorkspaceStatus.invalid }
                let profile: UUID
                if let target {
                    guard self.profileIsAccessible(target) else { throw WorkspaceStatus.unsupported }
                    profile = target
                } else {
                    guard workspace.profiles.allSatisfy({ workspace.protectedSpace(forProfile: $0.id) != nil }),
                        let created = workspace.addProfile(name: text, icon: nil, isPrivate: false)
                    else { throw WorkspaceStatus.invalid }
                    profile = created.id
                }
                guard let created = workspace.addSpace(name: text, profileID: profile, isPrivate: false)
                else { throw WorkspaceStatus.invalid }
                workspace.selectedSpaceID = created
                return created
            }
            guard changed else { throw WorkspaceStatus.invalid }
            return row ?? id
        }
    }
}

// The shared editor also accepts native destinations such as file URLs.
// Desktop saved pins must be returnable through the web navigation adapter.
func desktopPinnedAddressValid(_ text: String) -> Bool {
    BrowserEditorInput.pinnedURL(text).map(isDesktopPage) ?? false
}

// Empty restores the website icon. A composed emoji is one Character.
func desktopTabIconValid(_ text: String) -> Bool {
    text.isEmpty || (SpaceSymbols.accepts(text) && text.first?.isWhitespace == false)
}

func desktopSpacesManagerText(_ value: UnsafePointer<CChar>?, count: UInt64) -> String? {
    guard count <= 65_536 else { return nil }
    if count == 0 { return "" }
    guard let value,
        let text = String(bytes: UnsafeRawBufferPointer(start: value, count: Int(count)), encoding: .utf8),
        !text.contains("\0")
    else { return nil }
    return text
}

@c(aven_core_spaces_manager_name_valid)
public func desktopSpacesManagerNameValid(_ text: UnsafePointer<CChar>?, _ count: UInt64) -> Int32 {
    guard let text = desktopSpacesManagerText(text, count: count) else { return 0 }
    return BrowserEditorInput.name(text).isEmpty ? 0 : 1
}

@c(aven_core_workspace_apply_spaces_manager)
public func applyDesktopSpacesManager(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ revision: UInt64, _ rows: UInt64,
    _ operation: Int32, _ space: UnsafePointer<CChar>?, _ row: UnsafePointer<CChar>?,
    _ target: UnsafePointer<CChar>?, _ text: UnsafePointer<CChar>?, _ count: UInt64,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let operation = DesktopSpacesManagerOperation(rawValue: operation),
            let space = argumentText(space).flatMap(UUID.init(uuidString:)),
            let rawRow = argumentText(row), rawRow.isEmpty || UUID(uuidString: rawRow) != nil,
            let rawTarget = argumentText(target), rawTarget.isEmpty || UUID(uuidString: rawTarget) != nil,
            let text = desktopSpacesManagerText(text, count: count)
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let child = source.flatMap { owner.regularWindow(for: $0) }
        guard source == nil || child != nil else { throw WorkspaceStatus.invalid }
        if operation == .tabIcon, !desktopTabIconValid(text) {
            status?.pointee = WorkspaceStatus.invalid.rawValue
            error?.pointee = copyString("Choose an icon, enter one emoji or use the website icon.")
            return nil
        }
        if operation == .editPinnedURL, !desktopPinnedAddressValid(text) {
            status?.pointee = WorkspaceStatus.invalid.rawValue
            error?.pointee = copyString("Enter a full address, such as https://example.com.")
            return nil
        }
        if operation == .folderOptions {
            guard let row = UUID(uuidString: rawRow), rawTarget.isEmpty, text.isEmpty, !owner.visiting,
                owner.revision == revision, owner.commandRevisions(in: child?.id)?.rows == rows,
                owner.spaceIsAccessible(space), let snapshot = owner.commandSnapshot(in: child?.id),
                let source = snapshot.spaces.first(where: { $0.id == space }),
                let choices = DesktopFolderOptions(source, folder: row)
            else { throw WorkspaceStatus.invalid }
            let options: [String: Any] = [
                "create": choices.create, "top": choices.top,
                "destinations": choices.destinations.map { ["id": $0.id.uuidString, "path": $0.path] },
            ]
            let data = try JSONSerialization.data(withJSONObject: options)
            outcome(.ok, status: status, error: error)
            return copyString(String(decoding: data, as: UTF8.self))
        }
        // Read-only command. Never publish a workspace mutation to obtain sharing text.
        if operation == .spaceLinks {
            guard rawRow.isEmpty, rawTarget.isEmpty, text.isEmpty, !owner.visiting,
                owner.revision == revision, owner.commandRevisions(in: child?.id)?.rows == rows,
                owner.spaceIsAccessible(space), let snapshot = owner.commandSnapshot(in: child?.id),
                let links = snapshot.spaces.first(where: { $0.id == space })?.webLinksText,
                !links.contains("\0")
            else { throw WorkspaceStatus.invalid }
            outcome(.ok, status: status, error: error)
            return copyString(links)
        }
        let result = try owner.applySpacesManager(
            in: child?.id, revision: revision, rows: rows, operation: operation, space: space,
            row: UUID(uuidString: rawRow), target: UUID(uuidString: rawTarget), text: text)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_visit_spaces_manager)
public func visitDesktopSpacesManager(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ context: UnsafeMutableRawPointer?,
    _ column: SpacesManagerColumnVisitor?, _ row: SpacesManagerRowVisitor?, _ profile: SpacesManagerProfileVisitor?,
    _ split: DesktopSplitVisitor?,
    _ workspaceRevision: UnsafeMutablePointer<UInt64>?, _ rowsRevision: UnsafeMutablePointer<UInt64>?
) -> Int32 {
    visitOpenDesktopSpacesManager(
        handle, source, context, column, row, profile, split, workspaceRevision, rowsRevision, nil, nil)
}

@c(aven_core_workspace_visit_spaces_manager_with_pages)
public func visitOpenDesktopSpacesManager(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ context: UnsafeMutableRawPointer?,
    _ column: SpacesManagerColumnVisitor?, _ row: SpacesManagerRowVisitor?, _ profile: SpacesManagerProfileVisitor?,
    _ split: DesktopSplitVisitor?,
    _ workspaceRevision: UnsafeMutablePointer<UInt64>?, _ rowsRevision: UnsafeMutablePointer<UInt64>?,
    _ pages: UnsafeMutableRawPointer?, _ loaded: DesktopTabLoaded?
) -> Int32 {
    guard let handle, let column, let row, let profile, let split, let workspaceRevision, let rowsRevision else {
        return WorkspaceStatus.invalid.rawValue
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let child = source.flatMap { owner.regularWindow(for: $0) }
    guard source == nil || child != nil, !owner.visiting,
        let workspace = owner.commandSnapshot(in: child?.id), let revisions = owner.commandRevisions(in: child?.id),
        let original = owner.rawCommandSnapshot(in: child?.id)
    else { return WorkspaceStatus.invalid.rawValue }
    let locked = Set(original.spaces.filter { !owner.protectedAccess.isAccessible($0) }.map(\.id))
    workspaceRevision.pointee = owner.revision
    rowsRevision.pointee = revisions.rows
    owner.visiting = true
    defer { owner.visiting = false }
    workspace.visitDesktopSpacesManager(
        context: context, locked: locked, column: column, row: row, profile: profile, split: split,
        pages: pages, loaded: loaded)
    return WorkspaceStatus.ok.rawValue
}

extension Workspace {
    func visitDesktopSpacesManager(
        context: UnsafeMutableRawPointer?, locked: Set<UUID>, column: SpacesManagerColumnVisitor,
        row: SpacesManagerRowVisitor, profile: SpacesManagerProfileVisitor, split: DesktopSplitVisitor,
        pages: UnsafeMutableRawPointer? = nil, loaded: DesktopTabLoaded? = nil
    ) {
        func visitProfile(_ value: AvenProfile, in space: String) {
            space.withCString { space in
                value.id.uuidString.withCString { id in
                    value.name.withCString { name in
                        (value.icon ?? "").withCString { profile(context, space, id, name, $0) }
                    }
                }
            }
        }
        for value in profiles where protectedSpace(forProfile: value.id) == nil { visitProfile(value, in: "") }
        for entry in spaceColumns {
            let space = entry.space
            let unavailable = locked.contains(space.id)
            var flags: UInt32 =
                (entry.selected ? 1 : 0)
                | (!unavailable && entry.canMoveLeft ? 2 : 0) | (!unavailable && entry.canMoveRight ? 4 : 0)
                | (space.protection != nil ? 8 : 0) | (unavailable ? 16 : 0)
                | (canDeleteSpace && space.protection == nil ? 32 : 0)
                | (canExportSpace(space) && !unavailable ? 64 : 0)
            if !unavailable && space.canShareWebLinks { flags |= 1 << 8 }
            if !unavailable && space.hasPins { flags |= 1 << 9 }
            #if os(Windows)
                if space.protection?.storageVersion == 2 { flags |= 128 }
            #endif
            space.id.uuidString.withCString { id in
                space.profileID.uuidString.withCString { profileID in
                    space.name.withCString { name in
                        space.symbol.withCString { symbol in
                            entry.profileName.withCString { profileName in
                                (space.themeColor ?? "").withCString { tint in
                                    column(
                                        context, id, profileID, name, symbol, profileName, tint, flags,
                                        space.protection.map { $0.method == .deviceOwner ? 1 : 2 } ?? 0)
                                }
                            }
                        }
                    }
                }
            }
            for value in profilesAvailable(toSpace: space.id) { visitProfile(value, in: space.id.uuidString) }
            guard !unavailable else { continue }
            let tabs = Dictionary(uniqueKeysWithValues: space.tabs.map { ($0.id, $0) })
            let paths = FolderTree(pathsIn: space)
            for tab in space.standaloneTabs where tab.isEssential {
                visitDesktopManagerRow(tab, in: space, kind: 4, context: context, visitor: row)
            }
            let open = loaded.map { space.openFolderTabs(context: pages, loaded: $0) } ?? []
            let projection = SidebarRows(space: space, manager: true, openTabIDs: open)
            let items = projection.items
            for item in items {
                switch item {
                case .tab(let id):
                    guard let tab = tabs[id] else { continue }
                    let kind: Int32 =
                        space.split(containing: id) != nil ? 10 : tab.folderID != nil ? 7 : tab.pinned ? 5 : 10
                    visitDesktopManagerRow(tab, in: space, kind: kind, context: context, visitor: row)
                case .folder(let id):
                    guard let folder = paths.folders[id] else { continue }
                    visitDesktopManagerText(
                        context: context, visitor: row, kind: 6, space: space.id.uuidString, id: id.uuidString,
                        folder: folder.parentID?.uuidString ?? "", title: paths.label(id), icon: folder.icon,
                        flags: folder.desktopDisclosure(in: projection))
                case .divider:
                    visitDesktopManagerText(context: context, visitor: row, kind: 8, space: space.id.uuidString)
                case .pinsEnd, .newTab: break
                }
            }
            // Pane facts accompany the anchor row without creating extra rows.
            let visible = Set(
                space.standaloneTabs.filter(\.isEssential).map(\.id)
                    + items.compactMap { item in
                        if case .tab(let id) = item { return id }
                        return nil
                    })
            for tab in space.tabs where !visible.contains(tab.id) {
                visitDesktopManagerRow(tab, in: space, kind: 3, context: context, visitor: row)
            }
            visitSplitRows(in: space, context: context, visitor: split)
        }
    }

    private func visitDesktopManagerRow(
        _ tab: AvenTab, in space: AvenSpace, kind: Int32, context: UnsafeMutableRawPointer?,
        visitor: SpacesManagerRowVisitor
    ) {
        visitDesktopManagerText(
            context: context, visitor: visitor, kind: kind, space: space.id.uuidString, id: tab.id.uuidString,
            folder: tab.folderID?.uuidString ?? "", profile: (tab.profileID ?? space.profileID).uuidString,
            title: tab.displayTitle, url: tab.url.absoluteString, icon: tab.icon ?? "",
            pinnedURL: tab.pinnedDestination?.absoluteString ?? "",
            websiteProfile: websiteProfile(for: tab.url, isPrivate: false)?.uuidString ?? "",
            flags: (tab.id == space.selectedTabID ? 1 : 0) | (tab.pinned ? 4 : 0)
                | (isDesktopPage(tab.url) ? 0 : 8) | (tab.pendingWebNavigation == true ? 128 : 0)
                | tab.desktopRowActionFlags
                | (space.protection == nil && tab.canSetDesktopWebsiteProfile ? 1 << 11 : 0)
                | (tab.canMoveDesktopTab ? 1 << 12 : 0),
            muted: tab.muted == true, pinAway: tab.isAwayFromPinnedURL)
    }

    private func visitDesktopManagerText(
        context: UnsafeMutableRawPointer?, visitor: SpacesManagerRowVisitor, kind: Int32, space: String,
        id: String = "", folder: String = "", profile: String = "", title: String = "", url: String = "",
        icon: String = "", pinnedURL: String = "", websiteProfile: String = "", flags: UInt32 = 0,
        muted: Bool = false, pinAway: Bool = false
    ) {
        space.withCString { space in
            id.withCString { id in
                folder.withCString { folder in
                    profile.withCString { profile in
                        title.withCString { title in
                            url.withCString { url in
                                icon.withCString { icon in
                                    pinnedURL.withCString { pinnedURL in
                                        websiteProfile.withCString {
                                            visitor(
                                                context, kind, space, id, folder, profile, title, url, icon,
                                                pinnedURL, $0, flags, muted ? 1 : 0, pinAway ? 1 : 0)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// Existing folder payload, with the manager's explicit inactive Space scope.
// The old selected-only folder export retains its original authority.
@c(aven_core_workspace_visit_manager_folder)
public func visitDesktopManagerFolder(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ folder: UnsafePointer<CChar>?, _ revision: UnsafeMutablePointer<UInt64>?,
    _ rows: UnsafeMutablePointer<UInt64>?, _ context: UnsafeMutableRawPointer?, _ visitor: FolderVisitor?
) -> Int32 {
    do {
        guard let handle, let revision, let rows, let visitor,
            let space = argumentText(space).flatMap(UUID.init(uuidString:)),
            let profile = argumentText(profile).flatMap(UUID.init(uuidString:)),
            let folder = argumentText(folder).flatMap(UUID.init(uuidString:))
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let child = source.flatMap { owner.regularWindow(for: $0) }
        guard source == nil || child != nil else { throw WorkspaceStatus.invalid }
        let snapshot = try owner.visitFolder(
            in: child?.id, expectedSpace: space, expectedProfile: profile,
            folder: folder, context: context, visitor: visitor, manager: true)
        revision.pointee = snapshot.workspace
        rows.pointee = snapshot.rows
        return WorkspaceStatus.ok.rawValue
    } catch { return (error as? WorkspaceStatus ?? .ioError).rawValue }
}

@c(aven_core_workspace_can_clear_manager_tab)
public func desktopCanClearManagerTab(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ flags: UInt32,
    _ eligible: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    eligible?.pointee = 0
    do {
        guard let handle, let eligible,
            let space = argumentText(space).flatMap(UUID.init(uuidString:)),
            let tab = argumentText(tab).flatMap(UUID.init(uuidString:)),
            let profile = argumentText(profile).flatMap(UUID.init(uuidString:))
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let child = source.flatMap { owner.regularWindow(for: $0) }
        guard source == nil || child != nil else { throw WorkspaceStatus.invalid }
        eligible.pointee =
            try owner.canClearTab(
                in: child?.id, expectedSpace: space, tab: tab,
                sourceProfile: profile, mediaFlags: flags, manager: true) ? 1 : 0
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}
