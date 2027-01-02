import AvenCore
import Foundation

protocol DesktopSidebarPreview: AnyObject {
    var presentation: UUID { get }
    var revision: UInt64 { get }
    func retire()
}

extension DesktopFolderPreview: DesktopSidebarPreview {}

/// One binding per mounted regular window. The host delivers presentations and resolves clicks synchronously.
final class DesktopSidebarBinding {
    enum Target: Equatable {
        case workspace(Action, UUID)
        case command(BrowserCommand)
    }

    struct Presentation {
        let token: UUID
        let bytes: Data
    }

    private struct Stamp {
        let token: UUID
        let state: DesktopSidebarState
        let access: UInt64
        let workspace: UInt64
        let rows: UInt64
        let context: UInt64
        var newTabRevision: UInt64 = 0
        var countRevision: UInt64 = 0
        var iconRevisions: [UUID: UInt64] = [:]
        var rowIcons = DesktopRowIconBudget()
        var sidebarHost: DesktopDynamicPreview.Host?
        let headingActive: Bool
        // Nil seals the presentation after sibling interaction, even after preview dismissal.
        var closes: [UUID: DesktopSidebarClose]? = [:]
        var folderMenuIssued = false
        var folderMenu: DesktopFolderMenu?
        var clearIssued = false
        var clear: DesktopSidebarClear?
    }

    private weak var owner: DesktopWorkspace?
    private let window: UUID
    private var current: Stamp?
    private weak var preview: (any DesktopSidebarPreview)?

    /// A sibling header replaces the old preview even if the sidebar rows did not change.
    func folderContent(_ candidate: DesktopFolderPreview, source: DesktopFolderPreview.Source) -> DesktopFolderPreview
        .Content?
    {
        previewContent(candidate, state: source.state) { candidate.content(owner: $0, source: source) }
    }

    func previewContent<T>(
        _ candidate: any DesktopSidebarPreview, state: DesktopSidebarState,
        read: (DesktopWorkspace) -> T?
    ) -> T? {
        guard let owner, isCurrent(state, presentation: candidate.presentation),
            candidate.revision == 0 || candidate === preview,
            let content = read(owner)
        else { return nil }
        if preview !== candidate {
            preview?.retire()
            current?.closes = nil
            retireFolderMenu()
            current?.clearIssued = true
            current?.clear = nil
            preview = candidate
        }
        return content
    }

    init(owner: DesktopWorkspace, window: UUID) {
        self.owner = owner
        self.window = window
    }

    func retire() {
        preview?.retire()
        preview = nil
        current = nil
    }

    /// Only opt in for a regular Space heading mounted with this presentation.
    func present(_ state: DesktopSidebarState, headingActive: Bool = false) -> Presentation? {
        retire()
        guard let owner, let bytes = owner.sidebarTransfer(in: window, state: state),
            let revisions = owner.commandRevisions(in: window == owner.primaryWindowID ? nil : window)
        else { return nil }
        let token = UUID()
        current = Stamp(
            token: token, state: state, access: owner.protectedAccessRevision,
            workspace: owner.revision, rows: revisions.rows, context: revisions.context, headingActive: headingActive)
        return Presentation(token: token, bytes: bytes)
    }

    /// Resolve the regular Mac shortcuts from the exact settings stamped below
    /// on the owner loop. Advance revision when the keyboard layout changes.
    struct MacNewTabShortcut {
        fileprivate let presentation: UUID
        fileprivate let revision: UInt64
        fileprivate let overrides: [String: ShortcutOverride]?
        fileprivate let label: String

        init?(
            presentation: UUID, revision: UInt64, workspace: Workspace,
            legacyPosition: (String) -> String?, available: (BrowserCommand) -> Bool,
            display: (ShortcutBinding) -> String
        ) {
            self.presentation = presentation
            self.revision = revision
            overrides = workspace.shortcutOverrides(for: .macOS)
            let controller = ShortcutController(
                platform: .macOS, scope: .regular,
                overrides: ShortcutController.resolvingLegacyKeys(in: overrides, position: legacyPosition),
                available: available)
            if let first = controller.bindings[.newTab]?.first {
                label = display(first)
                guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            } else {
                label = ""
            }
        }
    }

    private struct NewTabFrame: Encodable {
        let version = 1
        let window, space, presentation: UUID
        let revision: UInt64
        let style, help, accelerator: String
    }

