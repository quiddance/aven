import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private func send(_ bytes: Data) throws {
    try FileHandle.standardOutput.write(contentsOf: bytes + Data([10]))
}

private func folderPreview(_ directory: URL) throws -> Bool {
    typealias Preview = DesktopFolderPreview
    var workspace = Workspace()
    var folder = AvenFolder(name: "Work")
    folder.collapsed = true
    guard let firstURL = URL(string: "https://folder.invalid/one"),
        let secondURL = URL(string: "https://folder.invalid/two")
    else { return false }
    var first = AvenTab(url: firstURL, title: "Report", pinned: true)
    var second = AvenTab(url: secondURL, title: first.title, pinned: true)
    first.folderID = folder.id
    second.folderID = folder.id
    workspace.spaces[0].folders = [folder]
    workspace.spaces[0].tabs = [first, second]
    let file = directory.appendingPathComponent("folder.json")
    let original = try JSONEncoder().encode(workspace)
    try original.write(to: file, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: file.path)
    let revision = owner.revision
    let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
    let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
    for windows in [false, true] {
        let source = Preview.Source(
            state: state, admitted: true,
            host: windows
                ? .windows(ticket: 7, enabled: [first.id, second.id], visited: [:])
                : .macOS(store: UUID(), revision: 1))
        for submit in [false, true] {
            guard let shown = binding.present(state) else { return false }
            let preview = Preview(binding: binding, presentation: shown.token, folder: folder.id)
            guard let frame = preview.present(source) else { return false }
            try send(Data(preview.session.uuidString.utf8))
            try send(frame)
            if submit {
                for (index, query) in ["unmatched", "/two"].enumerated() {
                    let generation = UInt64(index + 1)
                    guard readLine() == "edit|\(generation)",
                        preview.edit(session: preview.session, generation: generation, query: query, current: source),
                        let filtered = preview.present(source)
                    else { return false }
                    try send(filtered)
                }
            }
            guard let reply = readLine() else { return false }
            let action = Data(reply.utf8)
            guard preview.resolve(action, current: source) == .select(space: state.spaceID, tab: second.id),
                preview.resolve(action, current: source) == nil, owner.revision == revision
            else { return false }
        }
    }
    return try Data(contentsOf: file) == original
}

private func dynamicPreview(_ directory: URL) throws -> Bool {
    typealias Preview = DesktopDynamicPreview
    var workspace = Workspace()
    guard let inbox = URL(string: "https://mail.google.com/mail/u/0/") else { return false }
    var tab = AvenTab(url: inbox, pinned: true)
    tab.essential = true
    workspace.spaces[0].tabs = [tab]
    workspace.spaces[0].selectedTabID = tab.id
    let original = try JSONEncoder().encode(workspace)
    for host in [Preview.Host.mac, .windows] {
        let file = directory.appendingPathComponent("dynamic-\(host.rawValue).json")
        try original.write(to: file, options: .withoutOverwriting)
        let owner = try DesktopWorkspace(path: file.path)
        let revision = owner.revision
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        guard let shown = binding.present(state) else { return false }
        let preview = Preview(binding: binding, presentation: shown.token, tab: tab.id)
        let source = Preview.Source(state: state, admitted: true, host: host)
        func publish() throws -> Bool {
            guard let bytes = preview.present(source, age: "1 min"),
                !String(decoding: bytes, as: UTF8.self).contains("mail.google.com")
            else { return false }
            try send(bytes)
            return true
        }
        let api = owner.integrations
        let job = try api.perform(["op": "poll"], owner: owner)
        guard let ticket = job.id("ticket") else { return false }
        try send(Data(preview.session.uuidString.utf8))
        guard try publish() else { return false }
        let rows = ["First", "Second"].map {
            ["title": "Report", "detail": $0, "url": inbox.absoluteString + "#inbox/" + $0]
        }
        let result: IntegrationData = [
            "url": job.string("url"), "title": "Inbox", "signedOut": false, "items": rows,
        ]
        _ = try api.perform(["op": "result", "ticket": ticket.uuidString, "snapshot": result], owner: owner)
        guard try publish(), let refresh = readLine(),
            preview.resolve(Data(refresh.utf8), current: source) == .refresh(tab.id)
        else { return false }
        _ = try api.perform(["op": "retry", "id": tab.id.uuidString], owner: owner)
        let retry = try api.perform(["op": "poll"], owner: owner)
        guard let next = retry.id("ticket"), try publish() else { return false }
        _ = try api.perform(["op": "result", "ticket": next.uuidString], owner: owner)
        guard try publish(), preview.resolve(Data(refresh.utf8), current: source) == nil,
            let open = readLine(),
            case .open(tab.id, workspace.spaces[0].profileID, let item) = preview.resolve(
                Data(open.utf8), current: source),
            item.url.absoluteString == rows[1]["url"], item.detail == "Second",
            preview.resolve(Data(open.utf8), current: source) == nil, owner.revision == revision,
            try Data(contentsOf: file) == original
        else { return false }
    }
    return true
}

