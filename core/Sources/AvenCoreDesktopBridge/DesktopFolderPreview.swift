import AvenCore
import Foundation

/// One visible ordinary folder on a regular sidebar. Neither preview nor filtering
/// changes selection, disclosure, visit times or the underlying workspace.
final class DesktopFolderPreview: CustomReflectable {
    enum Host: Equatable {
        case macOS(store: UUID, revision: UInt64)
        // The host binds this ticket to the exact page/document and navigation
        // permissions of each selectable member. Dates use the native age labels.
        case windows(ticket: UInt64, enabled: Set<UUID>, visited: [UUID: String] = [:])
    }

    /// Recheck that the original header is still mounted, eligible and owns
    /// this preview. The host supplies only committed edits, never preedit text.
    struct Source {
        var state: DesktopSidebarState
        var admitted: Bool
        var host: Host
    }

    enum Effect: Equatable {
        case select(space: UUID, tab: UUID)
        case cancel
    }

    struct Content {
        let space: AvenSpace
        let name: String
        let members: [AvenTab]
        let context: UInt64
    }

    private struct Row: Encodable {
        let title, detail: String
        let selected, enabled: Bool
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision, generation: UInt64
        let style, name: String
        let rows: [Row]
    }

    private weak var binding: DesktopSidebarBinding?
    let presentation: UUID
    let session = UUID()
    private let folder: UUID
    private var host: Host?
    private var context: UInt64?
    private var query = ""
    private var visible: [UUID?]?
    private(set) var revision: UInt64 = 0
    private(set) var generation: UInt64 = 0
    var customMirror: Mirror { Mirror(self, children: [:]) }

    init(binding: DesktopSidebarBinding, presentation: UUID, folder: UUID) {
        self.binding = binding
        self.presentation = presentation
        self.folder = folder
    }

    func retire() {
        binding = nil
        host = nil
        visible = nil
        query = ""
    }

    func content(owner: DesktopWorkspace, source: Source) -> Content? {
        guard source.admitted, host == nil || host == source.host,
            let content = Self.visible(owner, state: source.state, folder: folder, preview: true),
            context == nil || context == content.context
        else { return nil }
        let members = content.members
        switch source.host {
        case .macOS(_, let revision):
            guard revision > 0 else { return nil }
        case .windows(let ticket, let enabled, let visited):
            guard ticket > 0, enabled.isSubset(of: Set(members.map(\.id))),
                Set(visited.keys) == Set(members.filter { $0.lastVisitedAt != nil }.map(\.id))
            else { return nil }
        }
        return content
    }

    static func visible(_ owner: DesktopWorkspace, state: DesktopSidebarState, folder: UUID, preview: Bool) -> Content?
    {
        let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
        guard !owner.visiting,
            let revisions = owner.commandRevisions(in: child), child == nil || revisions.window?.owner === owner,
            let workspace = owner.commandSnapshot(in: child), workspace.selectedSpaceID == state.spaceID,
            let index = workspace.spaceIndex(state.spaceID), owner.spaceIsAccessible(state.spaceID)
        else { return nil }
        let space = workspace.spaces[index]
        guard space.protection == nil, workspace.canUseProfile(space.profileID, inSpace: space.id),
            let header = space.folders.first(where: { $0.id == folder }), header.live == nil
        else { return nil }
        let projection = SidebarRows(space: space, manager: false, openTabIDs: state.loadedTabIDs)
        guard projection.items.contains(.folder(folder)),
            !preview || header.collapsed || projection.partialFolders.contains(folder)
        else { return nil }
        let members = projection.folderTabs[folder] ?? []
        guard members.count <= 4096, members.allSatisfy({ $0.pinned && $0.liveItem == nil }) else { return nil }
        for profile in Set(members.map({ $0.profileID ?? space.profileID })) {
            guard workspace.canUseProfile(profile, inSpace: space.id), owner.profileIsAccessible(profile) else {
                return nil
            }
        }
        return Content(space: space, name: header.name, members: members, context: revisions.context)
    }

