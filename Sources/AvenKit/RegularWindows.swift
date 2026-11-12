import AppKit
import AvenBridge

public struct RegularWindowState: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let frame: CGRect?
    let spaceID: UUID
    let selections: [UUID: UUID]

    init(id: UUID, frame: CGRect?, workspace: Workspace, keepSelection: Bool = true) {
        self.id = id
        self.frame = frame
        spaceID = workspace.selectedSpaceID
        selections =
            keepSelection
            ? Dictionary(
                uniqueKeysWithValues: workspace.spaces.compactMap { space in
                    space.selectedTabID.map { (space.id, $0) }
                }) : [:]
    }

    func applying(to workspace: Workspace) -> Workspace {
        var result = workspace
        if workspace.spaces.contains(where: { $0.id == spaceID }) { result.selectedSpaceID = spaceID }
        for index in result.spaces.indices {
            let id = selections[result.spaces[index].id]
            result.spaces[index].selectedTabID = result.spaces[index].tabs.contains(where: { $0.id == id }) ? id : nil
        }
        return result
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
    public var windowLayout: (() -> (records: [RegularWindowState], primaryFrame: CGRect?, primaryHidden: Bool))?

    public init(primary: AvenStore) {
        self.primary = primary
        self.focused = primary
        primary.regularWindows = self
    }

    public func add(_ store: AvenStore) {
        store.regularWindows = self
        store.pages = primary.pages
        stores.append(store)
    }

    public func remove(_ store: AvenStore) {
        stores.removeAll { $0 === store }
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

    func displayStore(for id: UUID) -> AvenStore? {
        if let focused, focused.displaysPage(id) { return focused }
        return allStores.first { ($0 !== primary || primaryVisible) && $0.displaysPage(id) }
    }

    func eventStore(for identifier: String) -> AvenStore? {
        if let id = UUID(uuidString: identifier), primary.tab(id) != nil {
            return displayStore(for: id) ?? focused ?? primary
        }
        return allStores.first {
            $0.hoverPreviewPageID?.uuidString == identifier || $0.ownsAuxiliaryPage?(identifier) == true
        }
    }

    func notifyPageChange(_ id: UUID, page: AVPage) {
        for store in stores {
            store.objectWillChange.send()
            store.readerPageDidChange(id, page: page)
        }
    }

    func isSelected(_ id: UUID) -> Bool {
        allStores.contains { $0.workspace.spaces.contains { $0.selectedTabID == id } }
    }

    func deselect(_ id: UUID, outside source: AvenStore) {
        for store in allStores where store !== source {
            for index in store.workspace.spaces.indices where store.workspace.spaces[index].selectedTabID == id {
                store.workspace.spaces[index].selectedTabID = nil
            }
        }
    }

    func replaceSelection(_ id: UUID, with replacement: UUID, outside source: AvenStore) {
        for store in allStores where store !== source {
            for index in store.workspace.spaces.indices where store.workspace.spaces[index].selectedTabID == id {
                store.workspace.spaces[index].selectedTabID = replacement
            }
        }
    }

    func publishPages(from source: AvenStore) {
        guard !publishingPages else { return }
        publishingPages = true
        for store in allStores where store !== source { store.pages = source.pages }
        publishingPages = false
    }

    func save(from source: AvenStore) {
        guard !synchronizing else { return }
        synchronizing = true
        for store in allStores where store !== source {
            let selection = RegularWindowState(id: UUID(), frame: nil, workspace: store.workspace)
            let projected = selection.applying(to: source.workspace)
            if projected != store.workspace { store.workspace = projected }
            if let reader = store.readerArticle, store.tab(reader.tabID)?.url != reader.sourceURL {
                store.closeReader()
            }
        }
        refreshVisibility()
        if let layout = windowLayout?() {
            primary.workspace.regularWindowStates = layout.records.isEmpty ? nil : layout.records
            primary.workspace.primaryWindowFrame = layout.primaryFrame
            primary.workspace.primaryWindowHidden = layout.primaryHidden ? true : nil
        }
        primary.writeWorkspace()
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
        return AvenStore(engine: engine, stateURL: workspaceURL, mirror: starting.applying(to: workspace), shared: self)
    }

    public func regularWindowState(id: UUID, frame: CGRect) -> RegularWindowState {
        RegularWindowState(id: id, frame: frame, workspace: workspace)
    }
}
