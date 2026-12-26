import AvenCore
import AppKit
import AvenBridge

public typealias RegularWindowState = AvenCore.RegularWindowState

private extension WindowPlacement {
    init(_ frame: CGRect) {
        self.init(
            x: Double(frame.origin.x), y: Double(frame.origin.y),
            width: Double(frame.size.width), height: Double(frame.size.height))
    }

    var rectangle: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension RegularWindowState {
    public var frame: CGRect? { placement?.rectangle }

    init(id: UUID, frame: CGRect?, workspace: Workspace, keepSelection: Bool = true) {
        self.init(
            id: id, placement: frame.map(WindowPlacement.init), workspace: workspace, keepSelection: keepSelection)
    }
}

extension Workspace {
    public var primaryWindowFrame: CGRect? {
        get { primaryWindowPlacement?.rectangle }
        set { primaryWindowPlacement = newValue.map(WindowPlacement.init) }
    }
}

@MainActor
public final class RegularWindows {
    public let primary: AvenStore
    private var stores = [AvenStore]()
    private weak var focused: AvenStore?
    private var primaryVisible = true
    private var synchronizing = false
    private var publishingPages = false
    private var emptyWindows = [ObjectIdentifier: UUID]()
    public var windowLayout: (() -> (records: [RegularWindowState], primaryFrame: CGRect?, primaryHidden: Bool))?

    public init(primary: AvenStore) {
        self.primary = primary
        self.focused = primary
        primary.regularWindows = self
    }

    public func add(_ store: AvenStore) {
        if let ids = store.windowTabIDs {
            let existing = Set(allStores.flatMap { $0.windowTabIDs ?? [] })
            store.windowTabIDs = ids.filter { !existing.contains($0) }
        }
        store.pages = primary.pages
        store.setWorkspaceRestoreScheduled(primary.workspaceRestoreScheduled)
        store.regularWindows = self
        stores.append(store)
    }

    public func remove(_ store: AvenStore) {
        emptyWindows.removeValue(forKey: ObjectIdentifier(store))
        stores.removeAll { $0 === store }
        primary.session.closeWindow(store.sessionWindowID)
        store.regularWindows = nil
        store.pages = [:]
        if focused === store { focused = nil }
        refreshVisibility()
    }

    public func activate(_ store: AvenStore) {
        if store === primary { primaryVisible = true }
        focused = store
        refreshVisibility()
    }

    public func hidePrimary() {
        primaryVisible = false
        if focused === primary { focused = nil }
        refreshVisibility()
    }

    private var allStores: [AvenStore] { [primary] + stores }

    func settingsSource(_ id: UUID) -> AvenStore? {
        allStores.first { $0.sessionWindowID == id && !$0.isShutDown }
    }

    func clearFolioSelection(_ id: UUID) {
        for store in allStores where store.selectedFolioID == id { store.selectedFolioID = nil }
    }

    func detachedOwner(of id: UUID) -> AvenStore? {
        allStores.first { $0.windowTabIDs?.contains(id) == true }
    }

    func focusOwnedTab(_ id: UUID, outside source: AvenStore) -> Bool {
        guard let owner = detachedOwner(of: id), owner !== source else { return false }
        owner.selectTab(id)
        owner.focusBrowser()
        return true
    }

    func presentation(_ workspace: Workspace, for store: AvenStore) -> Workspace {
        let owned = Set(store.windowTabIDs ?? [])
        let elsewhere = Set(allStores.filter { $0 !== store }.flatMap { $0.windowTabIDs ?? [] })
        guard store.isTabWindow || !elsewhere.isEmpty else { return workspace }
        var result = workspace
        for index in result.spaces.indices {
            result.spaces[index].tabs.removeAll {
                store.isTabWindow ? !owned.contains($0.id) : elsewhere.contains($0.id)
            }
            if store.isTabWindow {
                result.spaces[index].folders = []
            }
        }
        return result
    }

    func canDisplayTab(_ id: UUID, in store: AvenStore) -> Bool {
        if let owned = store.windowTabIDs { return owned.contains(id) }
        return !stores.contains { $0 !== store && $0.windowTabIDs?.contains(id) == true }
    }

