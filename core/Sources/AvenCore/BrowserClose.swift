import Foundation

package enum SelectedCloseAction {
    case releaseNotes, window, commandBar, library, tab(UUID), none

    package static func resolve(
        releaseNotes: Bool, commandBar: Bool, library: Bool, selectedTab: UUID?, canCloseWindow: Bool
    ) -> Self {
        if releaseNotes && !library && !commandBar { return .releaseNotes }
        if selectedTab == nil && !releaseNotes && canCloseWindow { return .window }
        if commandBar { return .commandBar }
        if library { return .library }
        if let selectedTab { return .tab(selectedTab) }
        return .none
    }
}

package struct ClosePreflight {
    package enum Step: Equatable {
        case confirm(Int), finished(Bool)
    }

    private let count: Int
    private var step = 0
    private var vetoed = false

    package init(pageCount: Int) { count = pageCount }

    package var next: Step {
        if vetoed { return .finished(false) }
        return step < count ? .confirm(step) : .finished(true)
    }

    package mutating func receive(_ allowed: Bool, at index: Int) -> Bool {
        guard next == .confirm(index) else { return false }
        if allowed { step += 1 } else { vetoed = true }
        return true
    }
}

extension Workspace {
    package func hasOpenTabs(excluding excluded: UUID?, isLoaded: (UUID) -> Bool) -> Bool {
        spaces.contains { space in
            space.tabs.contains { tab in tab.id != excluded && (!tab.pinned || isLoaded(tab.id)) }
        }
    }

    package func archivableTabs(now: Date, isSelected: (UUID) -> Bool, hasProtectedMedia: (UUID) -> Bool) -> [AvenTab] {
        spaces.flatMap { space in
            space.tabs.filter { tab in
                let profile = tab.profileID ?? space.profileID
                let hours =
                    profiles.first { $0.id == profile }?.preferences?.archiveHours
                    ?? ProfilePreferences().archiveHours
                return hours > 0 && tab.folioID == nil && !tab.pinned && tab.id != space.selectedTabID
                    && space.split(containing: tab.id) == nil
                    && !isSelected(tab.id) && now.timeIntervalSince(tab.lastVisitedAt ?? now) >= Double(hours) * 3600
                    && !hasProtectedMedia(tab.id)
            }
        }
    }

    package struct ClosedTab {
        package let remainingSplit: UUID?
    }

    package mutating func finishClosing(_ tab: AvenTab, selectNext: Bool) -> ClosedTab? {
        guard let position = tabLocation(tab.id) else { return nil }
        let index = position.space
        let remainingSplit = spaces[index].removeSplitTab(tab.id)
        webKitNavigation?.removeValue(forKey: tab.id)
        if tab.pinned {
            tabNavigation?.removeValue(forKey: tab.id)
            spaces[index].tabs[position.tab].url = tab.pinnedURL ?? tab.url
            spaces[index].tabs[position.tab].title = tab.pinnedTitle ?? tab.title
        } else {
            dismissLiveItem(tab.id)
            if tab.folioID == nil {
                var archived = tab
                archived.liveItem = nil
                if archivedTabs == nil { archivedTabs = [] }
                archivedTabs?.append(
                    ArchivedTab(
                        tab: archived, spaceID: spaces[index].id, profileID: tab.profileID ?? spaces[index].profileID))
            } else {
                // The last editor closing can leave no active Folio for the
                // snapshot filter to find. Retire its window references now.
                regularWindowStates = regularWindowStates?.compactMap { state in
                    var updated = state.replacingSelection(tab.id, with: remainingSplit)
                    updated.tabIDs = state.tabIDs?.filter { $0 != tab.id }
                    return updated.tabIDs?.isEmpty == true ? nil : updated
                }
            }
            spaces[index].tabs.remove(at: position.tab)
        }
        if spaces[index].selectedTabID == tab.id {
            spaces[index].selectedTabID =
                remainingSplit ?? (selectNext && !tab.pinned ? spaces[index].tabs.last?.id : nil)
        }
        return ClosedTab(remainingSplit: remainingSplit)
    }
}

extension AvenTab {
    package func canClear(audible: Bool, meeting: Bool, pictureInPicture: Bool) -> Bool {
        !pinned && !audible && !meeting && !pictureInPicture
    }

    package func removedPin() -> AvenTab {
        var tab = self
        tab.url = pinnedURL ?? url
        tab.title = pinnedTitle ?? title
        tab.pinned = false
        tab.pinnedURL = nil
        tab.pinnedTitle = nil
        tab.folderID = nil
        tab.essential = nil
        tab.essentialLink = nil
        tab.localEssentialSlot = nil
        return tab
    }
}
