import AvenCore
import Foundation

private struct ShortcutIntent: Encodable {
    var kind = "none"
    var command = ""
    var id = ""
    var value = ""
    var address: String?
    var first = 0
    var second = 0
    var flag = false
}

func desktopShortcutIntent(
    in workspace: Workspace, command: String, selected: String, flags: Int32, library: Int32, isPrivate: Bool,
    openTabIDs: Set<UUID> = []
) -> UnsafeMutablePointer<CChar>? {
    guard let command = BrowserCommand(rawValue: command), flags & ~31 == 0, (-1...3).contains(library),
        (isPrivate ? DesktopShortcutScope.privateWindow : .regular).accepts(command),
        let index = workspace.spaceIndex(workspace.selectedSpaceID),
        selected.isEmpty || UUID(uuidString: selected) != nil,
        workspace.spaces[index].selectedTabID == UUID(uuidString: selected)
    else { return nil }
    let sections: [LibrarySection] = [.downloads, .media, .spaces, .archived]
    let hasLivePage = flags & 16 != 0
    let commandBarOpen = flags & 1 != 0
    let context = BrowserCommandContext(
        selectedTab: UUID(uuidString: selected), commandBarOpen: commandBarOpen,
        library: library < 0 ? nil : sections[Int(library)], findOpen: flags & 2 != 0,
        canAddSplit: flags & 4 != 0, canControlSplit: flags & 8 != 0, hasLivePage: hasLivePage)
    if command == .viewSource || command == .developerMode {
        guard !isPrivate, hasLivePage, !commandBarOpen, library == -1,
            let id = UUID(uuidString: selected),
            let tab = workspace.spaces[index].tabs.first(where: { $0.id == id }),
            isDesktopPage(tab.url)
        else { return nil }
    }
    var result = ShortcutIntent(command: command.rawValue)
    switch workspace.commandIntent(command, context: context, isPrivate: isPrivate, openTabIDs: openTabIDs) {
    case .none:
        if command == .openFile {
            guard !isPrivate, !commandBarOpen, library == -1 else { return nil }
            result.kind = "openFile"
            result.id = workspace.spaces[index].id.uuidString
            result.value = workspace.spaces[index].profileID.uuidString
        } else if command == .sharePage {
            guard !isPrivate, hasLivePage, !commandBarOpen, library == -1,
                let id = UUID(uuidString: selected),
                let tab = workspace.spaces[index].tabs.first(where: { $0.id == id }), isDesktopPage(tab.url)
            else { return nil }
            result.kind = "sharePage"
            result.id = id.uuidString
            result.address = tab.url.absoluteString
        } else if [
            .newWindow, .privateWindow, .closeWindow, .glance,
            .undo, .redo, .cut, .copy, .paste, .pasteMatchingStyle, .selectAll,
            .hideApp, .quit, .minimize, .fullscreen, .dismissFeature,
        ].contains(command) {
            result.kind = "platform"
        }
    case .persist:
        guard command == .clearArchive, !isPrivate, !commandBarOpen,
            library == -1 || sections[Int(library)] == .archived,
            workspace.archivedTabs?.isEmpty == false
        else { return nil }
        result.kind = "clearArchive"
    case .selectTab(let id):
        result.kind = "selectTab"
        result.id = id.uuidString
    case .selectSpace(let id, let focus):
        result.kind = "selectSpace"
        result.id = id.uuidString
        result.flag = focus
    case .openCommandBar(let edit, let split):
        result.kind = "commandBar"
        result.flag = edit
        result.first = split ? 1 : 0
    case .dismissCommandBar: result.kind = "dismissCommandBar"
    case .editor(let command):
        result.kind = "editor"
        result.command = command.rawValue
    case .closeSelectedTab: result.kind = "closeTab"
    case .restoreArchive(let id):
        result.kind = "restoreArchive"
        result.id = id.uuidString
    case .tabAction(let command, let id):
        result.kind = "tabAction"
        if command == .muteTab || command == .replacePin {
            guard hasLivePage, !commandBarOpen, library == -1,
                let tab = workspace.spaces[index].tabs.first(where: { $0.id == id })
            else { return nil }
            if command == .replacePin {
                guard !isPrivate, tab.canReplaceDesktopPinnedAddress else { return nil }
                result.address = tab.url.absoluteString
            }
        } else if command == .copyMarkdown || command == .copyQuote {
            guard hasLivePage, !commandBarOpen, library == -1,
                let tab = workspace.spaces[index].tabs.first(where: { $0.id == id }),
                isDesktopPage(tab.url), let link = command.pageLink(tab.url, title: tab.displayTitle)
            else { return nil }
            result.kind = "copyFormattedLink"
            result.address = tab.url.absoluteString
            result.value = link.text
        }
        result.command = command.rawValue
        result.id = id.uuidString
    case .clearTabs(let id):
        result.kind = "clearTabs"
        result.id = id.uuidString
    case .resetPins(let pins):
        guard !pins.isEmpty, !commandBarOpen else { return nil }
        result.kind = "resetPins"
        result.id = workspace.spaces[index].id.uuidString
    case .recentTabs(let backward):
        result.kind = "recentTabs"
        result.flag = backward
    case .toggleSidebar: result.kind = "sidebar"
    case .library(let section):
        result.kind = "library"
        result.first = section.flatMap { sections.firstIndex(of: $0) } ?? -1
    case .settings: result.kind = "settings"
    case .navigate(let address):
        result.kind = "navigate"
        result.value = address
    case .openProfileURL(let url, let profile):
        result.kind = "profileURL"
        result.value = url.absoluteString
        result.id = profile.uuidString
    case .reader:
        guard hasLivePage, let id = UUID(uuidString: selected),
            let tab = workspace.spaces[index].tabs.first(where: { $0.id == id }),
            ReaderSource(page: id, url: tab.url, loading: false, browsing: !commandBarOpen && library == -1) != nil
        else { return nil }
        result.kind = "reader"
        result.id = id.uuidString
    case .pasteAsTab:
        guard !commandBarOpen, library == -1 else { return nil }
        result.kind = "pasteAsTab"
    case .moveSplit(let row, let column):
        result.kind = "moveSplit"
        result.first = row
        result.second = column
    case .rotateSplit: result.kind = "rotateSplit"
    case .closeSplit: result.kind = "closeSplit"
    case .pageAction(let command):
        result.kind = "pageAction"
        result.command = command.rawValue
    case .find(let forward, let next, let focus):
        result.kind = "find"
        result.first = forward ? 1 : 0
        result.second = next ? 1 : 0
        result.flag = focus
    case .toggleDeveloperMode(let id):
        result.kind = "developerMode"
        result.id = id.uuidString
    }
    guard let data = try? JSONEncoder().encode(result) else { return nil }
    return copyString(String(decoding: data, as: UTF8.self))
}

