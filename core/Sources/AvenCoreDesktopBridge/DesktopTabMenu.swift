import AvenCore
import Foundation

/// One ordinary sidebar row menu. Create a new owner and issue a fresh sidebar presentation
/// (scope.generation) for every opening, including another menu on the same tab.
final class DesktopTabMenu: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }

    typealias Scope = DesktopSpaceAccess.Scope

    /// Host-only proof for this addressed row. Supply nil if the store cannot export the link.
    /// Resample after dismissal. Change generation on page replacement or navigation, including
    /// same-address loads. Windows must pass CanUseManagerPage, Mac must own an unlocked page.
    struct CopyLink: Equatable, CustomStringConvertible, CustomReflectable {
        let tab: UUID
        let address: URL
        let generation: UInt64

        // Bind exact address bytes even when a URL comparison could normalize them.
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.tab == rhs.tab && lhs.generation == rhs.generation
                && lhs.address.absoluteString.utf8.elementsEqual(rhs.address.absoluteString.utf8)
        }

        var description: String { "CopyLink(redacted)" }
        var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// Windows binds icon and mute together on a current Spaces Manager row. Rename
    /// needs its own prepared inline token, validated again after menu dismissal.
    /// Zero means unavailable. Neither ticket crosses the presentation boundary.
    struct Editing: Equatable {
        let actions, rename: UInt64
    }

    enum Host: Equatable {
        case macOS(
            showWindow: Bool, split: Bool = false, pin: Bool = false, folders: Bool = false, copyLink: CopyLink? = nil,
            editing: Bool = false)
        // A nonzero row ticket implies the Duplicate binding exists. The detach callback
        // may be absent (nil), present but unavailable (zero), or issue a live ticket.
        // Split needs a current, nonzero host query ticket as well as Core eligibility.
        // Pin is a prepared metadata ticket for the selected or metadata-backed row.
        // Supply nil when the host binds the richer placement menu instead.
        case windows(
            row: UInt64, duplicate: Bool, window: UInt64?, split: UInt64? = nil, pin: UInt64? = nil,
            placement: Placement? = nil, copyLink: CopyLink? = nil, editing: Editing? = nil)
    }

    /// Admission covers the mounted, visible button and current presentation, including
    /// window ownership, single-row menu eligibility and competing UI. Resample native availability after dismissal.
    struct Source {
        var workspace: DesktopSpaceAccess.Source
        var host: Host
    }

    enum Effect: Equatable, CustomStringConvertible, CustomReflectable {
        case icon(space: UUID, tab: UUID)
        case rename(space: UUID, tab: UUID)
        case mute(space: UUID, tab: UUID, muted: Bool)
        case copy(space: UUID, tab: UUID, text: String, confirmation: String?)
        case folder(space: UUID, tab: UUID, folder: UUID)
        case essential(space: UUID, tab: UUID)
        case pin(space: UUID, tab: UUID)
        case split(space: UUID, tab: UUID)
        case duplicate(space: UUID, tab: UUID)
        case window(space: UUID, tab: UUID)
        case website(DesktopWebsiteProfileMenu.Effect)
        case move(DesktopMoveMenu.Effect)

        var description: String { "DesktopTabMenu.Effect(redacted)" }
        var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    private struct CopyOffer: Equatable, Encodable {
        let style: String
        let enabled: Bool

        var labels: [String] {
            style == "mac"
                ? [BrowserCommand.copyURL.title(on: .macOS), BrowserCommand.copyExactURL.title] : ["Copy Link"]
        }
    }

    private struct EditOffer: Equatable, Encodable {
        let style: String
        let icon, rename: Bool
        let muted, placement: Bool?

        var labels: [String] {
            var labels: [String] = []
            if icon { labels.append("Change Icon…") }
            if rename { labels.append("Rename…") }
            if let muted { labels.append(muted ? "Unmute" : "Mute") }
            return labels
        }
    }

    private enum Window: String, Encodable { case hidden, disabled, enabled }

    private struct Frame: Equatable, Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let window, space, presentation, tab: UUID
        let copyLink: CopyOffer?
        let editing: EditOffer?
        let splitView: String?
        let pin: String?
        let essentials: Bool?
        let folders: FolderFrame?
        let duplicate: Bool
        let newWindow: Window
        var websiteProfile: DesktopCheckedMenu.ProfileFrame?
        var moveTo: DesktopMoveMenu.Frame?
    }

    private struct Split: Equatable {
        let group: AvenSplit?
        let visible: [AvenTab]

        init?(_ space: AvenSpace, snapshot: DesktopSpaceAccess.Snapshot, owner: DesktopWorkspace?) {
            group = space.activeSplit
            let ids = space.visibleTabIDs
            guard ids.count <= SplitLayout.limit, Set(ids).count == ids.count else { return nil }
            var panes: [AvenTab] = []
            for id in ids {
                guard let pane = space.tabs.first(where: { $0.id == id }),
                    snapshot.workspace.spaces.lazy.flatMap(\.tabs).filter({ $0.id == id }).prefix(2).count == 1,
                    let profile = snapshot.workspace.profile(forTab: id),
                    snapshot.workspace.canUseProfile(profile, inSpace: space.id),
                    snapshot.macGrants?.contains(profile) ?? (owner?.profileIsAccessible(profile) == true)
                else { return nil }
                panes.append(pane)
            }
            visible = panes
        }
    }

    private struct Opening: Equatable {
        let evidence: DesktopSpaceAccess.Evidence
        let grants: Set<UUID>?
        let host: Host
        let row: AvenTab
        let navigation: TabNavigation?
        let nextMuted: Bool?
        let index: Int
        let selected: UUID?
        let profile, copyProfile: UUID
        let split: Split?
        let folders: [Folder]
        let frame: Frame
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private let tab: UUID
    private let access: DesktopSpaceAccess
    private weak var owner: DesktopWorkspace?
    private var active: Opening?
    private enum Edit { case rename, icon }
    private var handoff: (Edit, Opening)?
    private var website: DesktopWebsiteProfileMenu?
    private var move: DesktopMoveMenu?
    private var retired = false

    init(scope: Scope, macSource: UUID, tab: UUID) {
        self.scope = scope
        self.tab = tab
        access = .init(macSource: macSource)
    }

    init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        self.scope = scope
        self.tab = tab
        self.owner = owner
        access = .init(owner: owner)
    }

    func retire() {
        handoff = nil
        closeMenu()
    }

    private func closeMenu() {
        website?.retire()
        website = nil
        move?.retire()
        move = nil
        active = nil
        retired = true
    }

    private func addressed(_ source: Source) -> (DesktopSpaceAccess.Snapshot, AvenSpace, AvenTab, UUID, Int)? {
        guard Set([session, scope.window, scope.space, scope.generation, tab]).count == 5,
            let (snapshot, space, row, profile) = access.regularTab(
                tab, source: source.workspace, scope: scope, session: session),
            snapshot.workspace.selectedSpaceID == scope.space, !row.pinned, row.folderID == nil,
            row.canMoveDesktopTab, isDesktopPage(row.url), space.split(containing: tab) == nil,
            let index = space.sidebarTabRows.firstIndex(where: { $0.id == tab })
        else { return nil }

        return (snapshot, space, row, profile, index)
    }

    private func read(_ source: Source) -> Opening? {
        guard let (snapshot, space, row, profile, index) = addressed(source) else { return nil }
        let duplicate: Bool
        let window: Window
        let copyProfile: UUID
        var split: Split?
        let link: CopyLink?
        var editing: EditOffer?
        let destinations: Destinations
        switch (snapshot.evidence, source.host) {
        case (.macOS, .macOS(let showWindow, let offered, let canPin, let folders, let copyLink, let edit)):
            link = copyLink
            // Run the store's duplicate policy on a value copy only. No selection change.
            var scratch = snapshot.workspace
            let website = scratch.websiteProfile(for: row.url, isPrivate: false)
            guard let copy = scratch.duplicateTab(tab, websiteProfile: website),
                let effective = scratch.profile(forTab: copy),
                scratch.canUseProfile(effective, inSpace: space.id), snapshot.macGrants?.contains(effective) == true
            else { return nil }
            if offered {
                guard let panes = Split(space, snapshot: snapshot, owner: nil) else { return nil }
                split = panes
            }
            guard
                let choices = Destinations(
                    space: space, tab: tab, workspace: snapshot.workspace, pin: canPin, folders: folders)
            else { return nil }
            destinations = choices
            if edit {
                editing = EditOffer(style: "mac", icon: true, rename: true, muted: row.muted == true, placement: nil)
            }
            copyProfile = effective
            duplicate = true
            window = showWindow ? .enabled : .hidden
        case (
            .windows,
            .windows(
                let ticket, let available, let detach, let splitTicket, let pinTicket, let placement, let copyLink,
                let edit)
        ):
            link = copyLink
            guard ticket != 0, let owner else { return nil }
            let child = scope.window == owner.primaryWindowID ? nil : scope.window
            guard
                let prepared = try? owner.duplicateTab(
                    in: child, expectedSpace: space.id, tab: tab, expectedURL: nil, expectedProfile: nil, commit: false),
                prepared.value == row.url.absoluteString, owner.profileIsAccessible(prepared.profile),
                snapshot.workspace.canUseProfile(prepared.profile, inSpace: space.id)
            else { return nil }
            if let splitTicket, splitTicket != 0 {
                var revision: UInt64 = 0
                var rows: UInt64 = 0
                do {
                    _ = try owner.splitRegularWindow(
                        in: child, expectedSpace: space.id, selected: space.selectedTabID, target: tab,
                        operation: .open,
                        layout: "", workspaceRevision: &revision, rowsRevision: &rows, commit: false)
                    split = Split(space, snapshot: snapshot, owner: owner)
                } catch {
                    // SplitBoard omits a command whose opening query fails.
                    split = nil
                }
            }
            guard
                let choices = Destinations(
                    space: space, tab: tab, owner: owner, child: child, profile: profile,
                    standalone: pinTicket, placement: placement)
            else { return nil }
            destinations = choices
            if let edit, edit.actions != 0 || edit.rename != 0 {
                editing = EditOffer(
                    style: "windows", icon: edit.actions != 0, rename: edit.rename != 0,
                    muted: edit.actions != 0 ? row.muted == true : nil,
                    placement: edit.rename != 0 && choices.pin && placement != nil ? true : nil)
            }
            copyProfile = prepared.profile
            duplicate = available
            window = detach.map { $0 == 0 ? .disabled : .enabled } ?? .hidden
        default: return nil
        }
        if let link {
            guard link.tab == tab, link.generation != 0,
                link.address.absoluteString.utf8.elementsEqual(row.url.absoluteString.utf8)
            else { return nil }
        }
        var nextMuted: Bool?
        if let muted = editing?.muted {
            var preview = snapshot.workspace
            guard let next = preview.toggleMute(tab), next != muted else { return nil }
            nextMuted = next
        }
        let frame = Frame(
            session: session, revision: 1, window: scope.window, space: space.id,
            presentation: scope.generation, tab: tab,
            copyLink: link.map { _ in CopyOffer(style: snapshot.evidence.style, enabled: row.canCopyPageLink) },
            editing: editing, splitView: split == nil ? nil : snapshot.evidence.style,
            pin: destinations.pin ? snapshot.evidence.style : nil, essentials: destinations.essential ? true : nil,
            folders: destinations.folders.isEmpty
                ? nil
                : FolderFrame(
                    style: snapshot.evidence.style, labels: destinations.folders.map(\.label)),
            duplicate: duplicate, newWindow: window)
        return Opening(
            evidence: snapshot.evidence, grants: snapshot.macGrants, host: source.host,
            row: row, navigation: link == nil && editing == nil ? nil : snapshot.workspace.tabNavigation?[tab],
            nextMuted: nextMuted, index: index,
            selected: space.selectedTabID, profile: profile, copyProfile: copyProfile,
            split: split, folders: destinations.folders, frame: frame)
    }

    func present(_ source: Source, includeMove: Bool = false, includeWebsite: Bool = false) -> Data? {
        guard !retired, active == nil, let opening = read(source) else {
            retire()
            return nil
        }
        var frame = opening.frame
        var labels = ["Duplicate"]
        if frame.newWindow != .hidden { labels.append("Show in New Window") }
        if frame.splitView != nil { labels.append("Open in Split View") }
        if frame.pin != nil { labels.append("Pin") }
        if frame.essentials == true { labels.append("Add to Essentials") }
        if let folders = frame.folders { labels += ["Move to Folder"] + folders.labels }
        if let copy = frame.copyLink { labels += copy.labels }
        if let editing = frame.editing { labels += editing.labels }
        let dividers = [frame.pin, frame.copyLink?.style, frame.editing?.style].filter { $0 == "mac" }.count
        if includeWebsite, DesktopWebsiteProfileMenu.offered(for: opening.row, on: opening.evidence) {
            let child = DesktopWebsiteProfileMenu(scope: scope, access: access, tab: tab)
            website = child
            guard child.session != session, child.session != scope.generation,
                let nested = child.nestedFrame(source.workspace), nested.enabled
            else {
                retire()
                return nil
            }
            frame.websiteProfile = nested
            labels += ["Website Profile", DesktopCheckedMenu.noWebsiteRule] + nested.profiles
        }
        if includeMove {
            let child: DesktopMoveMenu
            switch source.workspace.availability {
            case .macOS(let store, _, _, _, _):
                child = DesktopMoveMenu(scope: scope, macSource: store, tab: tab)
            case .windows:
                guard let owner else {
                    retire()
                    return nil
                }
                child = DesktopMoveMenu(scope: scope, owner: owner, tab: tab)
            }
            guard child.session != session, child.session != scope.generation, child.session != website?.session,
                let nested = child.presentation(
                    source.workspace, enclosing: labels + ["Move to"], enclosingSeparators: dividers)
            else {
                retire()
                return nil
            }
            move = child
            frame.moveTo = nested.frame
        } else if !DesktopCheckedMenu.fits(labels, fixed: nil, separator: false, enclosingSeparators: dividers) {
            retire()
            return nil
        }
        let limit = move != nil || website != nil || frame.folders != nil ? 128 * 1024 : 4096
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= limit
        else {
            retire()
            return nil
        }
        revision = opening.frame.revision
        active = opening
        return bytes
    }

    func isCurrent(_ source: Source) -> Bool {
        validate(source, resolving: nil)
    }

    private func matches(_ row: AvenTab, original: AvenTab) -> Bool {
        row == original && row.displayTitle.utf8.elementsEqual(original.displayTitle.utf8)
            && row.icon.map { Data($0.utf8) } == original.icon.map { Data($0.utf8) }
    }

    // The addressed submenu performs its own authoritative read during resolve.
    private func validate(_ source: Source, resolving child: UUID?) -> Bool {
        guard !retired else { return false }
        guard let active, let current = read(source), current == active,
            matches(current.row, original: active.row),
            child == website?.session || website?.isCurrent(source.workspace) != false,
            child == move?.session || move?.isCurrent(source.workspace) != false
        else {
            retire()
            return false
        }
        return true
    }

    struct EditTarget {
        let space, tab: UUID
        let style: String
        let icon: String?
        fileprivate let title: String
        fileprivate let read: (Source) -> Workspace?

        func workspace(_ current: Source) -> Workspace? { read(current) }
    }

    /// Consume the same row presentation exactly once. Throughout editing, admission
    /// requires the original active window, page/document (including same-URL loads),
    /// mounted row and, on Windows, current row and action tickets.
    /// Sample binding.isCurrent(state, presentation: scope.generation) each time,
    /// including before presenting the field. Equal row contents alone never suffice.
    private func take(_ edit: Edit, current: Source) -> EditTarget? {
        guard let (requested, original) = handoff, requested == edit else { return nil }
        handoff = nil
        let target = EditTarget(
            space: scope.space, tab: tab, style: original.evidence.style, icon: original.row.icon,
            title: original.row.displayTitle
        ) { [self] source in
            // Recheck the addressed row without preparing sibling commands on every edit.
            guard source.host == original.host,
                let (snapshot, space, row, profile, index) = addressed(source),
                snapshot.evidence == original.evidence, snapshot.macGrants == original.grants,
                index == original.index, space.selectedTabID == original.selected, profile == original.profile,
                matches(row, original: original.row),
                snapshot.workspace.tabNavigation?[tab] == original.navigation
            else { return nil }
            return snapshot.workspace
        }
        return target.workspace(current) != nil ? target : nil
    }

    func takeRename(_ current: Source) -> DesktopTabRename? {
        guard let target = take(.rename, current: current) else { return nil }
        return DesktopTabRename(scope: scope, tab: tab, style: target.style, title: target.title, read: target.read)
    }

    func takeIcon(_ current: Source) -> DesktopTabIcon? {
        take(.icon, current: current).map(DesktopTabIcon.init)
    }

    /// A proposal never transfers native ticket ownership or executes a command.
    func resolve(_ bytes: Data, current: Source) -> Effect? {
        let prefix = "1|\(session.uuidString)|\(revision)|"
        if let website, bytes.starts(with: "1|\(website.session.uuidString)|".utf8) {
            guard validate(current, resolving: website.session) else { return nil }
            let effect = website.resolve(bytes, current: current.workspace)
            if !website.isActive { retire() }
            return effect.map(Effect.website)
        }
        if let move, bytes.starts(with: "1|\(move.session.uuidString)|".utf8) {
            guard validate(current, resolving: move.session) else { return nil }
            // Resolve rechecks the destinations. Even a Mac choice declined by the
            // store (including the current Space) consumes the whole opening.
            let effect = move.resolve(bytes, current: current.workspace)
            if move.retired { retire() }
            return effect.map(Effect.move)
        }
        guard isCurrent(current), let active else { return nil }
        if let editing = active.frame.editing {
            if editing.icon && bytes.elementsEqual((prefix + "icon").utf8) {
                handoff = (.icon, active)
                closeMenu()
                return .icon(space: scope.space, tab: tab)
            }
            if editing.rename && bytes.elementsEqual((prefix + "rename").utf8) {
                handoff = (.rename, active)
                closeMenu()
                return .rename(space: scope.space, tab: tab)
            }
            if let next = active.nextMuted, bytes.elementsEqual((prefix + (next ? "mute" : "unmute")).utf8) {
                retire()
                return .mute(space: scope.space, tab: tab, muted: next)
            }
        }
        if let offer = active.frame.copyLink, offer.enabled {
            let exact = offer.style == "mac" && bytes.elementsEqual((prefix + "exact").utf8)
            if exact || bytes.elementsEqual((prefix + "copy").utf8) {
                retire()
                let row = active.row
                if offer.style == "windows" {
                    return .copy(space: scope.space, tab: tab, text: row.url.absoluteString, confirmation: nil)
                }
                let command: BrowserCommand = exact ? .copyExactURL : .copyURL
                guard let link = command.pageLink(row.url, title: row.displayTitle) else { return nil }
                return .copy(space: scope.space, tab: tab, text: link.text, confirmation: link.confirmation)
            }
        }
        if let index = DesktopCheckedMenu.index(bytes, prefix: prefix + "folder|"),
            active.folders.indices.contains(index)
        {
            retire()
            return .folder(space: scope.space, tab: tab, folder: active.folders[index].id)
        }
        if active.frame.essentials == true && bytes.elementsEqual((prefix + "essential").utf8) {
            retire()
            return .essential(space: scope.space, tab: tab)
        }
        if active.frame.pin != nil && bytes.elementsEqual((prefix + "pin").utf8) {
            retire()
            return .pin(space: scope.space, tab: tab)
        }
        if let split = active.split, bytes.elementsEqual((prefix + "split").utf8) {
            retire()
            // Mac keeps the command visible even when a fifth pane would be declined.
            return split.visible.count < SplitLayout.limit ? .split(space: scope.space, tab: tab) : nil
        }
        if active.frame.duplicate && bytes.elementsEqual((prefix + "duplicate").utf8) {
            retire()
            return .duplicate(space: scope.space, tab: tab)
        }
        if active.frame.newWindow == .enabled && bytes.elementsEqual((prefix + "window").utf8) {
            retire()
            return .window(space: scope.space, tab: tab)
        }
        return nil
    }
}

