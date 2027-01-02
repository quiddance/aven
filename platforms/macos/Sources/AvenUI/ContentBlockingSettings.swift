import AvenKit
import SwiftUI

struct ContentBlockingSettings: View {
    @ObservedObject var store: AvenStore
    var browserID: UUID?
    @State private var exceptionsOpen = false
    @FocusState private var editing: Bool
    @State private var site = ""
    @State private var validation: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VPNSettings(store: store, vpn: store.spaceVPN)
                if let diagnostics = store.diagnostics {
                    DiagnosticsSettings(diagnostics: diagnostics)
                }
                #if AVEN_LORICA
                    if exceptionsOpen {
                        Button("Back to Aven Armour") {
                            exceptionsOpen = false
                            validation = nil
                        }
                        exceptions
                    } else {
                        SettingsGroup("Aven Armour", symbol: "aven.armour", verticalInset: 4) {
                            if let browserID, let source = store.browserSettingsSource(browserID) {
                                ProfileControls(owner: store, source: source) { exceptionsOpen = true }
                                    .id(source.settingsWindowID)
                            } else {
                                LoricaControls(store: store, openExceptions: { exceptionsOpen = true })
                            }
                        }
                    }
                #else
                    SettingsGroup("Aven Armour", symbol: "aven.armour") {
                        SettingsToggle("Block ads", isOn: setting(\.blockAds))
                        Divider()
                        SettingsToggle("Block trackers", isOn: setting(\.blockTrackers))
                        Text("Ads and trackers can overlap. Reload open pages after changing these settings.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    exceptions
                    Text(
                        "Powered by the open-source Brave adblock-rust engine, EasyList, and EasyPrivacy. “Download updates automatically” in General also keeps these lists up to date."
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                #endif
            }.settingsPaneInsets()
        }
    }

    @ViewBuilder private var exceptions: some View {
        SettingsGroup("Site exceptions") {
            Text(
                "Allow ads, trackers, or both on a host across all profiles. Subdomains have their own settings."
            ).font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Site address, e.g. example.com", text: $site).onSubmit(addSite)
                    .focused($editing).onAppear { editing = exceptionsOpen }
                Button("Add Site", action: addSite).disabled(
                    site.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let validation { Text(validation).foregroundStyle(.red) }
        }
        ForEach(store.preferences.contentBlocking.exceptions.sorted { $0.host < $1.host }) { rule in
            SettingsGroup {
                HStack {
                    Text(rule.host).font(.headline)
                    Spacer()
                    Button("Remove") { store.removeSiteBlockingException(rule.host) }
                }
                SiteBlockingControls(store: store, host: rule.host)
            }
        }
    }

    private func setting(_ key: WritableKeyPath<ContentBlockingPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.preferences.contentBlocking[keyPath: key] },
            set: { value in store.updatePreferences { $0.contentBlocking[keyPath: key] = value } })
    }

    private func addSite() {
        do {
            guard let host = SiteBlockingException.normalizedHost(site) else {
                validation = "Enter a valid website address."; return
            }
            if let rule = store.preferences.contentBlocking.newException(for: host) {
                try store.setSiteBlockingException(rule)
            }
            site = ""; validation = nil
        } catch { validation = "Could not save this site exception." }
    }
}

struct SiteBlockingControls: View {
    @ObservedObject var store: AvenStore
    let host: String

    private var adsLabel: String {
        #if AVEN_LORICA
            if store.preferences.contentBlocking.cookieBanners,
                store.engine?.filterListStatus?["supportsPacks"]?.boolValue == true
            {
                return "Allow ads and cookie banners"
            }
        #endif
        return "Allow ads on this site"
    }

    var body: some View {
        SettingsToggle(adsLabel, isOn: exception(\.allowAds))
        SettingsToggle("Allow trackers on this site", isOn: exception(\.allowTrackers))
    }

    private func exception(_ key: WritableKeyPath<SiteBlockingException, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.preferences.contentBlocking.exception(for: host)[keyPath: key] },
            set: { value in
                var rule = store.preferences.contentBlocking.exception(for: host)
                rule[keyPath: key] = value
                do { try store.setSiteBlockingException(rule) } catch {
                    store.error = "Could not save this site exception."
                }
            })
    }
}

#if AVEN_LORICA
    // Settings belongs to the primary window. The selected profile belongs
    // to the invoking window and can change while Settings stays open.
    private struct ProfileControls: View {
        let owner: AvenStore
        @ObservedObject var source: AvenStore
        let openExceptions: () -> Void

        var body: some View {
            let browserID = source.settingsWindowID
            let profileID = LoricaControls.permissionProfile(owner, browserID: browserID)
            LoricaControls(
                store: owner, browserID: browserID, profileID: profileID, openExceptions: openExceptions
            )
            .id(profileID)
        }
    }
#endif
