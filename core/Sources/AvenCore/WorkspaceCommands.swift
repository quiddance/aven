import Foundation

extension Workspace {
    package func spaceIndex(_ id: UUID) -> Int? { spaces.firstIndex { $0.id == id } }

    package mutating func selectTab(_ id: UUID, visitedAt date: Date) -> Bool {
        guard let location = tabLocation(id) else { return false }
        selectedSpaceID = spaces[location.space].id
        spaces[location.space].selectedTabID = id
        spaces[location.space].tabs[location.tab].lastVisitedAt = date
        return true
    }

    package mutating func focusTab(_ id: UUID, inSpace index: Int, visitedAt date: Date) {
        spaces[index].selectedTabID = id
        if let location = tabLocation(id) { spaces[location.space].tabs[location.tab].lastVisitedAt = date }
    }

    package mutating func addSpace(name: String, profileID: UUID, isPrivate: Bool, symbol: String = "circle.fill")
        -> UUID?
    {
        let name = BrowserEditorInput.name(name)
        guard !isPrivate, !name.isEmpty, SpaceSymbols.accepts(symbol), profiles.contains(where: { $0.id == profileID }),
            protectedSpace(forProfile: profileID) == nil
        else { return nil }
        let space = AvenSpace(name: name, symbol: symbol, profileID: profileID)
        spaces.append(space)
        return space.id
    }

    package mutating func addProfile(name: String, icon: String?, isPrivate: Bool, spaceID: UUID? = nil) -> AvenProfile?
    {
        let name = BrowserEditorInput.name(name)
        guard !isPrivate, !name.isEmpty, icon.map(SpaceSymbols.accepts) ?? true,
            spaceID.map({ spaceIndex($0) != nil }) ?? true
        else { return nil }
        let profile = AvenProfile(name: name, icon: icon)
        profiles.append(profile)
        return profile
    }

    package mutating func editProfile(_ id: UUID, name: String, icon: String?) -> Bool {
        let name = BrowserEditorInput.name(name)
        guard !name.isEmpty, icon.map(SpaceSymbols.accepts) ?? true,
            let index = profiles.firstIndex(where: { $0.id == id })
        else { return false }
        profiles[index].name = name
        profiles[index].icon = icon
        return true
    }

    package func canRemoveProfile(_ id: UUID, isImporting: Bool = false) -> Bool {
        !isImporting && profiles.count > 1 && profiles.contains(where: { $0.id == id })
            && !spaces.contains(where: { $0.profileID == id || $0.tabs.contains { $0.profileID == id } })
            && !(glances ?? []).contains(where: { $0.profileID == id })
            && !(archivedTabs ?? []).contains(where: { $0.profileID == id })
    }

    package mutating func removeProfile(_ id: UUID, isImporting: Bool) -> Bool {
        guard canRemoveProfile(id, isImporting: isImporting) else { return false }
        profiles.removeAll { $0.id == id }
        mobileExtensionInstallations?.removeAll { $0.profile == id }
        if mobileExtensionInstallations?.isEmpty == true { mobileExtensionInstallations = nil }
        websiteProfiles = websiteProfiles?.filter { $0.value != id }
        if websiteProfiles?.isEmpty == true { websiteProfiles = nil }
        return true
    }

    package mutating func editSpace(
        _ id: UUID, name: String, symbol: String, themeColor: String?, theme: SpaceTheme?
    ) -> Bool {
        let name = BrowserEditorInput.name(name)
        guard !name.isEmpty, !symbol.isEmpty, Self.validThemeColor(themeColor), theme?.isValid != false,
            let index = spaceIndex(id)
        else { return false }
        var space = spaces[index]
        space.name = name
        space.symbol = symbol
        space.themeColor = themeColor
        if let theme { space.theme = theme == SpaceTheme() ? nil : theme }
        guard space != spaces[index] else { return false }
        spaces[index] = space
        return true
    }

    package mutating func setSpaceTheme(_ id: UUID, color: String?) -> Bool {
        guard Self.validThemeColor(color), let index = spaceIndex(id) else { return false }
        var space = spaces[index]
        space.themeColor = color
        space.theme?.gradient = nil
        spaces[index] = space
        return true
    }