    func newTabHelp(
        _ input: DesktopDynamicPreview.Source, presentation: UUID, revision: UInt64,
        mac: MacNewTabShortcut? = nil
    ) -> Data? {
        guard let stamp = current, stamp.token == presentation, revision > stamp.newTabRevision,
            stamp.sidebarHost == nil || stamp.sidebarHost == input.host
        else { return nil }
        current?.newTabRevision = revision
        current?.sidebarHost = input.host
        guard input.admitted, isCurrent(input.state), let owner, !owner.visiting else { return nil }
        let child = window == owner.primaryWindowID ? nil : window
        guard owner.commandRevisions(in: child)?.context == stamp.context,
            let sidebar = owner.sidebarSnapshot(in: window, state: input.state),
            sidebar.rows.contains(where: {
                if case .newTab = $0.content { return true }
                return false
            }),
            let workspace = owner.commandSnapshot(in: child)
        else { return nil }
        let label: String
        switch (input.host, mac) {
        case (.mac, let observation?):
            guard observation.presentation == presentation, observation.revision == revision,
                observation.overrides == workspace.shortcutOverrides(for: .macOS)
            else { return nil }
            label = observation.label
        case (.windows, nil):
            let bindings = desktopWindowsShortcuts(workspace.shortcutOverrides(for: .windows), scope: .regular)
            label = bindings[.newTab]?.first.map(desktopWindowsHintDisplay) ?? ""
        default: return nil
        }
        let help = label.isEmpty ? "New Tab" : "New Tab (" + label + ")"
        guard help.utf8.count <= 4096,
            !help.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        let frame = NewTabFrame(
            window: window, space: sidebar.spaceID, presentation: presentation, revision: revision,
            style: input.host.rawValue, help: help, accelerator: input.host == .windows ? label : "")
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 32768 else { return nil }
        return bytes
    }

    /// Issue a full replacement without refreshing, re-presenting rows or
    /// dismissing the current preview. A denied current update clears counts.
    func essentialCounts(_ input: DesktopDynamicPreview.Source, presentation: UUID, revision: UInt64) -> Data? {
        guard let stamp = current, stamp.token == presentation, revision > stamp.countRevision,
            stamp.sidebarHost == nil || stamp.sidebarHost == input.host
        else { return nil }
        current?.countRevision = revision
        current?.sidebarHost = input.host
        guard input.admitted, isCurrent(input.state), let owner,
            let projection = DesktopEssentialScope(owner, state: input.state), projection.context == stamp.context
        else { return nil }
        return projection.counts(window: window, presentation: presentation, revision: revision, host: input.host)
    }

    /// Distinguish stale requests from a failed current delivery without retaining image data.
    func iconRevision(_ tab: UUID, role: DesktopSidebarIcon.Role?) -> UInt64 {
        if role == nil { return current?.iconRevisions[tab] ?? 0 }
        return current?.rowIcons.revision(tab) ?? 0
    }

    func acceptsArtwork(_ state: DesktopSidebarState, presentation: UUID) -> Bool {
        guard isCurrent(state, presentation: presentation), let owner, !owner.visiting,
            owner.spaceAuthentication == nil
        else { return false }
        let child = window == owner.primaryWindowID ? nil : window
        return owner.commandRevisions(in: child)?.context == current?.context
    }

    enum IconDelivery {
        case icon(DesktopSidebarIcon)
        case capacity

        var value: DesktopSidebarIcon? {
            guard case .icon(let icon) = self else { return nil }
            return icon
        }
    }

    func issueIcon(
        _ input: DesktopDynamicPreview.Source, presentation: UUID, tab: UUID,
        profile: UUID, revision: UInt64, role: DesktopSidebarIcon.Role?
    ) -> IconDelivery? {
        iconDelivery(
            input, presentation: presentation, tab: tab, profile: profile, revision: revision, role: role, phase: .issue
        )
    }

    /// The owner supplies the profile of this tile, independent of the Space
    /// profile used for service previews. Counts and images advance separately.
    func essentialIcon(
        _ input: DesktopDynamicPreview.Source, presentation: UUID, tab: UUID,
        profile: UUID, revision: UInt64
    ) -> DesktopSidebarIcon? {
        issueIcon(
            input, presentation: presentation, tab: tab, profile: profile, revision: revision, role: nil)?.value
    }