private func exchange() throws -> Bool {
    var workspace = Workspace()
    let space = workspace.spaces[0]
    let peer = AvenProfile(name: "Other profile")
    workspace.profiles.append(peer)
    guard let activeID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"),
        let otherID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000004"),
        let activeURL = URL(string: "https://archive.invalid/active-private"),
        let otherURL = URL(string: "https://archive.invalid/other-private")
    else { return false }
    let active = ArchivedTab(
        id: activeID, tab: AvenTab(url: activeURL, title: "Report"), spaceID: space.id,
        profileID: space.profileID, closedAt: Date(timeIntervalSince1970: 1_700_000_002))
    var otherTab = AvenTab(url: otherURL, title: "Report")
    otherTab.profileID = peer.id
    let other = ArchivedTab(
        id: otherID, tab: otherTab, spaceID: space.id, profileID: peer.id,
        closedAt: Date(timeIntervalSince1970: 1_700_000_000))
    // The last insertion leads even when its timestamp is older.
    workspace.archivedTabs = [active, other]
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let file = directory.appendingPathComponent("workspace.json")
    let original = try JSONEncoder().encode(workspace)
    try original.write(to: file, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: file.path)
    let startingRevision = owner.revision
    let scope = DesktopLibraryArchive.Scope(
        window: owner.primaryWindowID, space: space.id, profile: space.profileID, isPrivate: false,
        presentation: UUID(), profiles: .allEligible)
    let query = "Report"
    let view = DesktopLibraryResults(owner: owner, scope: scope, query: query)
    let session = view.session.uuidString

    func frame(_ revision: Int, restoring: Bool) throws {
        // Validate the complete synthetic payload before sending any row to the view.
        let rows: [[String: Any]] = [other, active].map {
            [
                "id": $0.id.uuidString, "title": query, "host": "archive.invalid",
                "closedAt": $0.closedAt.timeIntervalSince1970, "enabled": true,
            ]
        }
        let expected: [String: Any] = [
            "version": 1, "session": session, "revision": revision, "restoring": restoring, "rows": rows,
        ]
        guard let bytes = view.refresh(in: scope, query: query, restoring: restoring),
            let actual = try JSONSerialization.jsonObject(with: bytes) as? NSDictionary,
            actual.isEqual(to: expected), !bytes.contains(10)
        else { throw CocoaError(.fileWriteUnknown) }
        try send(bytes)
    }

    func select(_ record: ArchivedTab, revision: Int) -> Bool {
        let expected = "1|\(session)|\(revision)|\(record.id.uuidString)\n"
        guard let line = readLine(strippingNewline: false), line.utf8.elementsEqual(expected.utf8) else {
            return false
        }
        let event = Data(line.utf8.dropLast())
        return view.resolve(event, in: scope, query: query, restoring: false)
            == .init(window: scope.window, profile: record.profileID, record: record.id)
            && view.resolve(event, in: scope, query: query, restoring: false) == nil
    }

    try send(Data(session.utf8))
    try frame(1, restoring: false)
    guard select(other, revision: 1) else { return false }
    try frame(2, restoring: true)
    try frame(3, restoring: false)
    guard select(active, revision: 3) else { return false }
    for host in [DesktopArchiveSearch.Host.mac, .windows] {
        let opening = DesktopLibraryArchive.Scope(
            window: scope.window, space: space.id, profile: space.profileID, isPrivate: false,
            presentation: UUID(), profiles: .allEligible)
        guard try search(owner, in: opening, record: other, host: host) else { return false }
    }
    guard try history(workspace, earlier: true), try history(workspace, earlier: false),
        try historySearch(workspace, earlier: true), try historySearch(workspace, earlier: false),
        try folderPreview(directory), try dynamicPreview(directory),
        owner.revision == startingRevision
    else { return false }
    return try Data(contentsOf: file) == original
}