/// One inactive inline field. Only the host sees committed text. Marked input
/// stays local, and composing focus loss without a final commit must cancel.
final class DesktopTabRename: CustomStringConvertible, CustomReflectable {
    typealias Source = DesktopTabMenu.Source

    enum Effect: Equatable, CustomStringConvertible, CustomReflectable {
        case cancel
        case save(space: UUID, tab: UUID, name: String)

        var description: String { "DesktopTabRename.Effect(redacted)" }
        var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    private struct Frame: Encodable {
        let version = 1
        let window, space, presentation, tab, session: UUID
        let revision: UInt64
        let style, title, draft: String
        let failed: Bool
    }

    private enum Phase { case initial, editing, submitted, retired }
    private var phase = Phase.initial
    private var read: ((Source) -> Workspace?)?
    private let scope: DesktopTabMenu.Scope
    private let tab: UUID
    private let style: String
    private var title, draft: String
    private var retry: Data?
    let session = UUID()
    private(set) var revision: UInt64 = 0

    var description: String { "DesktopTabRename(redacted)" }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    fileprivate init(
        scope: DesktopTabMenu.Scope, tab: UUID, style: String, title: String, read: @escaping (Source) -> Workspace?
    ) {
        self.scope = scope
        self.tab = tab
        self.style = style
        self.title = title
        draft = title
        self.read = read
    }