    public func canMoveTab(_ id: UUID, from source: AvenStore, to destination: AvenStore) -> Bool {
        guard source !== destination, allStores.contains(where: { $0 === source }),
            allStores.contains(where: { $0 === destination }), let tab = source.tab(id), !tab.pinned,
            tab.liveItem == nil, source.windowTabIDs?.contains(id) != false,
            let origin = source.workspace.spaces.first(where: { $0.tabs.contains(where: { $0.id == id }) }),
            !source.isSpaceLocked(origin.id), !destination.isSpaceLocked(destination.space.id)
        else { return false }
        return origin.id == destination.space.id || (origin.protection == nil && destination.space.protection == nil)
    }

    @discardableResult
    public func moveTab(_ id: UUID, from source: AvenStore, to destination: AvenStore, before: UUID? = nil) -> Bool {
        guard canMoveTab(id, from: source, to: destination), let location = source.workspace.tabLocation(id) else {
            return false
        }
        var updated = destination.workspace
        let origin = updated.spaces[location.space]
        if origin.id != destination.space.id {
            updated.spaces[location.space].tabs[location.tab].profileID = updated.profile(forTab: id)
        }
        _ = updated.spaces[location.space].removeSplitTab(id)
        let request = TabTransfer(
            tabID: id, destinationID: destination.space.id, placement: .tabs, before: before, activate: true)
        guard
            case .ready(let plan) = request.decide(in: updated, isPrivate: false, hasLivePage: source.pages[id] != nil),
            !plan.replacesIdentity,
            let moved = plan.applying(to: updated, replacementID: id, hasLivePage: source.pages[id] != nil)
        else { return false }
        source.windowTabIDs?.removeAll { $0 == id }
        if destination.isTabWindow, destination.windowTabIDs?.contains(id) == false {
            destination.windowTabIDs?.append(id)
        }
        destination.workspace = moved
        deselect(id, outside: destination)
        destination.selectTab(id)
        if source.selectedTab == nil, let next = source.space.tabs.last { source.selectTab(next.id) }
        save(from: destination)
        return true
    }

    func protectionDidChange() {
        for store in allStores { store.refreshProtectedContent() }
    }

    func displayStore(for id: UUID) -> AvenStore? {
        let focusedID = focused.map(ObjectIdentifier.init)
        let visible = allStores.lazy.filter { ($0 !== self.primary || self.primaryVisible) && $0.displaysPage(id) }
        let host = WindowPageRouting.displayHost(
            focused: focusedID, focusedDisplaysPage: focused?.displaysPage(id) == true,
            visibleHosts: visible.map(ObjectIdentifier.init))
        if host == focusedID { return focused }
        return allStores.first { ObjectIdentifier($0) == host }
    }

    func eventStore(for identifier: String) -> AvenStore? {
        if let id = UUID(uuidString: identifier), primary.tab(id) != nil {
            let displayed = displayStore(for: id)
            let host = WindowPageRouting.eventHost(
                display: displayed.map(ObjectIdentifier.init), focused: focused.map(ObjectIdentifier.init),
                primary: ObjectIdentifier(primary))
            return [displayed, focused, primary].compactMap { $0 }.first { ObjectIdentifier($0) == host }
        }
        return allStores.first {
            $0.hoverPreviewPageID?.uuidString == identifier || $0.ownsAuxiliaryPage?(identifier) == true
        }
    }

    func notifyPageChange(_ id: UUID, page: AVPage, refreshWindow: Bool = true) {
        for store in stores {
            if refreshWindow { store.objectWillChange.send() }
            store.readerPageDidChange(id, page: page)
        }
    }

    func isSelected(_ id: UUID) -> Bool {
        allStores.contains { $0.workspace.isTabSelected(id) }
    }

    func deselect(_ id: UUID, outside source: AvenStore) {
        replaceSelection(id, with: nil, outside: source)
    }

    func replaceSelection(_ id: UUID, with replacement: UUID?, outside source: AvenStore) {
        primary.session.replaceSelection(id, with: replacement, outside: source.sessionWindowID)
    }