    private static func validThemeColor(_ color: String?) -> Bool {
        color == nil || color?.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
    }

    package mutating func moveSpace(_ id: UUID, by offset: Int) -> Bool {
        guard let index = spaceIndex(id), spaces.indices.contains(index + offset) else { return false }
        spaces.swapAt(index, index + offset)
        return true
    }

    package func profileChangeSource(_ id: UUID, to profileID: UUID) -> AvenSpace? {
        guard profiles.contains(where: { $0.id == profileID }), let index = spaceIndex(id),
            spaces[index].profileID != profileID, spaces[index].protection == nil,
            protectedSpace(forProfile: profileID) == nil
        else { return nil }
        return spaces[index]
    }

    package mutating func changeSpaceProfile(at index: Int, to profileID: UUID) -> [(UUID, UUID)] {
        guard spaces.indices.contains(index), spaces[index].protection == nil,
            protectedSpace(forProfile: profileID) == nil, profiles.contains(where: { $0.id == profileID })
        else { return [] }
        migrateSmartFeatures()
        detachSmartFolders(inSpace: index)
        spaces[index].profileID = profileID
        let order = spaces[index].pinnedOrder
        var replaced: [(UUID, UUID)] = []
        for tab in spaces[index].tabs.indices where spaces[index].tabs[tab].profileID == nil {
            let previous = spaces[index].tabs[tab].id
            let replacement = UUID()
            spaces[index].tabs[tab].id = replacement
            spaces[index].replaceSplitTab(previous, with: replacement)
            if spaces[index].selectedTabID == previous { spaces[index].selectedTabID = replacement }
            replaced.append((previous, replacement))
        }
        let replacements = Dictionary(uniqueKeysWithValues: replaced)
        spaces[index].pinnedOrder = order?.map { item in
            if case .tab(let id) = item { return .tab(replacements[id] ?? id) }
            return item
        }
        return replaced
    }

    package mutating func deleteSpace(at index: Int) {
        guard spaces[index].protection == nil else { return }
        let id = spaces.remove(at: index).id
        if var preferences {
            preferences.trafficRules.removeAll { $0.spaceID == id }
            if preferences.defaultLinkSpaceID == id { preferences.defaultLinkSpaceID = nil }
            self.preferences = preferences
        }
        if selectedSpaceID == id { selectedSpaceID = spaces[min(index, spaces.count - 1)].id }
    }

    package mutating func exportSpace(_ id: UUID, toSpace target: UUID) -> Bool {
        guard id != target, let source = spaceIndex(id).map({ spaces[$0] }), canExportSpace(source),
            let index = spaceIndex(target)
        else { return false }
        let folder = AvenFolder(name: source.name)
        spaces[index].folders.append(folder)
        let exportedTabs =
            source.pinnedOrder == nil
            ? source.tabs
            : source.selectionOrder(includingHidden: true).compactMap { id in source.tabs.first { $0.id == id } }
        // shortcut: export flattens pin folders; preserve their hierarchy when nested folders are supported.
        spaces[index].tabs += exportedTabs.filter { $0.folioID == nil }.map { tab in
            var copy = AvenTab(url: tab.pinnedURL ?? tab.url, title: tab.displayTitle, pinned: true)
            copy.customTitle = tab.activeCustomTitle
            copy.icon = tab.icon
            copy.faviconData = tab.faviconData
            copy.folderID = folder.id
            return copy
        }
        return true
    }

    package mutating func renameTab(_ id: UUID, name: String) -> Bool {
        let name = BrowserEditorInput.name(name)
        guard !name.isEmpty, let position = tabLocation(id) else { return false }
        var tab = spaces[position.space].tabs[position.tab]
        guard name != tab.displayTitle else { return false }
        tab.customTitle = name
        tab.customTitleURL = tab.pinned ? nil : tab.url
        spaces[position.space].tabs[position.tab] = tab
        return true
    }

    package mutating func setTabIcon(_ id: UUID, icon: String?) -> Bool {
        guard icon.map(SpaceSymbols.accepts) ?? true, let position = tabLocation(id) else { return false }
        spaces[position.space].tabs[position.tab].icon = icon
        return true
    }

