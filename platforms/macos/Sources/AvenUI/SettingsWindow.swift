import AppKit
import AvenCore
import AvenKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let store: AvenStore
    private let navigation: SettingsNavigation
    #if DEBUG
        let account: AccountSession
    #endif

    init(
        store: AvenStore, updates: BrowserUpdates,
        accountProvider: any ManagedProvider = managedProvider,
        openAccountPage: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        openGlance: @escaping () -> Void
    ) {
        self.store = store
        let navigation = SettingsNavigation(provider: accountProvider)
        self.navigation = navigation
        #if DEBUG
            account = AccountSession(
                provider: accountProvider, subscription: store.browserSubscription, open: openAccountPage
            ) { [weak store, weak navigation] in
                guard let store, let navigation else { return false }
                return navigation.isPresented && navigation.section == .account
                    && store.isProfileAccessible(store.selectedProfileID)
            }
        #endif
        let contentRect = NSRect(x: 0, y: 0, width: 880, height: 670)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Aven Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = contentRect.size
        window.contentMaxSize = contentRect.size
        window.isReleasedWhenClosed = false
        #if DEBUG
            let settings = AvenSettings(
                store: store, updates: updates, navigation: navigation, account: account, openGlance: openGlance)
        #else
            let settings = AvenSettings(store: store, updates: updates, navigation: navigation, openGlance: openGlance)
        #endif
        let host = NSHostingView(rootView: settings)
        // Keep pane and sheet layout from resizing the window.
        let content = NSView(frame: contentRect)
        host.sizingOptions = []
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        content.addSubview(host)
        window.contentView = content
        super.init(window: window)
        window.delegate = self
    }

    #if DEBUG
        func mountHiddenAccount() {
            precondition(store.engine == nil && NSApp.activationPolicy() == .prohibited && window?.isVisible == false)
            navigation.select(.account)
            navigation.isPresented = true
        }
    #endif

    #if AVEN_EXAMPLE_MODULES
        func mountHiddenGeneral() {
            precondition(EngineSmoke.isHeadless && window?.isVisible == false)
            navigation.select(.general)
            navigation.isPresented = true
        }

        var showingShortcutFixture: Bool { navigation.section == .shortcuts }
    #endif

    override func showWindow(_ sender: Any?) {
        if let window, let screen = NSApp.keyWindow?.screen ?? window.screen ?? NSScreen.main {
            window.setFrameOrigin(Self.centeredOrigin(for: window.frame.size, in: screen.frame))
        }
        navigation.isPresented = true
        super.showWindow(sender)
    }

    static func centeredOrigin(for size: NSSize, in screen: NSRect) -> NSPoint {
        NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        store.settingsWindowVisible = true; store.refreshProfileSettings(store.space.profileID)
    }
    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isKeyWindow != true, self.window?.attachedSheet == nil else { return }
            self.store.settingsWindowVisible = false
        }
    }
    func windowWillClose(_ notification: Notification) {
        navigation.isPresented = false
        #if DEBUG
            account.close()
        #endif
        store.settingsWindowVisible = false
    }
    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        AvenPrompt.position(sheet, in: window, using: rect)
    }
    func setBrowserSource(_ source: AvenStore) {
        navigation.browserID = source.settingsWindowID
    }

    func select(_ section: SettingsSection, migration: WorkspaceMigrationMode? = nil) {
        guard window?.attachedSheet == nil, navigation.select(section) else { return }
        navigation.migration = migration
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
}

extension SettingsSection {
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .account: "person.crop.circle.fill"
        case .privacy: "hand.raised"
        case .profiles: "person"
        case .autofill: "key"
        case .links: "rectangle.on.rectangle"
        case .liveFolders: "bolt.fill"
        case .essentials: "square.grid.2x2"
        case .shortcuts: "keyboard"
        case .icon: "app"
        case .advanced: "slider.horizontal.3"
        }
    }
}

@Observable
final class SettingsNavigation {
    private let provider: any ManagedProvider

    init(provider: any ManagedProvider) {
        self.provider = provider
    }

    static func accountStatus(_ provider: @autoclosure () -> any ManagedProvider) -> ManagedServiceStatus {
        #if AVEN_MODULES && DEBUG
            provider().availability
        #else
            .excluded
        #endif
    }