    func publishPages(from source: AvenStore) {
        guard !publishingPages else { return }
        publishingPages = true
        defer { publishingPages = false }
        if source !== primary { primary.pages = source.pages }
        for store in stores where store !== source { store.pages = primary.pages }
    }

    func publishRestoreStatus(_ scheduled: Bool) {
        for store in stores { store.setWorkspaceRestoreScheduled(scheduled) }
    }

    func save(from source: AvenStore, deferWrite: Bool = false) {
        guard !synchronizing else { return }
        synchronizing = true
        for store in stores where store.isTabWindow && !store.isSpaceLocked(store.space.id) {
            store.windowTabIDs = store.windowTabIDs?.filter { store.tab($0) != nil }
            let key = ObjectIdentifier(store)
            if store.windowTabIDs?.isEmpty == true {
                guard emptyWindows[key] == nil else { continue }
                let token = UUID()
                emptyWindows[key] = token
                DispatchQueue.main.async { [weak self, weak store] in
                    if self?.emptyWindows[key] == token, store?.windowTabIDs?.isEmpty == true {
                        store?.tabWindowDidEmpty?()
                    }
                }
            } else {
                emptyWindows[key] = nil
                if store.selectedTab == nil, let next = store.windowTabIDs?.last { store.selectTab(next) }
            }
        }
        for store in allStores where store !== source {
            if let reader = store.readerArticle, store.tab(reader.tabID)?.url != reader.sourceURL {
                store.closeReader()
            }
        }
        refreshVisibility()
        if let layout = windowLayout?() {
            primary.applyWorkspace {
                $0.regularWindowStates = layout.records.isEmpty ? nil : layout.records
                $0.primaryWindowFrame = layout.primaryFrame
                $0.primaryWindowHidden = layout.primaryHidden ? true : nil
            }
        }
        primary.writeWorkspace(deferWrite: deferWrite)
        synchronizing = false
    }

    public func saveLayout() { save(from: primary) }

    private func refreshVisibility() {
        for store in allStores { store.refreshWindowPages(); store.objectWillChange.send() }
    }
}

extension AvenStore {
    public func makeRegularWindowStore(restoring state: RegularWindowState? = nil) -> AvenStore {
        let starting =
            state
            ?? RegularWindowState(
                id: UUID(), frame: nil, workspace: workspace, keepSelection: false)
        let store = AvenStore(
            engine: engine, stateURL: workspaceURL, pasteboard: pasteboard,
            mirror: starting.applying(to: workspace), shared: self)
        if let ids = state?.tabIDs {
            var seen = Set<UUID>()
            let allowed = Set(store.space.tabs.map(\.id))
            store.windowTabIDs = ids.filter {
                seen.insert($0).inserted && (store.isSpaceLocked(store.space.id) || allowed.contains($0))
            }
        }
        return store
    }

    public func regularWindowState(id: UUID, frame: CGRect) -> RegularWindowState {
        var result = RegularWindowState(id: id, frame: frame, workspace: workspace)
        result.tabIDs = windowTabIDs
        return result
    }

    public func configureTabWindow(_ ids: [UUID], spaceID: UUID) {
        windowTabIDs = ids
        workspace.selectedSpaceID = spaceID
    }

    public func canMoveTabToWindow(_ id: UUID, to destination: AvenStore) -> Bool {
        regularWindows?.canMoveTab(id, from: self, to: destination) == true
    }

    @discardableResult
    public func moveTabToWindow(_ id: UUID, to destination: AvenStore, before: UUID? = nil) -> Bool {
        regularWindows?.moveTab(id, from: self, to: destination, before: before) == true
    }

    public func closeTabWindowTabs(completion: @escaping (Bool) -> Void) {
        guard windowTabIDs != nil else { completion(true); return }
        confirmClose(currentPages: { store in (store.windowTabIDs ?? []).compactMap { store.pages[$0] } }) {
            [weak self] allowed in
            guard let self, allowed else { completion(false); return }
            for id in self.windowTabIDs ?? [] {
                if let tab = self.tab(id) { self.finishClosing(tab, selectNext: false, refresh: false) }
            }
            completion(true)
        }
    }
}
