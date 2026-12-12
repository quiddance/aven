#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobilePrivacySettings: View {
        @ObservedObject var store: WebKitWorkspace
        @State private var address = ""
        @FocusState private var editingAddress: Bool
        @State private var error: String?
        @State private var addedHost: String?

        var body: some View {
            ScrollViewReader { scroll in
                form
                    .onChange(of: addedHost) { _, host in
                        if let host { scroll.scrollTo(host, anchor: .center) }
                        addedHost = nil
                    }
            }
            .navigationTitle("Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(MobileSettingsErrorAlert(problem: $error))
        }

        private var form: some View {
            Form {
                Section {
                    setting("Block ads", key: \.blockAds)
                        .accessibilityIdentifier("settings-block-ads")
                    setting("Block trackers", key: \.blockTrackers)
                        .accessibilityIdentifier("settings-block-trackers")
                    if store.blockingPending { ProgressView("Preparing content blocking…") }
                    if let failure = store.blockingFailure {
                        Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        Button("Retry Content Blocking", action: store.retryContentBlocking)
                    }
                } header: {
                    Text("Content Blocking")
                } footer: {
                    Text("Ads and trackers can overlap. Reload an open page after changing these settings.")
                }

                Section {
                    TextField("Site address", text: $address, prompt: Text("example.com"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onSubmit(addSite)
                        .focused($editingAddress)
                        .accessibilityIdentifier("privacy-site-address")
                    Button("Add Site", action: addSite)
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Site Exceptions")
                } footer: {
                    Text(
                        "Exceptions apply to the exact hostname across profiles and ports. Each subdomain is separate.")
                }

                ForEach(store.preferences.contentBlocking.exceptions.sorted { $0.host < $1.host }) { rule in
                    Section(rule.host) {
                        MobileSiteBlockingControls(store: store, host: rule.host)
                        Button("Remove", role: .destructive) { commit { try store.removeBlockingException(rule.host) } }
                    }
                    .id(rule.host)
                }

                Section("Filter Lists") {
                    Text("Aven uses WebKit network rules translated from EasyList and EasyPrivacy.")
                    Link("The EasyList authors", destination: URL(string: "https://easylist.to/")!)
                    Link(
                        "Creative Commons Attribution-ShareAlike 3.0",
                        destination: URL(string: "https://creativecommons.org/licenses/by-sa/3.0/")!)
                }
            }
        }

        private func setting(_ title: String, key: WritableKeyPath<ContentBlockingPreferences, Bool>) -> some View {
            Toggle(
                title,
                isOn: Binding(
                    get: { store.preferences.contentBlocking[keyPath: key] },
                    set: { value in
                        commit { try store.updateGeneralPreferences { $0.contentBlocking[keyPath: key] = value } }
                    }
                ))
        }

        private func addSite() {
            guard let host = SiteBlockingException.normalizedHost(address) else {
                error = "Enter a valid website address."
                return
            }
            commit {
                if let rule = store.preferences.contentBlocking.newException(for: host) {
                    try store.setBlockingException(rule)
                }
                address = ""
                editingAddress = false
                addedHost = host
            }
        }

        private func commit(_ change: () throws -> Void) {
            do { try change() } catch { self.error = error.localizedDescription }
        }
    }

    struct MobileSiteBlockingControls: View {
        @ObservedObject var store: WebKitWorkspace
        let host: String
        @State private var error: String?

        var body: some View {
            Group {
                setting("Allow ads on this site", key: \.allowAds)
                    .accessibilityIdentifier("privacy-allow-ads")
                setting("Allow trackers on this site", key: \.allowTrackers)
                    .accessibilityIdentifier("privacy-allow-trackers")
            }
            .modifier(MobileSettingsErrorAlert(problem: $error))
        }

        private func setting(_ title: String, key: WritableKeyPath<SiteBlockingException, Bool>) -> some View {
            Toggle(
                title,
                isOn: Binding(
                    get: { store.preferences.contentBlocking.exception(for: host)[keyPath: key] },
                    set: { value in
                        var rule = store.preferences.contentBlocking.exception(for: host)
                        rule[keyPath: key] = value
                        do { try store.setBlockingException(rule) } catch { self.error = error.localizedDescription }
                    }))
        }
    }
#endif