    func isAvailable(_ section: SettingsSection) -> Bool {
        section.isAvailable(account: Self.accountStatus(provider))
    }

    var browserID: UUID?
    var isPresented = false
    private var location = SettingsLocation()
    var section: SettingsSection { location.section }

    @discardableResult
    func select(_ section: SettingsSection) -> Bool {
        guard isAvailable(section) else { return false }
        location.section = section
        return true
    }

    var showsSiteTransparency: Bool {
        get { location.showsSiteTransparency }
        set { location.showsSiteTransparency = newValue }
    }
    var migration: WorkspaceMigrationMode? {
        get { location.migration }
        set { location.migration = newValue }
    }
}

private struct AvenSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var updates: BrowserUpdates
    @Bindable var navigation: SettingsNavigation
    #if DEBUG
        let account: AccountSession
    #endif
    @AppStorage(QuitWarning.key) private var warnBeforeQuitting = QuitWarning.defaultValue
    @Environment(\.colorScheme) private var colorScheme
    let openGlance: () -> Void
    @State private var trafficPresented = false
    @State private var websiteProfilesPresented = false
    @State private var advancedProfile: UUID?
    private var advancedProfileID: UUID {
        store.presentationWorkspace.settingsProfile(advancedProfile, fallback: store.space.profileID)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                paneHeader
                if !store.isProfileAccessible(store.selectedProfileID) {
                    PrivateProfileSettingsLock(store: store, profileID: store.selectedProfileID)
                } else {
                    switch navigation.section {
                    case .general:
                        if navigation.showsSiteTransparency {
                            SiteTransparencySettings(store: store, browserID: navigation.browserID)
                        } else {
                            general
                        }
                    case .account:
                        #if AVEN_MODULES && DEBUG
                            if navigation.isPresented && navigation.isAvailable(.account) {
                                ScrollView { ManagedServicesSettings(session: account).settingsPaneInsets() }
                            }
                        #else
                            EmptyView()
                        #endif
                    case .privacy: ContentBlockingSettings(store: store, browserID: navigation.browserID)
                    case .profiles: ProfileSettings(store: store)
                    case .autofill: AutofillSettings(store: store)
                    case .links: links
                    case .liveFolders: LiveFolderSettings(store: store)
                    case .essentials:
                        if let source = store.browserSettingsSource(navigation.browserID) {
                            DynamicEssentialSettings(store: source).id(source.settingsWindowID)
                        } else {
                            Text("Open Settings from a regular browser window to manage Essentials.")
                                .foregroundStyle(.secondary)
                        }
                    case .shortcuts: ShortcutSettings(store: store)
                    case .icon: IconSettings(store: store).id(navigation.isPresented)
                    case .advanced: ScrollView { advanced }
                    }
                }
            }
            .frame(maxWidth: 740, maxHeight: .infinity, alignment: .topLeading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
        .tint(accent)
        .buttonStyle(.bordered)
        #if AVEN_MODULES && DEBUG
            .disabled(account.managingDevices || account.checkout != nil)
            .accessibilityHidden(account.managingDevices || account.checkout != nil)
            .overlay {
                if account.managingDevices || account.checkout != nil, navigation.section == .account,
                    navigation.isPresented,
                    store.isProfileAccessible(store.selectedProfileID)
                {
                    AccountOverlay(session: account)
                }
            }
        #endif
        .sheet(isPresented: $trafficPresented) { TrafficSettings(store: store) }
        .sheet(isPresented: $websiteProfilesPresented) { WebsiteProfileSettings(store: store) }
        .sheet(item: $navigation.migration) { mode in
            if mode == .links {
                OnboardingView(store: store, importOnly: true) { navigation.migration = nil }
            } else {
                WorkspaceMigrationView(store: store, mode: mode)
            }
        }
        .alert(
            "Aven Settings",
            isPresented: Binding(
                get: { store.error != nil && store.settingsWindowVisible }, set: { if !$0 { store.error = nil } })
        ) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
    private var accent: Color {
        .spaceAccent(gradient: store.space.theme?.gradient, tint: store.space.themeColor, scheme: colorScheme)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Aven Settings")
                .font(.system(size: 18, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
            List(
                selection: Binding<SettingsSection?>(
                    get: { navigation.section },
                    set: { if let section = $0 { navigation.select(section) } }
                )
            ) {
                sectionRow(.general)
                if navigation.isAvailable(.account) { sectionRow(.account) }
                Section {
                    sectionRow(.privacy)
                    sectionRow(.profiles)
                    sectionRow(.autofill)
                    sectionRow(.links)
                    sectionRow(.liveFolders)
                    sectionRow(.essentials)
                } header: {
                    Text("Browsing").foregroundStyle(.secondary)
                }
                Section {
                    sectionRow(.shortcuts)
                    sectionRow(.icon)
                    sectionRow(.advanced)
                } header: {
                    Text("App").foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .accessibilityLabel("Settings sections")
        }
        .padding(.top, 44)
        .frame(width: 208)
        .background(accent.opacity(0.055))
    }

    private func title(_ section: SettingsSection) -> String {
        if section == .account, let title = BrowserModules.accountTitle { return title }
        return section.rawValue
    }

    @ViewBuilder private func sectionRow(_ section: SettingsSection) -> some View {
        if section == .account, let title = BrowserModules.accountTitle {
            Label {
                Text(verbatim: title)
            } icon: {
                #if AVEN_MODULES
                    AccountSurface(display: AccountDisplay(.mark), fixed: true)
                        .frame(width: 19, height: 19).allowsHitTesting(false).accessibilityHidden(true)
                #else
                    EmptyView()
                #endif
            }.tag(section)
        } else {
            Label(section.rawValue, avenSymbol: section.symbol).tag(section)
        }
    }

    private var paneHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            if navigation.showsSiteTransparency {
                Button {
                    navigation.showsSiteTransparency = false
                } label: {
                    Label("General", avenSymbol: "chevron.left")
                }
                .accessibilityLabel("Back to General")
                .padding(.bottom, 7)
            }
            Text(navigation.showsSiteTransparency ? "Site Transparency" : title(navigation.section))
                .font(.system(size: 28, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if let summary = navigation.showsSiteTransparency
                ? "Manage transparency for supported and custom sites." : navigation.section.summary
            {
                Text(summary).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 44)
        .padding(.bottom, 18)
    }

    private func preference<Value>(_ key: WritableKeyPath<BrowserPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { store.preferences[keyPath: key] },
            set: { value in store.updatePreferences { $0[keyPath: key] = value } })
    }
    private var general: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                SettingsGroup("Startup") {
                    SettingsToggle("Restore browsing windows when Aven opens", isOn: preference(\.restoreSession))
                    Divider()
                    SettingsToggle("Warn before quitting", isOn: $warnBeforeQuitting)
                }
                SettingsGroup("Default browser") {
                    HStack(spacing: 16) {
                        Text("Open web links in Aven by default.")
                        Spacer(minLength: 0)
                        Button("Make Default…", action: store.makeDefaultBrowser)
                            .accessibilityLabel("Make Aven the default browser")
                    }
                }
                SettingsGroup("Sidebar and address bar") {
                    HStack {
                        Text("Sidebar position"); Spacer()
                        Picker(
                            "Sidebar position",
                            selection: Binding(get: { store.sidebarPosition }, set: store.setSidebarPosition)
                        ) {
                            Text("Left").tag(SidebarPosition.left); Text("Right").tag(SidebarPosition.right)
                        }.labelsHidden().fixedSize()
                    }
                    Divider()
                    SettingsToggle("Show full URL in the address bar", isOn: preference(\.showFullURL))
                }
                TabSwitcherSettings(preferences: preference(\.tabSwitcher))
                SettingsGroup("Web transparency") {
                    SettingsToggle(
                        "Make supported websites transparent", isOn: preference(\.transparentWebContent))
                    Divider()
                    settingsLink(
                        "Site Transparency", symbol: "globe", detail: "Find supported sites and manage custom rules"
                    ) {
                        navigation.showsSiteTransparency = true
                    }
                }
                if navigation.isPresented {
                    ModuleSettingsSections {
                        guard navigation.isPresented, navigation.section == .general,
                            !navigation.showsSiteTransparency, store.isProfileAccessible(store.selectedProfileID)
                        else { return }
                        navigation.select(.shortcuts)
                    }
                }
                SettingsGroup("Updates") {
                    SettingsToggle("Download updates automatically", isOn: $updates.automatic)
                }
            }.settingsPaneInsets()
        }
    }

    private func settingsLink(_ title: String, symbol: String, detail: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(avenSymbol: symbol).frame(width: 18).foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(avenSymbol: "chevron.right", size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.padding(.horizontal, 6).frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(AvenButtonStyle(layout: .row))
    }
    private var links: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SettingsGroup("Glance") {
                    HStack(spacing: 12) {
                        Image(avenSymbol: "macwindow.on.rectangle", size: 19)
                            .foregroundStyle(.tint).frame(width: 38, height: 38)
                            .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityHidden(true)
                        Text("A small window for quick lookups. Move it into a Space to keep it.")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Open Glance", action: openGlance)
                    }
                    Divider()
                    SettingsToggle(
                        "Open Glance with \(store.shortcuts(for: .glance).first?.display ?? "a shortcut") in any app",
                        isOn: preference(\.glanceGlobalShortcut))
                    Divider()
                    SettingsToggle(
                        "Open Glance when clicking links with ⌥⌘ held", isOn: preference(\.glanceModifierClick))
                    Divider()
                    SettingsToggle(
                        "Links from other apps open in Glance",
                        isOn: Binding(
                            get: { store.preferences.externalLinksInGlance },
                            set: { enabled in
                                store.updatePreferences {
                                    $0.externalLinksInGlance = enabled; $0.defaultLinkSpaceID = nil
                                }
                            }))
                    Divider()
                    HStack {
                        Text("Archive inactive Glance windows after"); Spacer();
                        Picker(
                            "Archive Glance windows",
                            selection: Binding(
                                get: { store.preferences.glanceArchiveHours },
                                set: { value in store.updatePreferences { $0.glanceArchiveHours = value } })
                        ) {
                            Text("Never").tag(0)
                            Text("1 hour").tag(1)
                            Text("6 hours").tag(6)
                            Text("12 hours").tag(12)
                            Text("24 hours").tag(24)
                            Text("7 days").tag(168)
                            Text("30 days").tag(720)
                        }.labelsHidden().frame(width: 160, alignment: .trailing)
                    }
                }
                SettingsGroup("Quick View") {
                    HStack {
                        Text("Preview links on hover")
                        Spacer()
                        Picker("Preview links on hover", selection: preference(\.quickViewHoverModifier)) {
                            ForEach(QuickViewHoverModifier.allCases, id: \.self) { modifier in
                                Text(modifier == .off ? "Off" : "Hold \(modifier.rawValue.capitalized)").tag(modifier)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 160, alignment: .trailing)
                    }
                    Divider()
                    SettingsToggle(
                        "Open Quick View when clicking links with Shift held", isOn: preference(\.quickViewShiftClick))
                    Divider()
                    SettingsToggle(
                        "Preview links that open a new tab or window from pinned tabs",
                        isOn: preference(\.quickViewPinnedLinks))
                }
                SettingsGroup("Link routing") {
                    HStack(spacing: 16) {
                        Text("Choose which profile opens each website.")
                        Spacer(minLength: 0)
                        Button("Website Profiles…") { websiteProfilesPresented = true }
                    }
                    Divider()
                    HStack(spacing: 16) {
                        Text("Choose which Space receives links from other apps.")
                        Spacer(minLength: 0)
                        Button("Traffic Control…") { trafficPresented = true }
                    }
                    Text(
                        "Traffic Control rules take priority over the default external-link behavior. Aven receives external web links when it is your default browser, or when another app explicitly opens them in Aven."
                    ).font(.caption).foregroundStyle(.secondary)
                }
            }.settingsPaneInsets()
        }
    }
    private var advanced: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup("Feedback") {
                SettingsToggle("Haptic feedback when dragging tabs", isOn: preference(\.tabDragHaptics))
            }
            DebuggingSettings(store: store)
            SettingsGroup("Chromium settings") {
                Text("Manage site permissions, languages, accessibility, and other engine settings by profile.")
                    .foregroundStyle(.secondary)
                HStack {
                    Picker(
                        "Profile",
                        selection: Binding(
                            get: { advancedProfileID }, set: { advancedProfile = $0 })
                    ) {
                        ForEach(store.presentationWorkspace.profiles) { Text($0.name).tag($0.id) }
                    }.frame(maxWidth: 240)
                    Spacer()
                    Button("More Settings…") {
                        store.openSettingsPage("chrome://settings", profileID: advancedProfileID)
                    }
                }
            }
            SettingsGroup("Workspace data") {
                Text(
                    "Import browser data into a Space or profile, or back up and restore your Aven workspace."
                ).foregroundStyle(.secondary)
                Button("Import Browser Data…") { navigation.migration = .links }
                if store.workspaceRestoreScheduled {
                    HStack {
                        Text("Restore scheduled for the next launch.")
                        Spacer()
                        Button("Cancel Restore") {
                            do { try store.cancelWorkspaceRestore() } catch { store.error = error.localizedDescription }
                        }
                    }
                } else {
                    Button("Restore Aven Backup…") { navigation.migration = .backup }
                }
                Button("Export Aven Data…") {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.json]
                    panel.nameFieldStringValue = "Aven Workspace.json"
                    panel.begin { response in
                        guard response == .OK, let url = panel.url else { return }
                        do { try store.workspace.export(to: url) } catch {
                            store.error = error.localizedDescription
                        }
                    }
                }
                Text("Private Spaces and their profiles are excluded from exports.")
                    .font(.caption).foregroundStyle(.secondary)
                let directory = WorkspaceRestore.recoveryDirectory(for: store.workspaceURL)
                if FileManager.default.fileExists(atPath: directory.path) {
                    Button("Show Recovery Backups in Finder") { NSWorkspace.shared.open(directory) }
                }
            }
        }.settingsPaneInsets()
    }
}