    private func read(_ source: Source) -> Content? {
        guard let result = binding?.folderContent(self, source: source) else { retire(); return nil }
        host = source.host
        context = result.context
        return result
    }

    private func valid(_ text: String, limit: Int = 4096) -> Bool {
        text.utf8.count <= limit && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private func label(_ text: String) -> Bool {
        valid(text) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func frame(_ content: Content, host: Host) -> Data? {
        guard revision < .max, label(content.name) else { return nil }
        let paths = FolderTree(pathsIn: content.space)
        var bytesRemaining = 2 * 1024 * 1024
        var rows = [Row]()
        var targets = [UUID?]()
        let mac: Bool
        switch host {
        case .macOS: mac = true;
        case .windows: mac = false
        }
        for tab in content.members {
            guard let parent = tab.folderID else { return nil }
            let title = mac ? tab.displayTitle : tab.desktopFolderTitle(in: folder, paths: paths)
            let detail: String
            let enabled: Bool
            switch host {
            case .macOS:
                detail = paths.label(parent)
                enabled = true
            case .windows(_, let allowed, let visited):
                detail = visited[tab.id] ?? tab.url.host.flatMap { $0.isEmpty ? nil : $0 } ?? "Not opened yet"
                enabled = allowed.contains(tab.id) && isDesktopPage(tab.url)
            }
            guard label(title), label(detail) else { return nil }
            guard
                query.isEmpty || title.localizedCaseInsensitiveContains(query)
                    || (mac && detail.localizedCaseInsensitiveContains(query))
                    || tab.url.absoluteString.localizedCaseInsensitiveContains(query)
            else { continue }
            bytesRemaining -= title.utf8.count + detail.utf8.count
            guard bytesRemaining >= 0 else { return nil }
            rows.append(
                Row(title: title, detail: detail, selected: tab.id == content.space.selectedTabID, enabled: enabled))
            targets.append(enabled ? tab.id : nil)
        }
        let frame = Frame(
            session: session, revision: revision + 1, generation: generation,
            style: mac ? "mac" : "windows", name: content.name, rows: rows)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 2 * 1024 * 1024 else { return nil }
        visible = targets
        return bytes
    }

    func present(_ source: Source) -> Data? {
        guard let content = read(source), let data = frame(content, host: source.host) else { retire(); return nil }
        revision += 1
        return data
    }

    /// The host forwards committed changes only. Invalidate the old rows immediately,
    /// including when more than one edit arrives before the next presentation.
    func edit(session: UUID, generation: UInt64, query: String, current: Source) -> Bool {
        guard session == self.session, revision > 0, read(current) != nil, generation > self.generation else {
            return false
        }
        guard generation == self.generation + 1, valid(query, limit: 8192),
            !query.utf8.elementsEqual(self.query.utf8)
        else { retire(); return false }
        self.generation = generation
        self.query = query
        visible = nil
        return true
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard revision > 0, let content = read(current), let visible else { return nil }
        let prefix = "1|\(session)|\(revision)|"
        if bytes.elementsEqual((prefix + "cancel").utf8) {
            retire()
            return .cancel
        }
        let target: UUID?
        if bytes.elementsEqual((prefix + "submit").utf8) {
            target = visible.lazy.compactMap { $0 }.first
        } else {
            let open = (prefix + "open|").utf8
            guard bytes.count <= open.count + 4, bytes.starts(with: open),
                let index = Int(String(decoding: bytes.dropFirst(open.count), as: UTF8.self)),
                visible.indices.contains(index), bytes.dropFirst(open.count).elementsEqual(String(index).utf8)
            else { return nil }
            target = visible[index]
        }
        guard let target else { return nil }
        retire()
        return .select(space: content.space.id, tab: target)
    }
}
