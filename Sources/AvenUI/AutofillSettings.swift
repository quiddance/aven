import AvenKit
import SwiftUI

struct AutofillSettings: View {
    @ObservedObject var store: AvenStore
    @State private var selectedProfile: UUID?

    private var profileID: UUID { selectedProfile ?? store.space.profileID }
    private var settings: [String: Any] { store.engineProfileSettings[profileID] ?? [:] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsGroup("Profile") {
                    Picker("Browsing profile", selection: Binding(get: { profileID }, set: { selectedProfile = $0 })) {
                        ForEach(store.workspace.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    Text("Spaces that share a profile share its saved logins and autofill data.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                SettingsGroup("Passwords") {
                    preference("Offer to save passwords", key: "offerToSavePasswords")
                    Divider()
                    preference("Sign in automatically", key: "automaticSignIn")
                    Divider()
                    manager("Manage Saved Passwords…", url: "chrome://password-manager/passwords")
                    Text("Password saving and filling are available on secure sites in regular windows.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                SettingsGroup("Form autofill") {
                    preference("Fill addresses and contact details", key: "fillAddresses")
                    Divider()
                    manager("Manage Addresses…", url: "chrome://settings/contactInfo")
                    Divider()
                    preference("Fill payment methods", key: "fillPaymentMethods")
                    Divider()
                    manager("Manage Payment Methods…", url: "chrome://settings/payments")
                }
            }.settingsPaneInsets()
        }
        .onChange(of: profileID, initial: true) { _, id in store.refreshProfileSettings(id) }
    }

    private func preference(_ title: String, key: String) -> some View {
        let managed = (settings["managedAutofillSettings"] as? [String])?.contains(key) == true
        return SettingsToggle(
            title,
            isOn: Binding(
                get: { settings[key] as? Bool ?? false },
                set: { store.refreshProfileSettings(profileID, changes: [key: $0]) })
        )
        .disabled(settings[key] == nil || managed)
        .help(managed ? "Managed by your organization" : title)
    }

    private func manager(_ title: String, url: String) -> some View {
        Button(title) { store.openSettingsPage(url, profileID: profileID) }
            .disabled(store.engine == nil)
    }
}
