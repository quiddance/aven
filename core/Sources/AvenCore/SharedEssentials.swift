import Foundation

// Identifies a shortcut across Spaces. A page always has its own tab ID.
package struct EssentialLink: Codable, Equatable, Sendable {
    let id: UUID
    let generated: Bool
}

extension AvenTab {
    package var isSharedEssential: Bool { isEssential && essentialLink != nil }

    fileprivate var isUnusedCopy: Bool {
        essentialLink?.generated == true && essentialPreview == nil && muted != true
    }

    // A new profile must start at the saved address, without any old account's page data.
    mutating func resetSharedEssentialForProfile() {
        guard let link = essentialLink, let shortcut = Shortcut(self) else { return }
        var fresh = shortcut.makeTab()
        fresh.id = id
        fresh.essentialLink = link
        fresh.localEssentialSlot = localEssentialSlot
        self = fresh
    }

    package static func canShareEssential(_ url: URL) -> Bool {
        WebsiteProfile.host(of: url) != nil && url.user == nil && url.password == nil && NavigationInput.isAllowed(url)
    }
}

// Deliberately omit the document title, current URL, favicon and every account-bound field.
private struct Shortcut: Equatable {
    let id: UUID
    let url: URL
    let name: String?
    let icon: String?

    init?(_ tab: AvenTab) {
        guard tab.isEssential, let saved = tab.pinnedDestination, AvenTab.canShareEssential(saved) else { return nil }
        id = tab.essentialLink?.id ?? tab.id
        url = saved
        name = tab.customTitle
        icon = tab.icon
    }

    func apply(to tab: inout AvenTab, unused: Bool) {
        if tab.pinnedURL != url {
            tab.pinnedURL = url
            tab.pinnedTitle = url.host
        }
        if unused && tab.url != url {
            tab.url = url
            tab.title = url.host ?? "New Tab"
            tab.pinnedTitle = tab.title
            tab.faviconData = nil
        }
        tab.customTitle = name
        tab.customTitleURL = nil
        tab.icon = icon
    }

    func makeTab() -> AvenTab {
        var tab = AvenTab(url: url, title: url.host ?? "New Tab", pinned: true)
        tab.essential = true
        tab.essentialLink = EssentialLink(id: id, generated: true)
        apply(to: &tab, unused: true)
        return tab
    }
}

extension Workspace {
    package var sharesEssentials: Bool { preferences?.shareEssentials == true }

    package func canToggleSharedEssentials(in space: UUID, isPrivate: Bool, isDetached: Bool) -> Bool {
        guard !isPrivate, !isDetached, let index = spaceIndex(space), spaces[index].protection == nil else {
            return false
        }
        return sharesEssentials || canShareEssentials(in: space)
    }

    package func canShareEssentials(in space: UUID) -> Bool {
        guard let source = spaces.first(where: { $0.id == space }), source.protection == nil else { return false }
        let grid = source.tabs.filter(\.isEssential)
        return grid.count <= AvenSpace.essentialsLimit && grid.allSatisfy { Shortcut($0) != nil }
    }

