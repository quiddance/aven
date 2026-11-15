#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI

    enum SettingsError: LocalizedError {
        case unavailable, saveFailed, invalidPreference, invalidProfile, profileInUse, invalidSearchProvider

        var errorDescription: String? {
            switch self {
            case .unavailable: "Settings are unavailable in this workspace."
            case .saveFailed: "Aven couldn’t save your changes. The previous settings are still in use."
            case .invalidPreference: "This setting isn’t available."
            case .invalidProfile: "Enter a profile name and an optional single-character icon."
            case .profileInUse: "Reassign this profile’s Spaces and remove its tabs and archived tabs first."
            case .invalidSearchProvider: "Enter a unique name and a valid HTTP or HTTPS query URL."
            }
        }
    }

    struct MobileSettings: View {
        @ObservedObject var store: WebKitWorkspace
        let dockAvailable: Bool
        let close: () -> Void
        let profile: UUID?
        @State private var path: NavigationPath

        init(
            store: WebKitWorkspace, dockAvailable: Bool, section: SettingsSection? = nil, profile: UUID? = nil,
            close: @escaping () -> Void
        ) {
            self.store = store
            self.dockAvailable = dockAvailable
            self.close = close
            self.profile = profile
            _path = State(initialValue: NavigationPath(section.map { [$0] } ?? []))
        }

        var body: some View {
            NavigationStack(path: $path) {
                List {
                    NavigationLink(value: SettingsSection.general) { Label("General", systemImage: "gearshape") }
                        .accessibilityIdentifier("settings-general")
                    NavigationLink(value: SettingsSection.links) { Label("Links", systemImage: "link") }
                        .accessibilityIdentifier("settings-links")
                    NavigationLink(value: SettingsSection.profiles) {
                        Label("Profiles", systemImage: "person.crop.circle")
                    }
                    .accessibilityIdentifier("settings-profiles")
                    NavigationLink(value: SettingsSection.privacy) {
                        Label("Privacy", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("settings-privacy")
                    if #available(iOS 18.4, *), let manager = store.extensions {
                        NavigationLink {
                            MobileExtensionSettings(manager: manager, store: store, close: close)
                                .toolbar { closeButton }
                        } label: {
                            Label("Website Styles", systemImage: "puzzlepiece.extension")
                        }
                        .accessibilityIdentifier("settings-extensions")
                    }
                    NavigationLink(value: SettingsSection.shortcuts) {
                        Label("Keyboard Shortcuts", systemImage: "keyboard")
                    }
                    .accessibilityIdentifier("settings-shortcuts")
                    NavigationLink(value: MobileAboutPage.overview) {
                        Label("About Aven", systemImage: "info.circle")
                    }
                    .accessibilityIdentifier("settings-about")
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { closeButton }
                .navigationDestination(for: SettingsSection.self) { section in
                    switch section {
                    case .general:
                        MobileGeneralSettings(store: store, dockAvailable: dockAvailable)
                            .toolbar { closeButton }
                    case .links:
                        MobileLinkSettings(store: store).toolbar { closeButton }
                    case .profiles:
                        MobileProfileSettings(store: store, profileID: profile)
                            .toolbar { closeButton }
                    case .privacy:
                        MobilePrivacySettings(store: store)
                            .toolbar { closeButton }
                    case .shortcuts:
                        MobileShortcutSettings(store: store).toolbar { closeButton }
                    default: EmptyView()
                    }
                }
                .navigationDestination(for: MobileAboutPage.self) { page in
                    MobileAbout(page: page)
                        .toolbar { closeButton }
                        .environment(
                            \.openURL,
                            OpenURLAction { url in
                                guard url.scheme == "https", url.host != nil else { return .discarded }
                                store.openTab(url, inheriting: store.space.profileID)
                                close()
                                return .handled
                            })
                }
            }
        }

        private var closeButton: some ToolbarContent {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
        }
    }

    private struct MobileGeneralSettings: View {
        @ObservedObject var store: WebKitWorkspace
        let dockAvailable: Bool
        @State private var problem: String?

        var body: some View {
            Form {
                Section {
                    Toggle("Restore browsing session when Aven opens", isOn: preference(\.restoreSession))
                        .accessibilityIdentifier("settings-restore-session")
                } header: {
                    Text("Startup")
                } footer: {
                    Text("Restore the selected tab in each Space. Tabs and pins stay in their Spaces either way.")
                }
                Section("Sidebar and Address Bar") {
                    if dockAvailable {
                        Picker(
                            "Sidebar Position",
                            selection: Binding(
                                get: { store.sidebarPosition },
                                set: { position in commit { try store.setSidebarPosition(position) } })
                        ) {
                            Text("Left").tag(SidebarPosition.left)
                            Text("Right").tag(SidebarPosition.right)
                        }
                        .accessibilityIdentifier("settings-sidebar-position")
                    }
                    Toggle("Show full URL in the address bar", isOn: preference(\.showFullURL))
                        .accessibilityIdentifier("settings-full-url")
                }
                Section("Tabs") {
                    Toggle("Haptic feedback when dragging tabs", isOn: preference(\.tabDragHaptics))
                        .accessibilityIdentifier("settings-tab-haptics")
                }
            }
            .navigationTitle(SettingsSection.general.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(MobileSettingsErrorAlert(problem: $problem))
        }

        private func preference(_ key: WritableKeyPath<BrowserPreferences, Bool>) -> Binding<Bool> {
            Binding(
                get: { store.preferences[keyPath: key] },
                set: { value in commit { try store.updateGeneralPreferences { $0[keyPath: key] = value } } })
        }

        private func commit(_ action: () throws -> Void) {
            do { try action() } catch { problem = error.localizedDescription }
        }
    }

    struct MobileSettingsErrorAlert: ViewModifier {
        @Binding var problem: String?

        func body(content: Content) -> some View {
            content.alert(
                "Aven Settings",
                isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
            ) {
                Button("OK", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? "")
            }
        }
    }
#endif