// Use the same preset edits in each process. Neither peer sends the query to the other.
private func search(
    _ owner: DesktopWorkspace, in scope: DesktopLibraryArchive.Scope, record: ArchivedTab,
    host: DesktopArchiveSearch.Host
) throws -> Bool {
    let field = UUID()
    let search = DesktopArchiveSearch(owner: owner, scope: scope, editor: field, host: host)
    defer { search.retire() }
    try send(Data(scope.presentation.uuidString.utf8))
    var live = DesktopArchiveSearch.Live(
        scope: scope, editor: field, generation: 0, text: "", focused: true, marked: false, restoring: false)
    var sessions = Set<UUID>()
    let long = String(repeating: "é", count: 256) + "x"
    var cancellations = 0
    for (offset, text) in ["", "other-private", "no-such-row", long, ""].enumerated() {
        let generation = UInt64(offset)
        if offset > 0 {
            let clear = text.isEmpty
            let kind = clear ? "clear" : "edit"
            guard readLine() == "\(generation)|\(kind)" else { return false }
            live.focused = !clear
            if !clear {
                live.generation = generation
                live.text = text
            }
            let action = DesktopArchiveSearch.Action(editor: field, generation: generation, text: text, clear: clear)
            let accepted = search.commit(action, live: live) { pending in
                guard host == .windows, pending.editor == field, pending.scope == scope,
                    pending.generation == 1, pending.token == 71, live.restoreToken == pending.token
                else { return nil }
                cancellations += 1
                live.restoring = false
                live.restoreToken = nil
                return live
            }
            guard accepted else { return false }
            try send(Data("accepted".utf8))
            guard readLine() == "\(generation)|applied" else { return false }
            live.generation = generation
            live.text = text
        }
        let frame = search.refresh(live: live)
        let issue = host == .windows && generation == 3
        guard frame.issue == (issue ? .queryTooLong : nil) else { return false }
        guard frame.opening == scope.presentation, frame.generation == generation, frame.revision == 1,
            sessions.insert(frame.session).inserted, let bytes = frame.body,
            !bytes.contains(10), bytes.range(of: Data("private".utf8)) == nil,
            bytes.range(of: Data("no-such-row".utf8)) == nil
        else { return false }
        let header = "\(frame.opening.uuidString)|\(generation)|\(frame.session.uuidString)|\(frame.revision)"
        try send(Data((header + (issue ? "|too-long" : "|ok")).utf8))
        try send(bytes)
        if host == .windows && generation == 1 {
            guard let selection = readLine(),
                search.resolve(Data(selection.utf8), generation: generation, live: live)
                    == .init(window: scope.window, profile: record.profileID, record: record.id)
            else { return false }
            live.restoring = true
            live.restoreToken = 71
            let busy = search.refresh(live: live)
            guard busy.session == frame.session, busy.opening == frame.opening, busy.generation == generation,
                busy.issue == nil, busy.revision == 2, let body = busy.body, !body.contains(10),
                body.range(of: Data("private".utf8)) == nil
            else { return false }
            try send(body)
        }
    }
    guard let line = readLine() else { return false }
    let wire = Data(line.utf8)
    return cancellations == (host == .windows ? 1 : 0)
        && search.resolve(wire, generation: 4, live: live)
            == .init(window: scope.window, profile: record.profileID, record: record.id)
        && search.resolve(wire, generation: 4, live: live) == nil
}