    // Resolve once per session transaction, before publishing any window selections or persisting.
    package mutating func reconcileEssentials(from previous: Workspace, retaining: (UUID) -> Bool) {
        guard sharesEssentials || previous.sharesEssentials else { return }
        let starting = !previous.sharesEssentials
        let regular = spaces.indices.filter { spaces[$0].protection == nil }
        let old = Dictionary(uniqueKeysWithValues: previous.spaces.filter { $0.protection == nil }.map { ($0.id, $0) })
        let changed = regular.first { index in
            guard let prior = old[spaces[index].id] else { return false }
            let current = spaces[index]
            guard current.tabs != prior.tabs else { return false }
            return current.shortcuts != prior.shortcuts
        }
        let joining = regular.contains { old[spaces[$0].id] == nil }
        guard starting || !sharesEssentials || changed != nil || joining else { return }
        let seed = starting ? regular.first { spaces[$0].id == selectedSpaceID } : changed
        let existing = regular.first { old[spaces[$0].id] != nil }
        let source = seed ?? existing ?? regular.first
        if sharesEssentials, let source {
            // A displaced pin may be promoted again while its earlier copy is still in the grid.
            for i in spaces[source].tabs.indices
            where spaces[source].tabs[i].isEssential && spaces[source].tabs[i].essentialLink == nil {
                spaces[source].tabs[i].essentialLink = EssentialLink(id: UUID(), generated: false)
            }
        }
        let shortcuts = source.map { spaces[$0].shortcuts } ?? []
        guard shortcuts.count <= AvenSpace.essentialsLimit, Set(shortcuts.map(\.id)).count == shortcuts.count
        else { return }
        for index in regular {
            let incoming = old[spaces[index].id] == nil
            if starting || incoming {
                spaces[index].rememberEssentials(useAsSource: index == source)
            }
            let local = spaces[index]
            func inUse(_ tab: AvenTab) -> Bool {
                if tab.lastVisitedAt != nil || tab.id == local.selectedTabID
                    || local.split(containing: tab.id) != nil || retaining(tab.id)
                {
                    return true
                }
                // Editing the saved URL can itself make an unused tab appear to be away from its pin.
                guard tab.isAwayFromPinnedURL else { return false }
                let prior = old[local.id]?.tabs.first { $0.id == tab.id }
                return prior?.pinnedURL != tab.url
            }
            if sharesEssentials {
                spaces[index].applyShortcuts(shortcuts, inUse: inUse)
            } else {
                spaces[index].restoreEssentials(inUse: inUse)
            }
        }
    }
}

extension AvenSpace {
    fileprivate var shortcuts: [Shortcut] { tabs.compactMap(Shortcut.init) }

    var hasValidEssentialLinks: Bool {
        let links = tabs.compactMap(\.essentialLink)
        guard !links.isEmpty else { return true }
        return protection == nil && links.count <= Self.essentialsLimit
            && Set(links.map(\.id)).count == links.count
            && tabs.allSatisfy { $0.essentialLink == nil || ($0.profileID == nil && Shortcut($0) != nil) }
    }

    fileprivate mutating func rememberEssentials(useAsSource: Bool) {
        var slot = 0
        var rows = tabs
        for i in rows.indices where rows[i].isEssential {
            rows[i].localEssentialSlot = slot
            slot += 1
            if !useAsSource {
                rows[i].essentialLink = nil
                rows[i].essential = nil
            }
        }
        tabs = rows
    }

    fileprivate mutating func applyShortcuts(_ shortcuts: [Shortcut], inUse: (AvenTab) -> Bool) {
        let wanted = Set(shortcuts.map(\.id))
        var matches: [UUID: AvenTab] = [:]
        var rows: [AvenTab] = []
        for var tab in tabs {
            guard tab.isEssential else {
                if tab.essentialLink != nil || !tab.pinned || tab.folderID != nil { tab.localEssentialSlot = nil }
                tab.essentialLink = nil
                rows.append(tab)
                continue
            }
            let key = tab.essentialLink?.id ?? tab.id
            guard wanted.contains(key), matches[key] == nil,
                tab.profileID == nil || tab.profileID == profileID
            else {
                if tab.isUnusedCopy && !inUse(tab) { continue }
                if !wanted.contains(key) { tab.localEssentialSlot = nil }
                tab.essentialLink = nil
                tab.essential = nil
                rows.append(tab)
                continue
            }
            tab.profileID = nil
            tab.essentialLink = tab.essentialLink ?? EssentialLink(id: key, generated: false)
            matches[key] = tab
        }
        let grid = shortcuts.map { shortcut -> AvenTab in
            guard var existing = matches[shortcut.id] else { return shortcut.makeTab() }
            shortcut.apply(to: &existing, unused: !inUse(existing))
            return existing
        }
        tabs = grid + rows
    }

    fileprivate mutating func restoreEssentials(inUse: (AvenTab) -> Bool) {
        var restored: [(Int, AvenTab)] = []
        var rows: [AvenTab] = []
        for var tab in tabs {
            if tab.isUnusedCopy && !inUse(tab) { continue }
            let slot = tab.localEssentialSlot
            tab.essentialLink = nil
            tab.localEssentialSlot = nil
            if let slot, tab.pinned, tab.folderID == nil, tab.liveItem == nil,
                restored.count < Self.essentialsLimit
            {
                tab.essential = true
                restored.append((slot, tab))
            } else {
                tab.essential = nil
                rows.append(tab)
            }
        }
        tabs = restored.sorted { $0.0 < $1.0 }.map(\.1) + rows
    }
}