struct SettingsBackdrop: View {
    let themeColor: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        BrowserBackground(opacity: 1, themeColor: themeColor)
            .overlay(.primary.opacity(colorScheme == .dark ? 0.035 : 0.02))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String?
    let symbol: String?
    let verticalInset: CGFloat
    let content: Content

    init(
        _ title: String? = nil, symbol: String? = nil, verticalInset: CGFloat = 12, @ViewBuilder content: () -> Content
    ) {
        self.symbol = symbol
        self.title = title
        self.verticalInset = verticalInset
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                let heading = Text(title).font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let symbol {
                    HStack(spacing: 6) {
                        Image(avenSymbol: symbol, size: 15).accessibilityHidden(true)
                        heading
                    }
                } else {
                    heading
                }
            }
            VStack(alignment: .leading, spacing: 10) { content }
                .toggleStyle(.switch)
                .controlSize(.small)
                .padding(.horizontal, 14)
                .padding(.vertical, verticalInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .settingsSurface()
        }
    }
}

extension View {
    func settingsPaneInsets() -> some View {
        padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 2)
    }

    func settingsSurface(selected: Bool = false) -> some View {
        background(.primary.opacity(selected ? 0.105 : 0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.primary.opacity(selected ? 0.16 : 0.075))
                    .allowsHitTesting(false)
            }
    }
}

