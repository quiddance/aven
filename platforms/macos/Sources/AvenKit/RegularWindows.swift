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
    public var windowLayout: (() -> (records: [RegularWindowState], primaryFrame: CGRect?, primaryHidden: Bool))?

    public init(primary: AvenStore) {
        self.primary = primary
        self.focused = primary
        primary.regularWindows = self
    }

    public func add(_ store: AvenStore) {
        store.pages = primary.pages
        store.regularWindows = self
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

    func notifyPageChange(_ id: UUID, page: AVPage) {
        for store in stores {
            store.objectWillChange.send()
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
        for store in allStores where store !== source {
            store.applyWorkspace { $0.replaceSelection(id, with: replacement) }
        }
    }

    func publishPages(from source: AvenStore) {
        guard !publishingPages else { return }
        publishingPages = true
        defer { publishingPages = false }
        if source !== primary { primary.pages = source.pages }
        for store in stores where store !== source { store.pages = primary.pages }
    }

    func save(from source: AvenStore) {
        guard !synchronizing else { return }
        synchronizing = true
        for store in allStores where store !== source {
            let selection = RegularWindowSelection(workspace: store.workspace)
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
