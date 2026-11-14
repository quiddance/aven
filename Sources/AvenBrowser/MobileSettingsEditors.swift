#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileProfileEditor: View {
        let profile: AvenProfile?
        let save: (String, String?) throws -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var name: String
        @State private var icon: String
        @State private var problem: String?
        @FocusState private var nameFocused: Bool

        init(profile: AvenProfile?, save: @escaping (String, String?) throws -> Void) {
            self.profile = profile
            self.save = save
            _name = State(initialValue: profile?.name ?? "")
            _icon = State(initialValue: profile?.icon ?? "")
        }

        private var canSave: Bool {
            !BrowserEditorInput.name(name).isEmpty && BrowserEditorInput.name(icon).count <= 1
        }

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        TextField("Name", text: $name)
                            .focused($nameFocused)
                            .accessibilityIdentifier("settings-profile-name")
                            .onSubmit(commit)
                        TextField("Profile Emoji (optional)", text: $icon)
                            .accessibilityIdentifier("settings-profile-icon")
                        if BrowserEditorInput.name(icon).count > 1 {
                            Text("Enter one emoji or character.").foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle(profile == nil ? "New Profile" : "Edit Profile")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: commit).keyboardShortcut(.defaultAction)
                            .disabled(!canSave)
                    }
                }
                .modifier(MobileSettingsErrorAlert(problem: $problem))
                .task { nameFocused = true }
            }
        }

        private func commit() {
            guard canSave else { return }
            do {
                let emoji = BrowserEditorInput.name(icon)
                try save(name, emoji.isEmpty ? nil : emoji)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }

    struct MobileSearchProviderEditor: View {
        let provider: SearchProvider?
        let preferences: ProfilePreferences
        let save: (String, String) throws -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var name: String
        @State private var address: String
        @State private var problem: String?
        @FocusState private var nameFocused: Bool

        init(
            provider: SearchProvider?, preferences: ProfilePreferences, save: @escaping (String, String) throws -> Void
        ) {
            self.provider = provider
            self.preferences = preferences
            self.save = save
            _name = State(initialValue: provider?.name ?? "")
            _address = State(initialValue: provider?.queryURL ?? "")
        }

        private var canSave: Bool {
            preferences.validatedProvider(name, address: address, editing: provider?.id) != nil
        }

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        TextField("Provider Name", text: $name)
                            .focused($nameFocused)
                            .accessibilityIdentifier("settings-provider-name")
                        TextField("Query URL", text: $address)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .accessibilityIdentifier("settings-provider-address")
                            .onSubmit(commit)
                        if preferences.hasSearchProvider(named: name, excluding: provider?.id) {
                            Text("A provider with this name already exists.").foregroundStyle(.red)
                        } else if !address.isEmpty && !canSave {
                            Text("Enter a name and an HTTP or HTTPS query URL.").foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Use {query} or %s where search text goes in the URL’s path or query.")
                    }
                }
                .navigationTitle(provider == nil ? "Add Provider" : "Edit Provider")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: commit).keyboardShortcut(.defaultAction)
                            .disabled(!canSave)
                    }
                }
                .modifier(MobileSettingsErrorAlert(problem: $problem))
                .task { nameFocused = true }
            }
        }

        private func commit() {
            guard canSave else { return }
            do {
                try save(name, address)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
#endif
