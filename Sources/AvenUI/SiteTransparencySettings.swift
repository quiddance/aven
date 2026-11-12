import AvenKit
import SwiftUI

struct SiteTransparencySettings: View {
    @ObservedObject var store: AvenStore
    @State private var query = ""
    @State private var editing: SiteTransparencyRule?
    @State private var hoveredHost: String?

    private var hosts: [String] {
        store.styleUpdates.catalog.hosts.union(store.preferences.siteTransparencyRules.map(\.host))
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }.sorted()
    }

    var body: some View {
        let results = hosts
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SettingsSearchField(prompt: "Find a supported or custom site", text: $query)
                if let url = store.selectedTab?.url,
                    let host = SiteTransparencyRule.normalizedHost(url.absoluteString)
                {
                    Button("Edit Current Site…") { editing = rule(for: host) }
                }
                Button("Add Site…") { editing = SiteTransparencyRule(host: "") }
            }
            if store.styleUpdates.catalog.hosts.isEmpty {
                Text("The bundled site styles could not be loaded.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("\(store.styleUpdates.catalog.hosts.count) supported sites · Zen Internet styles (MIT)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if results.isEmpty {
                Text("No sites found").foregroundStyle(.secondary).padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.element) { index, host in
                            siteRow(host)
                                .overlay(alignment: .bottom) {
                                    if index + 1 < results.count {
                                        let hidesSeparator = hoveredHost == host || hoveredHost == results[index + 1]
                                        Divider()
                                            .padding(.horizontal, 10)
                                            .opacity(hidesSeparator ? 0 : 1)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .onHover { hovering in
                                    if hovering {
                                        hoveredHost = host
                                    } else if hoveredHost == host {
                                        hoveredHost = nil
                                    }
                                }
                                .onDisappear {
                                    if hoveredHost == host { hoveredHost = nil }
                                }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .settingsSurface()
            }
            StyleUpdateControls(updates: store.styleUpdates)
            Toggle(
                "Automatically update community styles",
                isOn: Binding(
                    get: { store.preferences.automaticSiteStyleUpdates },
                    set: { enabled in store.updatePreferences { $0.automaticSiteStyleUpdates = enabled } })
            )
            .help("Checks GitHub for community CSS once a day")
        }
        .settingsPaneInsets()
        .sheet(item: $editing) { SiteTransparencyEditor(store: store, rule: $0) }
    }

    private func siteRow(_ host: String) -> some View {
        Button {
            editing = rule(for: host)
        } label: {
            HStack {
                Text(host)
                Spacer()
                if let custom = store.preferences.siteTransparencyRules.first(where: { $0.host == host }) {
                    Text(custom.enabled ? "Custom" : "Off").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }.padding(.horizontal, 10).padding(.vertical, 9)
        }.buttonStyle(AvenButtonStyle(layout: .row)).accessibilityLabel("Edit transparency for \(host)")
    }

    private func rule(for host: String) -> SiteTransparencyRule {
        let inherited = store.siteTransparencyRule(for: host)
        return SiteTransparencyRule(
            host: host, enabled: inherited?.enabled ?? true,
            css: inherited?.host == host ? inherited?.css ?? "" : "", cleanup: inherited?.cleanup ?? [:])
    }
}

struct SiteTransparencyEditor: View {
    @ObservedObject var store: AvenStore
    @Environment(\.dismiss) private var dismiss
    @State var rule: SiteTransparencyRule
    @State private var validation: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Site Transparency").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            TextField("Domain or website URL", text: $rule.host).textFieldStyle(.roundedBorder)
            Toggle("Use transparency for this site", isOn: $rule.enabled)
            if !store.preferences.transparentWebContent {
                Text("Web transparency is currently off for all sites.").foregroundStyle(.secondary)
                Button("Enable Web Transparency") { store.updatePreferences { $0.transparentWebContent = true } }
            }
            Text("Additional CSS").font(.headline)
            Text(
                "Applies to this domain and its subdomains, after the bundled style. For an unsupported site, target the elements covering its background."
            )
            .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $rule.css)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(height: 212)
                .padding(6)
                .settingsSurface()
                .accessibilityLabel("Additional transparency CSS")
            Text("Example: main, .page-background { background: transparent !important; }")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if let validation { Text(validation).foregroundStyle(.red) }
            HStack {
                if let host = SiteTransparencyRule.normalizedHost(rule.host),
                    store.preferences.siteTransparencyRules.contains(where: { $0.host == host })
                {
                    Button("Reset Site") {
                        AvenPrompt.resetSite(host).confirm {
                            store.removeSiteTransparency(host)
                            dismiss()
                        }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do { try store.setSiteTransparency(rule); dismiss() } catch {
                        validation = "Enter a valid website domain and keep CSS below 100 KB."
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 540)
        .background { SettingsBackdrop(themeColor: store.space.themeColor).ignoresSafeArea() }
    }
}
