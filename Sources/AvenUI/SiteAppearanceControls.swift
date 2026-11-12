import AvenKit
import SwiftUI

struct SiteAppearanceControls: View {
    @ObservedObject var store: AvenStore
    let host: String
    let back: () -> Void
    @State private var editingCSS = false
    @State private var validation: String?

    private var rule: SiteTransparencyRule {
        var rule = store.siteTransparencyRule(for: host) ?? SiteTransparencyRule(host: host)
        rule.host = host
        return rule
    }

    private var features: [SiteCleanupFeature] { store.styleUpdates.catalog.cleanupFeatures(for: host) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                .help("Back").accessibilityLabel("Back to site settings")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Transparency and cleanup").font(.system(size: 13, weight: .semibold))
                    Text(host).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 9) {
                SettingsToggle(
                    "Transparent background",
                    isOn: Binding(
                        get: { store.preferences.transparentWebContent && rule.enabled },
                        set: { value in update { $0.enabled = value } })
                )
                .disabled(!store.preferences.transparentWebContent)
                if !store.preferences.transparentWebContent {
                    Text("Web transparency is off for all sites.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Enable Web Transparency") {
                        store.updatePreferences { $0.transparentWebContent = true }
                    }.font(.system(size: 11, weight: .medium))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
            if features.isEmpty {
                Text("No cleanup options are bundled for this site. You can add your own CSS below.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            } else {
                Text("Cleanup").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(features) { feature in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(feature.title).font(.system(size: 12))
                                    if let detail = feature.detail {
                                        Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                Toggle(
                                    feature.title,
                                    isOn: Binding(
                                        get: {
                                            rule.cleanupEnabled(
                                                feature, defaultEnabled: store.preferences.transparentWebContent)
                                        },
                                        set: { value in update { $0.cleanup[feature.preferenceID] = value } })
                                ).labelsHidden()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 9).padding(.horizontal, 10)
                            if feature.id != features.last?.id { Divider() }
                        }
                    }
                }.frame(height: min(340, CGFloat(features.count) * 66))
            }
            Divider()
            HStack {
                Button("Custom CSS…") { editingCSS = true }
                Spacer()
                Button("Reset") {
                    AvenPrompt.resetSite(host).confirm(in: store.selectedPage?.nativeView.window) {
                        store.removeSiteTransparency(host)
                    }
                }
                .disabled(!store.preferences.siteTransparencyRules.contains { $0.host == host })
            }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 4)
            Text("Changes apply immediately and are saved for this site.")
                .font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 4)
            StyleUpdateControls(updates: store.styleUpdates)
            if let validation { Text(validation).font(.system(size: 11)).foregroundStyle(.red) }
        }
        .toggleStyle(.switch).controlSize(.small)
        .sheet(isPresented: $editingCSS) { SiteTransparencyEditor(store: store, rule: rule) }
    }

    private func update(_ change: (inout SiteTransparencyRule) -> Void) {
        var next = rule
        change(&next)
        do {
            try store.setSiteTransparency(next)
            validation = nil
        } catch {
            validation = "Couldn’t save these site settings."
        }
    }
}
