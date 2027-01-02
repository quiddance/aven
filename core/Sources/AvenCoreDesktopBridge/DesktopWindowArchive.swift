import AvenCore
import Foundation

/// A single admitted opening. The host updates live facts from the editor before
/// each operation and retires this handle synchronously on loss of admission.
final class DesktopWindowArchive {
    enum Proposal: Equatable {
        case back, archived, restore(DesktopLibraryArchive.Restore)
    }

    let opening = UUID()
    let editor = UUID()
    var live: DesktopArchiveSearch.Live
    private let search: DesktopArchiveSearch
    private let scope: DesktopLibraryArchive.Scope
    private let host: DesktopArchiveSearch.Host
    private let width: Int
    private let context: UInt64
    private let page: UInt64
    private var retired = false
    private var generation: UInt64?
    private var rootRevision: UInt64?

    init?(
        owner: DesktopWorkspace, state: DesktopSidebarState, host: DesktopArchiveSearch.Host, width: Int, page: UInt64
    ) {
        let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
        guard (360...480).contains(width), let context = owner.commandRevisions(in: child)?.context,
            let model = owner.commandSnapshot(in: child), let index = model.spaceIndex(state.spaceID),
            let tab = model.spaces[index].selectedTabID, let profile = model.profile(forTab: tab)
        else { return nil }
        let scope = DesktopLibraryArchive.Scope(
            window: state.windowID, space: state.spaceID, profile: profile,
            isPrivate: false, presentation: opening, profiles: .allEligible)
        guard scope.selectedSpace(in: model) != nil else { return nil }
        self.scope = scope
        self.host = host
        self.width = width
        self.context = context
        self.page = page
        live = .init(
            scope: scope, editor: editor, generation: 0, text: "", focused: false, marked: false, restoring: false)
        search = DesktopArchiveSearch(owner: owner, scope: scope, editor: editor, host: host)
    }

    func retire() {
        retired = true
        live.text = ""
        search.retire()
    }

    func admitted(_ owner: DesktopWorkspace, state: DesktopSidebarState, page: UInt64?) -> Bool {
        let child = scope.window == owner.primaryWindowID ? nil : scope.window
        return !retired && !owner.visiting && owner.spaceAuthentication == nil
            && state.windowID == scope.window && state.spaceID == scope.space && self.page == page
            && owner.commandRevisions(in: child)?.context == context && !owner.hasPresentedQuickView(in: child)
            && owner.spaceIsAccessible(scope.space)
    }

    func matchesFrame(_ revision: UInt64) -> Bool {
        !retired && rootRevision == revision && generation == live.generation && search.current(live)
            && !live.restoring && live.restoreToken == nil
    }

    func frame(revision: UInt64) -> Data? {
        guard !retired, !live.restoring, live.restoreToken == nil else { return nil }
        let frame = search.refresh(live: live)
        guard let body = frame.body else { return nil }
        rootRevision = revision
        generation = frame.generation
        let style = host == .mac ? "mac" : "windows"
        var data = Data(
            #"{"style":"\#(style)","width":\#(width),"opening":"\#(opening.uuidString)","generation":\#(frame.generation),"searching":\#(!live.text.isEmpty)"#
                .utf8)
        if frame.issue == .queryTooLong { data.append(Data(#","issue":"queryTooLong""#.utf8)) }
        data.append(Data(#","body":"#.utf8))
        data.append(body)
        data.append(125)
        return data
    }

    func commit(_ action: DesktopArchiveSearch.Action, revision: UInt64) -> Bool {
        guard !retired, rootRevision == revision, action.generation > search.generation else { return false }
        generation = nil
        guard !live.restoring, live.restoreToken == nil, search.commit(action, live: live) else {
            retire()
            return false
        }
        return true
    }

    func resolve(_ payload: String, revision: UInt64) -> Proposal? {
        guard rootRevision == revision, let generation else { return nil }
        let prefix = "1|\(opening.uuidString)|\(generation)|"
        guard payload.hasPrefix(prefix) else { return nil }
        guard matchesFrame(revision) else { retire(); return nil }
        self.generation = nil
        rootRevision = nil
        let action = payload.dropFirst(prefix.count)
        if action == "back" {
            retire()
            return .back
        }
        if action == "archived" { return .archived }
        guard action.hasPrefix("restore|") else { return nil }
        return search.resolve(Data(action.dropFirst("restore|".count).utf8), generation: generation, live: live)
            .map(Proposal.restore)
    }
}