    func retire() {
        phase = .retired
        read = nil
        retry = nil
        title = ""
        draft = ""
    }

    private func workspace(_ current: Source) -> Workspace? {
        guard let model = read?(current) else {
            retire()
            return nil
        }
        return model
    }

    func isCurrent(_ current: Source) -> Bool { workspace(current) != nil }

    private func accepts(_ value: String) -> Bool {
        value.utf8.count <= 16384 && !value.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    func present(_ current: Source) -> Data? {
        guard phase == .initial else { return nil }
        guard isCurrent(current), accepts(title), !BrowserEditorInput.name(title).isEmpty,
            let data = frame(failed: false)
        else {
            retire()
            return nil
        }
        revision = 1
        phase = .editing
        return data
    }

    private func frame(failed: Bool) -> Data? {
        guard revision < UInt64.max else { return nil }
        let frame = Frame(
            window: scope.window, space: scope.space, presentation: scope.generation, tab: tab, session: session,
            revision: revision + 1, style: style, title: title, draft: draft, failed: failed)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 65536 else { return nil }
        return bytes
    }

    func edit(session: UUID, revision: UInt64, draft: String, current: Source) -> Bool {
        guard phase == .editing, session == self.session, revision == self.revision else { return false }
        guard isCurrent(current), accepts(draft) else {
            retire()
            return false
        }
        self.draft = draft
        return true
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard phase == .editing else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        let cancel = bytes.elementsEqual((prefix + "cancel").utf8)
        guard cancel || bytes.elementsEqual((prefix + "submit").utf8) || bytes.elementsEqual((prefix + "blur").utf8),
            var preview = workspace(current)
        else { return nil }
        guard !cancel, preview.renameTab(tab, name: draft) else {
            retire()
            return .cancel
        }
        let name = BrowserEditorInput.name(draft)
        if style == "windows" {
            // Check the exact escaped retry payload before proposing a write.
            guard let bytes = frame(failed: true) else {
                retire()
                return nil
            }
            retry = bytes
            phase = .submitted
        } else {
            retire()
        }
        return .save(space: scope.space, tab: tab, name: name)
    }

    var canRetry: Bool { phase == .submitted }
    var retired: Bool { phase == .retired }

    /// Windows alone can keep a failed draft open. Retire on success or dismissal.
    func failedSave(revision: UInt64, current: Source) -> Data? {
        guard phase == .submitted, revision == self.revision else { return nil }
        guard isCurrent(current), let bytes = retry else { return nil }
        retry = nil
        self.revision += 1
        phase = .editing
        return bytes
    }
}