    func rowIcon(
        _ input: DesktopDynamicPreview.Source, presentation: UUID, tab: UUID,
        profile: UUID, revision: UInt64, role: DesktopSidebarIcon.Role
    ) -> DesktopSidebarIcon? {
        issueIcon(
            input, presentation: presentation, tab: tab, profile: profile, revision: revision, role: role)?.value
    }

    #if os(macOS)
        /// The caller supplies fresh observations on the same owner loop after
        /// decoding. Never issue a new revision to complete an older request.
        @MainActor
        func macSidebarIcon(
            presentation: UUID, tab: UUID, profile: UUID, revision: UInt64,
            role: DesktopSidebarIcon.Role? = nil, currentSource: () -> DesktopDynamicPreview.Source?
        ) async -> DesktopSidebarIcon? {
            let delivery = await macIconDelivery(
                presentation: presentation, tab: tab, profile: profile, revision: revision,
                role: role, currentSource: currentSource)
            return delivery?.value
        }

        @MainActor
        func macIconDelivery(
            presentation: UUID, tab: UUID, profile: UUID, revision: UInt64,
            role: DesktopSidebarIcon.Role?, currentSource: () -> DesktopDynamicPreview.Source?
        ) async -> IconDelivery? {
            let replacing = iconRevision(tab, role: role) > 0
            guard !Task.isCancelled, let initial = currentSource(), !Task.isCancelled, initial.host == .mac,
                let issued = issueIcon(
                    initial, presentation: presentation, tab: tab, profile: profile, revision: revision, role: role)
            else { return nil }
            guard let icon = issued.value, !icon.image.isEmpty else { return issued }
            var delivery: IconDelivery?
            defer {
                // Release the provisional bytes, preserving the revision tombstone.
                // A newer presentation or grant owns its reservation independently.
                if delivery == nil, role != nil, current?.token == presentation {
                    _ = current?.rowIcons.reserve(tab, revision: revision, bytes: 0)
                }
            }
            let converted = await DesktopMacFavicon.prepare(icon.image)
            guard !Task.isCancelled, let fresh = currentSource(), !Task.isCancelled, fresh.host == .mac
            else { return nil }
            delivery = iconDelivery(
                fresh, presentation: presentation, tab: tab, profile: profile, revision: revision,
                role: role, phase: .complete(original: icon.image, converted: converted, replacing: replacing))
            return delivery
        }
    #endif

    private enum IconPhase {
        case issue
        case complete(original: Data, converted: Data?, replacing: Bool)
    }

    private func iconDelivery(
        _ input: DesktopDynamicPreview.Source, presentation: UUID, tab: UUID,
        profile: UUID, revision: UInt64, role: DesktopSidebarIcon.Role?, phase: IconPhase
    ) -> IconDelivery? {
        guard let stamp = current, stamp.token == presentation,
            stamp.sidebarHost == nil || stamp.sidebarHost == input.host,
            isCurrent(input.state), let owner,
            let projection = DesktopEssentialScope(owner, state: input.state), projection.context == stamp.context,
            projection.contains(tab, role: role), var page = projection.space.tabs.first(where: { $0.id == tab })
        else { return nil }
        let replacing: Bool
        let hasRoom = role == nil || stamp.rowIcons.hasRoom(for: tab)
        switch phase {
        case .issue:
            replacing = stamp.rowIcons.revision(tab) > 0
            if role == nil {
                guard revision > (stamp.iconRevisions[tab] ?? 0) else { return nil }
                current?.iconRevisions[tab] = revision
            } else if hasRoom {
                guard current?.rowIcons.issue(tab, revision: revision) == true else { return nil }
            }
            current?.sidebarHost = input.host
        case .complete(let original, let converted, let replacement):
            replacing = replacement
            guard role != nil || stamp.iconRevisions[tab] == revision, page.icon == nil, page.folioID == nil,
                page.desktopStoredFavicon == original
            else { return nil }
            page.faviconData = converted
        }
        let child = window == owner.primaryWindowID ? nil : window
        guard input.admitted, let workspace = owner.commandSnapshot(in: child),
            workspace.profile(forTab: tab) == profile, workspace.canUseProfile(profile, inSpace: projection.space.id),
            owner.profileIsAccessible(profile)
        else { return nil }
        // Only a fully authorized ordinary row can be skipped for capacity.
        guard hasRoom else { return .capacity }
        let available =
            role == nil
            && (projection.space.dynamicEssentials ?? .init()).source(for: page, playerMatchesProfile: true) != nil
        guard
            let delivery = DesktopSidebarIcon(
                page: page, source: input, presentation: presentation, revision: revision,
                previewAvailable: available, role: role)
        else { return nil }
        if role == nil || current?.rowIcons.reserve(tab, revision: revision, bytes: delivery.image.count) == true {
            return .icon(delivery)
        }
        // A zero-byte reservation must still match the exact revision. It releases
        // any provisional Mac bytes and cannot clear a superseding delivery.
        guard current?.rowIcons.reserve(tab, revision: revision, bytes: 0) == true else { return nil }
        guard replacing else { return .capacity }
        page.faviconData = nil
        return DesktopSidebarIcon(
            page: page, source: input, presentation: presentation, revision: revision,
            previewAvailable: false, role: role
        ).map(IconDelivery.icon)
    }