@c(aven_core_workspace_shortcut_intent)
public func desktopWorkspaceShortcutIntent(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ command: UnsafePointer<CChar>?,
    _ selected: UnsafePointer<CChar>?, _ flags: Int32, _ library: Int32
) -> UnsafeMutablePointer<CChar>? {
    desktopSidebarShortcutIntent(handle, child, command, selected, flags, library, nil, nil)
}

@c(aven_core_workspace_sidebar_shortcut_intent)
public func desktopSidebarShortcutIntent(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ command: UnsafePointer<CChar>?,
    _ selected: UnsafePointer<CChar>?, _ flags: Int32, _ library: Int32,
    _ pages: UnsafeMutableRawPointer?, _ loaded: DesktopTabLoaded?
) -> UnsafeMutablePointer<CChar>? {
    guard let command = command.flatMap({ String(validatingCString: $0) }),
        let selected = selected.flatMap({ String(validatingCString: $0) })
    else { return nil }
    var intent: UnsafeMutablePointer<CChar>?
    visitRegularSnapshot(handle, child) { snapshot in
        let open = loaded.map { snapshot.openFolderTabs(context: pages, loaded: $0) } ?? []
        intent = desktopShortcutIntent(
            in: snapshot, command: command, selected: selected, flags: flags, library: library, isPrivate: false,
            openTabIDs: open)
    }
    return intent
}

@c(aven_core_private_window_shortcut_intent)
public func desktopPrivateShortcutIntent(
    _ handle: UnsafeMutableRawPointer?, _ generation: UnsafePointer<CChar>?, _ command: UnsafePointer<CChar>?,
    _ selected: UnsafePointer<CChar>?, _ flags: Int32, _ library: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let handle,
        let generation = generation.flatMap({ String(validatingCString: $0) }).flatMap(UUID.init(uuidString:)),
        let command = command.flatMap({ String(validatingCString: $0) }),
        let selected = selected.flatMap({ String(validatingCString: $0) })
    else { return nil }
    let owner = Unmanaged<DesktopPrivateWindow>.fromOpaque(handle).takeUnretainedValue()
    guard generation == owner.generation, let snapshot = owner.snapshot else { return nil }
    return desktopShortcutIntent(
        in: snapshot, command: command, selected: selected, flags: flags, library: library, isPrivate: true)
}