    package mutating func editPinnedURL(_ id: UUID, address: String) -> Bool {
        guard let url = BrowserEditorInput.pinnedURL(address), let position = tabLocation(id),
            spaces[position.space].tabs[position.tab].pinned,
            spaces[position.space].tabs[position.tab].liveItem == nil
        else { return false }
        var tab = spaces[position.space].tabs[position.tab]
        // Only the current document can supply a title for a new destination.
        if url == tab.url, url != tab.pinnedURL {
            tab.pinnedTitle = tab.title
        }
        tab.pinnedURL = url
        spaces[position.space].tabs[position.tab] = tab
        return true
    }

    package mutating func toggleMute(_ id: UUID) -> Bool? {
        guard let position = tabLocation(id) else { return nil }
        let muted = !(spaces[position.space].tabs[position.tab].muted ?? false)
        spaces[position.space].tabs[position.tab].muted = muted
        return muted
    }

    package mutating func duplicateTab(_ id: UUID, websiteProfile: UUID?) -> UUID? {
        guard let position = tabLocation(id) else { return nil }
        let original = spaces[position.space].tabs[position.tab]
        var copy = AvenTab(url: original.url, title: original.title)
        copy.profileID = navigationProfile(websiteProfile ?? original.profileID, inSpace: position.space)
        copy.customTitle = original.activeCustomTitle
        spaces[position.space].insertConnectedTab(copy, after: position.tab)
        return copy.id
    }

    package mutating func addFolder(name: String, inSpace id: UUID?, isPrivate: Bool) -> Bool {
        let name = BrowserEditorInput.name(name)
        guard !isPrivate, !name.isEmpty, let index = spaceIndex(id ?? selectedSpaceID) else { return false }
        spaces[index].folders.append(AvenFolder(name: name))
        return true
    }

    package mutating func togglePinnedSection(inSpace id: UUID?) -> Bool {
        guard let index = spaceIndex(id ?? selectedSpaceID) else { return false }
        spaces[index].pinsCollapsed.toggle()
        return true
    }

    private func folderLocation(_ id: UUID, inSpace spaceID: UUID?) -> (space: Int, folder: Int)? {
        guard let space = spaceIndex(spaceID ?? selectedSpaceID),
            let folder = spaces[space].folders.firstIndex(where: { $0.id == id })
        else { return nil }
        return (space, folder)
    }

    package mutating func toggleFolder(_ id: UUID, inSpace spaceID: UUID?) -> Bool {
        guard let location = folderLocation(id, inSpace: spaceID) else { return false }
        spaces[location.space].folders[location.folder].collapsed.toggle()
        return true
    }

    package mutating func renameFolder(_ id: UUID, name: String, inSpace spaceID: UUID?) -> Bool {
        let name = BrowserEditorInput.name(name)
        guard !name.isEmpty, let location = folderLocation(id, inSpace: spaceID),
            spaces[location.space].folders[location.folder].live == nil
        else { return false }
        spaces[location.space].folders[location.folder].name = name
        return true
    }

    package mutating func setFolderIcon(_ id: UUID, icon: String, inSpace spaceID: UUID?) -> Bool {
        let icon = BrowserEditorInput.name(icon)
        guard !icon.isEmpty, AvenFolder.validIcon(icon), let location = folderLocation(id, inSpace: spaceID),
            spaces[location.space].folders[location.folder].live == nil
        else { return false }
        spaces[location.space].folders[location.folder].icon = icon
        return true
    }

    package mutating func removeFolder(_ id: UUID, inSpace spaceID: UUID?) -> Bool {
        guard let space = spaceIndex(spaceID ?? selectedSpaceID),
            spaces[space].folders.first(where: { $0.id == id })?.live == nil
        else { return false }
        let order = spaces[space].pinnedOrder.map { _ in spaces[space].pinnedItems }
        let children = spaces[space].tabs.filter { $0.folderID == id }.map { AvenSpace.PinnedItem.tab($0.id) }
        spaces[space].folders.removeAll { $0.id == id }
        for index in spaces[space].tabs.indices where spaces[space].tabs[index].folderID == id {
            spaces[space].tabs[index].folderID = nil
        }
        if let order {
            spaces[space].pinnedOrder = order.flatMap { $0 == .folder(id) ? children : [$0] }
        }
        return true
    }