    /// Identical rows can be presented again while a native menu is tracking.
    func isCurrent(_ state: DesktopSidebarState, presentation: UUID) -> Bool {
        current?.token == presentation && isCurrent(state)
    }

    func isCurrent(_ state: DesktopSidebarState) -> Bool {
        guard let owner, let current, state.windowID == window, state.spaceID == current.state.spaceID,
            state.loadedTabIDs == current.state.loadedTabIDs, state.selection == current.state.selection,
            current.access == owner.protectedAccessRevision, current.workspace == owner.revision,
            current.rows == owner.commandRevisions(in: window == owner.primaryWindowID ? nil : window)?.rows
        else { return false }
        return true
    }

    func retireFolderMenu() {
        current?.folderMenuIssued = true
        current?.folderMenu = nil
    }

    /// Inspect only the live header ticket. The resolver still rechecks all choices.
    func folderMenuSource(_ state: DesktopSidebarState) -> DesktopFolderMenu.Source? {
        guard let stamp = current, let source = stamp.folderMenu?.source, isCurrent(state), let owner,
            !owner.visiting, owner.spaceAuthentication == nil
        else { return nil }
        let child = window == owner.primaryWindowID ? nil : window
        guard owner.commandRevisions(in: child)?.context == stamp.context, !owner.hasPresentedQuickView(in: child)
        else { return nil }
        return source
    }

    /// A menu replaces competing sidebar actions, even if the header stays visible.
    func presentFolderMenu(_ state: DesktopSidebarState, current source: DesktopFolderMenu.Source) -> Data? {
        guard let stamp = current, stamp.token == source.presentation else { return nil }
        retireFolderMenu()
        guard !stamp.folderMenuIssued, stamp.sidebarHost == nil || stamp.sidebarHost == source.host,
            isCurrent(state), let owner,
            let menu = DesktopFolderMenu(owner, state: state, context: stamp.context, source: source),
            let frame = menu.frame()
        else { return nil }
        current?.sidebarHost = source.host
        current?.closes = nil
        current?.clearIssued = true
        current?.clear = nil
        current?.folderMenu = menu
        return frame
    }

    func resolveFolderMenu(_ bytes: Data, state: DesktopSidebarState, current source: DesktopFolderMenu.Source)
        -> DesktopFolderMenu.Proposal?
    {
        guard let stamp = current, stamp.token == source.presentation, let menu = stamp.folderMenu,
            menu.addresses(bytes)
        else { return nil }
        current?.folderMenu = nil
        guard menu.source == source, isCurrent(state, presentation: source.presentation), let owner,
            let checked = DesktopFolderMenu(owner, state: state, context: stamp.context, source: source)
        else { return nil }
        return menu.proposal(bytes, current: checked)
    }

    /// A row cannot receive a second close grant under the same presentation.
    func presentClose(_ state: DesktopSidebarState, current source: DesktopSidebarClose.Source) -> Data? {
        guard let stamp = current, stamp.token == source.presentation, let closes = stamp.closes,
            stamp.sidebarHost == nil || stamp.sidebarHost == source.host,
            isCurrent(state), let owner
        else { return nil }
        guard closes[source.tab] == nil else {
            // The action does not carry a ticket. Replacement requires a fresh presentation.
            current?.closes = nil
            return nil
        }
        guard !closes.values.contains(where: { $0.source.ticket == source.ticket }),
            let close = DesktopSidebarClose(owner, state: state, context: stamp.context, source: source),
            let bytes = close.frame()
        else { return nil }
        current?.sidebarHost = source.host
        current?.closes?[source.tab] = close
        return bytes
    }

