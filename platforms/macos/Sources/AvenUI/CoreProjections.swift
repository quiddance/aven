import AvenBridge
import AvenCore

typealias CommandAction = AvenCore.CommandAction
typealias CommandRow = AvenCore.CommandCatalogRow
typealias CommandBarResult = AvenCore.CommandBarResult
typealias EssentialsLayout = AvenCore.EssentialsLayout
typealias FolderTree = AvenCore.FolderTree
typealias SidebarRows = AvenCore.SidebarRows
typealias SidebarSplitDrop = AvenCore.SidebarSplitDrop
typealias TabStackItem = AvenCore.TabStackItem
typealias AuxiliaryBrowsing = AvenCore.AuxiliaryBrowsing
typealias AuxiliarySessionKind = AvenCore.AuxiliarySessionKind
typealias AuxiliarySessions = AvenCore.AuxiliarySessions
typealias HoverPreviewTarget = AvenCore.HoverPreviewTarget
typealias CommandBarSession = AvenCore.CommandBarSession
typealias BrowserMenuState = AvenCore.BrowserMenuState
typealias BrowserMenuRow = AvenCore.BrowserMenuRow
typealias MenuPageState = AvenCore.MenuPageState
typealias BrowserEditorInput = AvenCore.BrowserEditorInput
typealias SpaceEditorDraft = AvenCore.SpaceEditorDraft
typealias PageSecurity = AvenCore.PageSecurity
typealias PageActionPresentation = AvenCore.PageActionPresentation
typealias PermissionPromptState = AvenCore.PermissionPromptState
typealias ExtensionActionDescriptor = AvenCore.ExtensionActionDescriptor
typealias ExtensionActionLifetime = AvenCore.ExtensionActionLifetime
typealias SettingsSection = AvenCore.SettingsSection
typealias SettingsLocation = AvenCore.SettingsLocation
typealias WorkspaceMigrationMode = AvenCore.WorkspaceMigrationMode
typealias AutofillPreferenceState = AvenCore.AutofillPreferenceState
typealias TrafficRulesDraft = AvenCore.TrafficRulesDraft
typealias ShortcutCategory = AvenCore.ShortcutCategory
typealias StyleUpdatePresentation = AvenCore.StyleUpdatePresentation
typealias RemoteDebuggingPresentation = AvenCore.RemoteDebuggingPresentation
typealias DownloadPresentation = AvenCore.DownloadPresentation
typealias TabMediaCommand = AvenCore.TabMediaCommand
typealias TabMediaPresentation = AvenCore.TabMediaPresentation
typealias CaptureRequest = AvenCore.CaptureRequest
typealias CaptureGeometry = AvenCore.CaptureGeometry
typealias TranslationRequest = AvenCore.TranslationRequest
typealias BrowserStartup = AvenCore.BrowserStartup
typealias OnboardingProgress = AvenCore.OnboardingProgress
typealias OnboardingFeature = AvenCore.OnboardingFeature
typealias ImportCategory = AvenCore.ImportCategory
typealias ImportActivity = AvenCore.ImportActivity
typealias ImportDestination = AvenCore.ImportDestination
typealias ImportPreview = AvenCore.ImportPreview
typealias RestorePreview = AvenCore.RestorePreview
typealias ImportOutcome = AvenCore.ImportOutcome
typealias UpdateOffer = AvenCore.UpdateOffer
typealias UpdateInteraction = AvenCore.UpdateInteraction
typealias BrowserUpdatePolling = AvenCore.BrowserUpdatePolling
typealias ReleaseNotesLayout = AvenCore.ReleaseNotesLayout
typealias PromptOutcome = AvenCore.PromptOutcome
typealias QuitPreference = AvenCore.QuitPreference

extension MenuPageState {
    @MainActor init(page: AVPage?) {
        self.init()
        exists = page != nil
        hasURL = page?.url != nil
        canGoBack = page?.canGoBack == true
        canGoForward = page?.canGoForward == true
        loading = page?.loading == true
        zoom = page?.zoomFactor ?? 1
    }
}
