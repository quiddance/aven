import AvenCore
import Foundation

/// One ordinary header. No destination identities or contents cross the display boundary.
struct DesktopFolderMenu: CustomReflectable {
    /// Refresh the ticket on header replacement, edit, sharing or loss of regular-window ownership.
    struct Source: Equatable {
        var window, space, presentation, folder: UUID
        var host: DesktopDynamicPreview.Host
        var ticket: UInt64
        var admitted, isPrivate, editing, sharing: Bool
    }

    enum Action: Equatable {
        case newSubfolder, rename, changeIcon, move(under: UUID?), removeMovingContentsUp
    }

    struct Proposal: Equatable {
        let window, space, folder: UUID
        let action: Action
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision = 1
        let window, space, presentation, folder: UUID
        let style: String
        let create, top: Bool
        let destinations: [String]
    }

    let source: Source
    private let session = UUID()
    private let choices: DesktopFolderOptions
    var customMirror: Mirror { Mirror(self, children: [:]) }

    init?(_ owner: DesktopWorkspace, state: DesktopSidebarState, context: UInt64, source: Source) {
        guard source.admitted, !source.isPrivate, !source.editing, !source.sharing, source.ticket != 0,
            source.window == state.windowID, source.space == state.spaceID, owner.spaceAuthentication == nil,
            let header = DesktopFolderPreview.visible(owner, state: state, folder: source.folder, preview: false),
            header.context == context, owner.profileIsAccessible(header.space.profileID),
            let options = DesktopFolderOptions(header.space, folder: source.folder),
            source.host == .windows || options.top || !options.destinations.isEmpty
        else { return nil }
        self.source = source
        choices = options
    }

    func frame() -> Data? {
        let mac = source.host == .mac
        let paths = choices.destinations.map(\.path)
        var labels = ["Rename…", "Change Icon…", "Remove Folder, Move Contents Up"]
        if choices.top || !paths.isEmpty { labels.append("Move Folder to") }
        if mac || choices.create { labels.append("New Subfolder") }
        if choices.top { labels.append("Top Level") }
        guard
            DesktopCheckedMenu.fits(
                labels + paths, fixed: nil, separator: true,
                enclosingSeparators: mac && choices.top && !paths.isEmpty ? 1 : 0)
        else { return nil }
        let frame = Frame(
            session: session, window: source.window, space: source.space, presentation: source.presentation,
            folder: source.folder, style: source.host.rawValue, create: choices.create, top: choices.top,
            destinations: paths)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 128 * 1024 else { return nil }
        return data
    }

    func addresses(_ bytes: Data) -> Bool {
        bytes.starts(with: "1|\(session)|".utf8)
    }

    func proposal(_ bytes: Data, current: Self) -> Proposal? {
        guard current.source == source, current.choices == choices, bytes.count <= 64 else { return nil }
        let prefix = "1|\(session)|1|"
        guard bytes.starts(with: prefix.utf8) else { return nil }
        let action: Action
        switch String(decoding: bytes.dropFirst(prefix.utf8.count), as: UTF8.self) {
        case "rename": action = .rename
        case "icon": action = .changeIcon
        case "new" where choices.create: action = .newSubfolder
        case "top" where choices.top: action = .move(under: nil)
        case "remove": action = .removeMovingContentsUp
        default:
            guard let index = DesktopCheckedMenu.index(bytes, prefix: prefix + "move|"),
                choices.destinations.indices.contains(index)
            else { return nil }
            action = .move(under: choices.destinations[index].id)
        }
        return Proposal(window: source.window, space: source.space, folder: source.folder, action: action)
    }
}