struct SettingsSearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(avenSymbol: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(avenSymbol: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(AvenButtonStyle(layout: .icon(22))).accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 33)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(
                focused ? AnyShapeStyle(.tint.opacity(0.7)) : AnyShapeStyle(.primary.opacity(0.09))
            ).allowsHitTesting(false)
        }
    }
}

struct TabSwitcherSettings: View {
    @Binding var preferences: TabSwitcherPreferences

    var body: some View {
        SettingsGroup("Tab switcher") {
            row("View", selection: $preferences.layout) {
                Text("List").tag(TabSwitcherPreferences.Layout.list)
                Text("Gallery").tag(TabSwitcherPreferences.Layout.gallery)
            }
            Divider()
            row("Number of tabs", selection: $preferences.count) {
                ForEach(TabSwitcherPreferences.Count.allCases, id: \.self) { count in
                    Text(String(count.rawValue)).tag(count)
                }
            }
            Divider()
            row("Include tabs from", selection: $preferences.scope) {
                Text("Current Space").tag(TabSwitcherPreferences.Scope.currentSpace)
                Text("All Spaces").tag(TabSwitcherPreferences.Scope.allSpaces)
            }
        }
    }

    private func row<Value: Hashable, Options: View>(
        _ title: String, selection: Binding<Value>, @ViewBuilder options: () -> Options
    ) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer()
            Picker(title, selection: selection, content: options)
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 160, alignment: .trailing)
        }
    }
}

struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; self._isOn = isOn }
    var body: some View {
        HStack {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Toggle(title, isOn: $isOn).labelsHidden()
        }
    }
}