    package mutating func reorderSplit(_ anchor: UUID, before: UUID?, inSpace spaceID: UUID) -> Bool {
        guard before != anchor, let position = tabLocation(anchor), spaces[position.space].id == spaceID,
            spaces[position.space].split(containing: anchor)?.anchor == anchor
        else { return false }
        var tabs = spaces[position.space].tabs
        let row = tabs.remove(at: position.tab)
        let index = before.flatMap { id in tabs.firstIndex { $0.id == id } } ?? tabs.endIndex
        tabs.insert(row, at: index)
        spaces[position.space].tabs = tabs
        return true
    }

    package mutating func dissolveSplit(_ id: UUID, inSpace spaceID: UUID) -> Bool {
        guard let index = spaceIndex(spaceID) else { return false }
        spaces[index].splits.removeAll { $0.id == id }
        return true
    }

    package func restorationSpace(for archived: ArchivedTab) -> UUID? {
        if let index = spaceIndex(archived.spaceID),
            archived.tab.profileID != nil || spaces[index].profileID == archived.profileID
        {
            return archived.spaceID
        }
        return spaces.first { $0.profileID == archived.profileID }?.id
    }

    package mutating func restoreArchivedTab(_ archived: ArchivedTab, to target: UUID) -> UUID? {
        guard let space = spaceIndex(target),
            canUseProfile(archived.tab.profileID ?? archived.profileID, inSpace: target),
            protectedSpace(forProfile: archived.profileID).map({ $0.id == target }) ?? true,
            spaces[space].protection == nil || spaces[space].profileID == archived.profileID
        else { return nil }
        var tab = archived.tab
        tab.id = UUID()
        if let history = tabNavigation?.removeValue(forKey: archived.tab.id) {
            tabNavigation?[tab.id] = history
        }
        spaces[space].tabs.append(tab)
        archivedTabs?.removeAll { $0.id == archived.id }
        return tab.id
    }

    package mutating func pruneSavedNavigation() {
        guard let tabNavigation else { return }
        let retainedIDs = Set(spaces.flatMap(\.tabs).map(\.id) + (archivedTabs ?? []).map(\.tab.id))
        let retained = tabNavigation.filter { retainedIDs.contains($0.key) }
        if retained != tabNavigation { self.tabNavigation = retained.isEmpty ? nil : retained }
    }
}

extension AvenSpace {
    package func hasSameTabs(as other: AvenSpace) -> Bool {
        Set(tabs.map(\.id)) == Set(other.tabs.map(\.id))
    }

    package mutating func applySplit(_ ids: [UUID], layout: SplitLayout, focus: UUID, beside anchor: UUID?) -> Bool {
        let members = Set(ids)
        guard ids.count == layout.tileCount, members.count == ids.count, members.contains(focus),
            anchor.map(members.contains) ?? true, members.isSubset(of: Set(tabs.map(\.id)))
        else { return false }
        setSplit(ids, layout: layout, beside: anchor)
        return true
    }

    package func paneMove(row: Int, column: Int) -> (ids: [UUID], layout: SplitLayout, focus: UUID)? {
        guard let split = activeSplit, let focus = selectedTabID, let source = split.tabIDs.firstIndex(of: focus)
        else { return nil }
        let destination: (layout: SplitLayout, slot: Int)
        if split.layout == .grid {
            let targetRow = row == 1 ? source / 2 : row / 2
            let targetColumn = column == 1 ? source % 2 : column / 2
            destination = (.grid, targetRow * 2 + targetColumn)
        } else if let placement = SplitLayout.dropPlacement(tileCount: split.tabIDs.count, row: row, column: column) {
            destination = placement
        } else {
            return nil
        }
        guard destination.layout != split.layout || destination.slot != source else { return nil }
        let order = destination.layout.orderByMovingPane(
            in: split.tabIDs, from: source, to: destination.slot, fromLayout: split.layout)
        return (order, destination.layout, focus)
    }
}

extension AvenTab {
    package var pinnedDestination: URL? {
        guard pinned, let pinnedURL, NavigationInput.isAllowed(pinnedURL) else { return nil }
        return pinnedURL
    }
}
