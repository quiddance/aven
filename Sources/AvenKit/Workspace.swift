import AppKit
import AvenCore

public typealias AvenProfile = AvenCore.AvenProfile
public typealias AvenTab = AvenCore.AvenTab
public typealias AvenFolder = AvenCore.AvenFolder
public typealias AvenSpace = AvenCore.AvenSpace
public typealias ArchivedTab = AvenCore.ArchivedTab
public typealias LibrarySection = AvenCore.LibrarySection
public typealias SidebarPosition = AvenCore.SidebarPosition
public typealias Workspace = AvenCore.Workspace
public typealias WorkspaceError = AvenCore.WorkspaceError
public typealias NavigationInput = AvenCore.NavigationInput
package typealias TabNavigation = AvenCore.TabNavigation

extension NavigationInput {
    public static func resolve(_ text: String, searchEngine: SearchEngine = .duckDuckGo) -> Self? {
        resolve(text, searchEngine: searchEngine) { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }
}
