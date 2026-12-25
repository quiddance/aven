import AvenKit
import SwiftUI

struct AutofillSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var profiles: LocalProfiles
    @State private var selectedProfile: UUID?

    init(store: AvenStore) {
        self.store = store
        profiles = store.localProfiles
    }

    private var profileID: UUID {
        store.presentationWorkspace.settingsProfile(selectedProfile, fallback: store.space.profileID)
    }

    var body: some View {
        Group {
            if !store.isProfileAccessible(profileID) {
                PrivateProfileSettingsLock(store: store, profileID: profileID)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if store.presentationWorkspace.profiles.count > 1 {
                            SettingsGroup("Profile") {
                                Picker(
                                    "Browsing profile",
                                    selection: Binding(get: { profileID }, set: { selectedProfile = $0 })
                                ) {
                                    ForEach(store.presentationWorkspace.profiles) { profile in
                                        Text(profile.name).tag(profile.id)
                                    }
                                }
                                Text("Spaces that share a profile share its saved logins and autofill data.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if store.profileVaultAvailable(profileID) {
                            ProfileVaultSettings(store: store, profiles: profiles, profile: profileID).id(
                                profileID)
                        }
                        SettingsGroup("Passwords") {
                            preference("Show built-in password suggestions", key: "passwordSuggestions")
                            Text(
                                "Use Autofill in Page Actions for saved logins. Some logins also appear in sign-in forms."
                            )
                            .font(.caption).foregroundStyle(.secondary)
                            Divider()
                            preference("Offer to save passwords", key: "offerToSavePasswords")
                            Divider()
                            if store.engine != nil {
                                preference("Allow automatic sign-in on websites", key: "automaticSignIn")
                                Divider()
                                manager("Open Password Manager…", url: "chrome://password-manager/passwords")
                            }
                            Text("Password saving and filling are available on secure sites in regular windows.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        SettingsGroup("Form autofill") {
                            preference("Fill addresses and contact details", key: "fillAddresses")
                            Divider()
                            if store.engine != nil {
                                manager("More Addresses…", url: "chrome://settings/contactInfo")
                                Divider()
                            }
                            preference("Fill payment methods", key: "fillPaymentMethods")
                            if store.engine != nil {
                                Divider()
                                manager("More Payment Methods…", url: "chrome://settings/payments")
                            }
                        }
                    }.settingsPaneInsets()
                }
            }
        }
        .onChange(of: profileID, initial: true) { _, id in store.refreshProfileSettings(id) }
    }

    private func preference(_ title: String, key: String) -> some View {
        let profile = profileID
        let state = AutofillPreferenceState(snapshot: store.autofillSettings(profile), key: key)
        return SettingsToggle(
            title,
            isOn: Binding(
                get: { state.value },
                set: { store.setAutofillSetting(profile, key: key, enabled: $0) })
        )
        .disabled(!state.available || state.managed)
        .help(state.managed ? "Managed by your organization" : title)
    }

    private func manager(_ title: String, url: String) -> some View {
        Button(title) { store.openSettingsPage(url, profileID: profileID) }
            .disabled(store.engine == nil)
    }
}