    func resolveClose(_ bytes: Data, state: DesktopSidebarState, current source: DesktopSidebarClose.Source)
        -> DesktopSidebarClose.Proposal?
    {
        guard let stamp = current, bytes.count <= 192,
            let suffix = String(data: bytes.suffix(36), encoding: .ascii), let tab = UUID(uuidString: suffix),
            let close = stamp.closes?[tab],
            bytes.elementsEqual("1|\(window)|\(stamp.state.spaceID)|\(stamp.token)|close|\(tab)".utf8)
        else { return nil }
        defer { retire() }
        guard isCurrent(state), let owner, source == close.source,
            DesktopSidebarClose(owner, state: state, context: stamp.context, source: source) == close
        else { return nil }
        return .init(window: window, space: state.spaceID, tab: tab)
    }

    /// Issue at most once, even for an unavailable button. Re-presentation
    /// always needs a fresh sidebar token and fresh host observations.
    func presentClear(_ state: DesktopSidebarState, presentation: UUID, current source: DesktopSidebarClear.Source)
        -> Data?
    {
        guard current?.token == presentation, current?.clearIssued == false else { return nil }
        current?.clearIssued = true
        guard isCurrent(state, presentation: presentation), let owner,
            let clear = DesktopSidebarClear(owner, state: state, source: source),
            let bytes = clear.frame(presentation: presentation)
        else { return nil }
        current?.clear = clear
        return bytes
    }

    func resolveClear(_ bytes: Data, state: DesktopSidebarState, current source: DesktopSidebarClear.Source)
        -> DesktopSidebarClear.Proposal?
    {
        guard let stamp = current, let clear = stamp.clear,
            bytes.elementsEqual("1|\(window)|\(stamp.state.spaceID)|\(stamp.token)|clear".utf8)
        else { return nil }
        defer { retire() }
        guard isCurrent(state, presentation: stamp.token), let owner, let proposal = clear.proposal,
            DesktopSidebarClear(owner, state: state, source: source) == clear
        else { return nil }
        return proposal
    }

    /// The result is a command target, never authority for a later workspace mutation.
    func resolve(_ bytes: Data, state: DesktopSidebarState) -> Target? {
        guard isCurrent(state), let owner, let current,
            bytes.count <= 192, let text = String(data: bytes, encoding: .ascii)
        else { return nil }
        let fields = text.components(separatedBy: "|")
        guard fields.count >= 5, fields[0] == "1", fields[1] == window.uuidString,
            fields[2] == state.spaceID.uuidString, fields[3] == current.token.uuidString,
            let snapshot = owner.sidebarSnapshot(in: window, state: state)
        else { return nil }

        let action = fields.dropFirst(4)
        if action.first == "pins" {
            guard current.headingActive, action == ["pins", snapshot.pinsCollapsed ? "1" : "0"] else { return nil }
            // A toggle consumes its presentation even if dispatch fails or is delayed.
            // The Space is the expected scope for regularSidebarAction in this window.
            retire()
            return .workspace(.togglePins, snapshot.spaceID)
        }
        func sibling(_ target: Target) -> Target {
            preview?.retire()
            preview = nil
            self.current?.closes = nil
            retireFolderMenu()
            self.current?.clearIssued = true
            self.current?.clear = nil
            return target
        }
        for row in snapshot.rows {
            switch row.content {
            case .tab(let tab, _) where action == ["tab", tab.id.uuidString]:
                return sibling(.workspace(.selectTab, tab.id))
            case .split(let split, _, let panes):
                if let pane = panes.first(where: { action == ["pane", split.uuidString, $0.id.uuidString] }) {
                    return sibling(.workspace(.selectTab, pane.id))
                }
            case .folder(let folder) where action == ["folder", folder.id.uuidString]:
                return sibling(.workspace(.toggleFolder, folder.id))
            case .newTab where action == ["new"]:
                return sibling(.command(.newTab))
            default: continue
            }
        }
        return nil
    }
}
