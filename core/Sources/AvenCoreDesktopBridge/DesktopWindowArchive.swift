import AvenCore
import Foundation

final class DesktopWindowArchive: DesktopWindowDrawer {
    enum Proposal: Equatable {
        case back, archived, restore(DesktopLibraryArchive.Restore)
    }

    let location: DesktopWindowOpening
    let editor = UUID()
    var live: DesktopArchiveSearch.Live
    private let search: DesktopArchiveSearch
    private(set) var retired = false
    private var generation: UInt64?
    private var rootRevision: UInt64?

    init(owner: DesktopWorkspace, location: DesktopWindowOpening) {
        self.location = location
        let scope = location.scope
        live = .init(
            scope: scope, editor: editor, generation: 0, text: "", focused: false, marked: false, restoring: false)
        search = DesktopArchiveSearch(owner: owner, scope: scope, editor: editor, host: location.host)
    }

    func retire() {
        retired = true
        live.text = ""
        search.retire()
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
        return location.encode(body, live: live, issue: frame.issue)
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