private func history(_ workspace: Workspace, earlier: Bool) throws -> Bool {
    typealias History = DesktopHistoryPresentation
    let profile = workspace.spaces[0].profileID
    let scope = History.Scope(window: UUID(), profile: profile, generation: UUID())
    let owner = History(scope: scope)
    let revision = UUID()
    func lookup(_ offset: Int) -> History.Lookup {
        .init(scope: scope, query: "owner-only", offset: offset, historyRevision: revision)
    }
    let visits = (0...100).compactMap { index -> History.Visit? in
        guard
            let match = HistoryMatch(snapshot: [
                "url": "https://visits.invalid/\(index)", "title": "Visit \(index)", "visited": Double(1000 - index),
            ])
        else { return nil }
        return History.Visit(match: match, visited: "Today")
    }
    guard visits.count == 101 else { return false }
    try send(Data(owner.session.uuidString.utf8))
    let steps: [(Int, History.Page, History.Effect)] = [
        (0, .ready(lookup(0), visits), .page(100)),
        (100, .ready(lookup(100), [visits[100]]), .page(0)),
        (0, .ready(lookup(0), visits), .open(profile, visits[99].match.url)),
        (0, .failed(lookup(0)), .confirmClear(profile)),
        (0, .ready(lookup(0), []), earlier ? .earlier(profile) : .done),
        (0, .loading, .done),
    ]
    for (offset, page, expected) in steps {
        let current = History.Source(
            lookup: lookup(offset), workspace: workspace, isPrivate: false, available: true, earlier: earlier,
            page: page)
        guard let frame = owner.present(current: current, admitted: true),
            frame.range(of: Data("owner-only".utf8)) == nil, frame.range(of: Data(profile.uuidString.utf8)) == nil
        else { return false }
        try send(frame)
        guard let line = readLine() else { return false }
        let bytes = Data(line.utf8)
        guard owner.resolve(bytes, current: current, admitted: true) == expected,
            owner.resolve(bytes, current: current, admitted: true) == nil
        else { return false }
    }
    return true
}

// Peers use the same synthetic edits. Only sequence numbers cross the pipe.
private func historySearch(_ workspace: Workspace, earlier: Bool) throws -> Bool {
    typealias H = DesktopHistoryPresentation
    let scope = H.Scope(window: UUID(), profile: workspace.spaces[0].profileID, generation: UUID())
    let owner = H(scope: scope, search: true)
    guard let first = owner.lookup(historyRevision: UUID()),
        let match = HistoryMatch(snapshot: ["title": "First", "url": "https://visits.invalid/start", "visited": 123.0])
    else { return false }
    let rows = [H.Visit(match: match, visited: "Today")]
    var current = H.Source(
        lookup: first, workspace: workspace, isPrivate: false, available: true, earlier: earlier,
        page: .ready(first, rows))
    func publish() throws -> Bool {
        guard let frame = owner.present(current: current, admitted: true),
            frame.range(of: Data("missing".utf8)) == nil
        else { return false }
        try send(frame)
        return true
    }
    try send(Data(owner.session.uuidString.utf8))
    guard try publish() else { return false }
    for (index, text) in ["missing", ""].enumerated() {
        let generation = UInt64(index + 1)
        guard readLine() == "edit|\(generation)",
            let next = owner.commit(
                .init(session: owner.session, generation: generation, text: text),
                live: .init(session: owner.session, generation: generation, text: text, focused: true, marked: false),
                current: current, admitted: true),
            next.offset == 0, next.query == text
        else { return false }
        current.lookup = next
        // Even when the field returns to empty, the first empty lookup is stale.
        current.page = .ready(first, rows)
        try send(Data("accepted".utf8))
        guard try publish() else { return false }
        current.page = .ready(next, text.isEmpty ? rows : [])
        guard try publish() else { return false }
    }
    if !earlier {
        current.available = false
        guard readLine() == "edit|3",
            owner.commit(
                .init(session: owner.session, generation: 3, text: "gone"),
                live: .init(session: owner.session, generation: 3, text: "gone", focused: true, marked: false),
                current: current, admitted: true) == nil
        else { return false }
        try send(Data("denied".utf8))
        guard try publish(), try publish() else { return false }
    }
    guard let action = readLine() else { return false }
    let bytes = Data(action.utf8)
    let expected: H.Effect = earlier ? .open(scope.profile, match.url) : .done
    return owner.resolve(bytes, current: current, admitted: true) == expected
        && owner.resolve(bytes, current: current, admitted: true) == nil
}

exit((try? exchange()) == true ? 0 : 1)
