import AvenCore
import Foundation

/// Both regular Library sections replace the sidebar in an admitted page slot.
struct DesktopWindowOpening {
    let scope: DesktopLibraryArchive.Scope
    let host: DesktopArchiveSearch.Host
    private let width: Int
    private let context: UInt64
    private let page: UInt64

    init?(
        owner: DesktopWorkspace, state: DesktopSidebarState, host: DesktopArchiveSearch.Host, width: Int, page: UInt64,
        profiles: DesktopLibraryArchive.Profiles
    ) {
        let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
        guard (360...480).contains(width), let context = owner.commandRevisions(in: child)?.context,
            let model = owner.commandSnapshot(in: child), let index = model.spaceIndex(state.spaceID),
            let tab = model.spaces[index].selectedTabID, let profile = model.profile(forTab: tab)
        else { return nil }
        let scope = DesktopLibraryArchive.Scope(
            window: state.windowID, space: state.spaceID, profile: profile,
            isPrivate: false, presentation: UUID(), profiles: profiles)
        guard scope.selectedSpace(in: model) != nil else { return nil }
        self.scope = scope
        self.host = host
        self.width = width
        self.context = context
        self.page = page
    }

    func admitted(_ owner: DesktopWorkspace, state: DesktopSidebarState, page: UInt64?) -> Bool {
        state.windowID == scope.window && state.spaceID == scope.space && self.page == page && current(owner)
    }

    func current(_ owner: DesktopWorkspace) -> Bool {
        let child = scope.window == owner.primaryWindowID ? nil : scope.window
        return !owner.visiting && owner.spaceAuthentication == nil
            && owner.commandRevisions(in: child)?.context == context && !owner.hasPresentedQuickView(in: child)
            && owner.spaceIsAccessible(scope.space)
    }

    func encode(
        _ body: Data, live: DesktopArchiveSearch.Live, issue: DesktopArchiveSearch.Issue? = nil,
        stamp: DesktopDownloadRows.Stamp? = nil
    ) -> Data {
        let style = host == .mac ? "mac" : "windows"
        let opening = scope.presentation
        var data = Data(
            #"{"style":"\#(style)","width":\#(width),"opening":"\#(opening.uuidString)","generation":\#(live.generation),"searching":\#(!live.text.isEmpty)"#
                .utf8)
        if issue == .queryTooLong { data.append(Data(#","issue":"queryTooLong""#.utf8)) }
        if let stamp {
            data.append(Data(#","revision":\#(stamp.revision),"lifetime":\#(stamp.lifetime)"#.utf8))
        }
        data.append(Data(#","body":"#.utf8))
        data.append(body)
        data.append(125)
        return data
    }
}

/// A single admitted opening. The host updates live facts synchronously before
/// each operation and retires the handle on loss of admission.
protocol DesktopWindowDrawer: AnyObject {
    associatedtype Proposal
    var location: DesktopWindowOpening { get }
    var retired: Bool { get }
    var editor: UUID { get }
    var live: DesktopArchiveSearch.Live { get set }
    func resolve(_ payload: String, revision: UInt64) -> Proposal?
    func retire()
    func frame(revision: UInt64) -> Data?
    func matchesFrame(_ revision: UInt64) -> Bool
    func commit(_ action: DesktopArchiveSearch.Action, revision: UInt64) -> Bool
}

extension DesktopWindowDrawer {
    var opening: UUID { location.scope.presentation }

    func admitted(_ owner: DesktopWorkspace, state: DesktopSidebarState, page: UInt64?) -> Bool {
        !retired && location.admitted(owner, state: state, page: page)
    }
}
