import AvenCore
import AvenKit
import SwiftUI

struct SiteTransparencySettings: View {
    @ObservedObject var store: AvenStore
    @State private var query = ""
    let browserID: UUID?
    @State private var editing: SiteTransparencyRule?
    @State private var hoveredHost: String?

    private var hosts: [String] {
        store.preferences.transparencyHosts(catalog: store.styleUpdates.catalog.hosts, matching: query)
    }

    var body: some View {
        let _ = store.selectedPageLoad?.url
        let results = hosts
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SettingsSearchField(prompt: "Find a supported or custom site", text: $query)
                if let url = store.selectedTab?.url,
                    let host = SiteTransparencyRule.normalizedHost(url.absoluteString)
                {
                    Button("Edit Current Site…") { editing = rule(for: host) }
                }
                Button("Add Site…") { editing = SiteTransparencyRule(host: "", enabled: false) }
            }
            if let browserID, let source = store.browserSettingsSource(browserID) {
                SiteScriptSettings(store: source).id(browserID)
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
                if let custom = store.preferences.customTransparencyRule(for: host) {
                    if custom.appliesCustomCSS(transparent: store.preferences.transparentWebContent) {
                        Text("Custom CSS").foregroundStyle(.secondary)
                    } else if custom.hiddenElements?.isEmpty == false {
                        Text("Hidden elements").foregroundStyle(.secondary)
                    } else {
                        Text(custom.enabled ? "Custom" : "Off").foregroundStyle(.secondary)
                    }
                }
                Image(avenSymbol: "chevron.right").foregroundStyle(.tertiary)
            }.padding(.horizontal, 10).padding(.vertical, 9)
        }.buttonStyle(AvenButtonStyle(layout: .row)).accessibilityLabel("Edit transparency for \(host)")
    }

    private func rule(for host: String) -> SiteTransparencyRule {
        store.styleUpdates.catalog.appearanceDraft(for: host, inheriting: store.siteTransparencyRule(for: host))
    }
}

struct SiteTransparencyEditor: View {
    @ObservedObject var store: AvenStore
    @Environment(\.dismiss) private var dismiss
    @State var rule: SiteTransparencyRule
    @State private var validation: String?
    @State private var preview: SiteStyleSession?

    init(store: AvenStore, rule: SiteTransparencyRule) {
        self.store = store
        _rule = State(initialValue: rule.editingCSS(transparent: store.preferences.transparentWebContent))
    }

    private var previewTarget: SiteStyleSession? {
        guard let host = SiteTransparencyRule.normalizedHost(rule.host) else { return nil }
        return SiteStyleSession(store: store, host: host)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Site Appearance").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            TextField("Domain or website URL", text: $rule.host).textFieldStyle(.roundedBorder)
            Toggle("Use transparency for this site", isOn: $rule.enabled)
            if !store.preferences.transparentWebContent {
                Text("Web transparency is currently off for all sites.").foregroundStyle(.secondary)
                Button("Enable Web Transparency") { store.updatePreferences { $0.transparentWebContent = true } }
            }
            if let elements = rule.hiddenElements {
                HiddenSiteElements(elements: elements) { rule.restore($0) }
            }
            Divider()
            HStack {
                Toggle(
                    "Use custom CSS",
                    isOn: Binding(
                        get: { rule.customCSSEnabled == true },
                        set: { rule.customCSSEnabled = $0 }))
                Spacer()
                Button("Clear CSS") { rule.css = "" }.disabled(rule.css.isEmpty)
            }
            Text(
                "Applies to this domain and its subdomains, even on opaque pages. Only add CSS you trust."
            )
            .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $rule.css)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 100, idealHeight: 188, maxHeight: 188)
                .padding(6)
                .settingsSurface()
                .accessibilityLabel("Custom CSS")
            Text(
                previewTarget == nil
                    ? "To preview, open this site in a supported, unprotected Chromium tab."
                    : "Preview affects only the current page. Chromium ignores invalid CSS."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                Button(preview == nil ? "Preview" : "End Preview") {
                    if preview != nil {
                        endPreview()
                    } else if let session = previewTarget, session.preview(rule, in: store) {
                        preview = session
                        validation = nil
                    } else {
                        validation = "Can’t preview this page. Check the site and the 100 KB CSS limit."
                    }
                }.disabled(preview == nil && previewTarget == nil)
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
        .onChange(of: rule) {
            endPreview(); validation = nil
        }
        .onChange(of: store.preferences.transparentWebContent) { endPreview() }
        .onDisappear { endPreview() }
        .task(id: preview?.document) {
            guard let session = preview else { return }
            while !Task.isCancelled && preview === session {
                guard session.current(in: store) else { endPreview(); return }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        .background { SettingsBackdrop(themeColor: store.space.themeColor).ignoresSafeArea() }
    }

    private func endPreview() {
        preview?.stop()
        preview = nil
    }
}

struct HiddenSiteElements: View {
    let elements: [SiteElementPath]
    let restore: (SiteElementPath) -> Void

    var body: some View {
        DisclosureGroup("Hidden elements (\(elements.count))") {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(elements.enumerated()), id: \.element) { index, element in
                        HStack {
                            Text("\(index + 1). \(element.label)").lineLimit(1)
                            Text(element.selector).lineLimit(1).truncationMode(.head)
                                .font(.caption.monospaced()).foregroundStyle(.secondary).help(element.selector)
                            Spacer()
                            Button("Restore") { restore(element) }
                                .accessibilityLabel("Restore \(element.label) \(index + 1)")
                        }
                    }
                }
            }.frame(height: min(100, CGFloat(elements.count) * 32))
        }
        .font(.callout)
    }
}

private struct SiteScriptSettings: View {
    @ObservedObject var store: AvenStore
    @State private var script: SiteScriptKey?

    var body: some View {
        if let profile = store.siteScriptProfile {
            let entries = store.siteScripts.list(profile: profile.id)
            HStack {
                Text("Local JavaScript · \(profile.name)").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Menu("Site Scripts") {
                    if let current = store.currentSiteScript {
                        Button("Edit Current Site…") { script = current }
                        Divider()
                    }
                    ForEach(entries, id: \.key) { entry in
                        Button {
                            script = entry.key
                        } label: {
                            Text(verbatim: entry.key.origin + (entry.enabled ? " · Enabled until quit" : " · Off"))
                        }
                    }
                }
                .fixedSize().disabled(entries.isEmpty && store.currentSiteScript == nil)
            }
            .sheet(item: $script) { SiteScriptEditor(store: store, key: $0) }
        }
    }
}
