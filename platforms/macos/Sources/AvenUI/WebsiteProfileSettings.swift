import AvenKit
import SwiftUI

struct WebsiteProfileSettings: View {
    @ObservedObject var store: AvenStore
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var profileID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Website Profiles").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Open a website with a specific profile in any Space. Rules match the exact host.")
                    .foregroundStyle(.secondary)
            }
            SettingsGroup {
                HStack(spacing: 10) {
                    TextField("example.com", text: $host)
                        .accessibilityLabel("Website host")
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Picker("Profile", selection: $profileID) {
                        ForEach(regularProfiles) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                    Button("Add", action: add).disabled(
                        !store.presentationWorkspace.canAddWebsiteRule(host, profile: profileID)
                    )
                }
            }
            ScrollView {
                let rules = store.presentationWorkspace.websiteProfiles ?? [:]
                let hosts = rules.keys.sorted()
                VStack(spacing: 0) {
                    if rules.isEmpty {
                        Text("No website profiles assigned").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100)
                    }
                    ForEach(hosts, id: \.self) { host in
                        HStack {
                            Text(host).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Picker(
                                "Profile for \(host)",
                                selection: Binding(
                                    get: { store.presentationWorkspace.websiteProfiles?[host] },
                                    set: { store.setWebsiteProfile($0, for: host) })
                            ) {
                                ForEach(regularProfiles) { Text($0.name).tag(Optional($0.id)) }
                            }
                            .labelsHidden()
                            .frame(width: 160)
                            Button {
                                store.setWebsiteProfile(nil, for: host)
                            } label: {
                                Image(avenSymbol: "minus.circle")
                            }
                            .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                            .accessibilityLabel("Remove rule for \(host)")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        if host != hosts.last { Divider().padding(.horizontal, 12) }
                    }
                }
            }
            .settingsSurface()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 580, height: 430)
        .background { SettingsBackdrop(themeColor: store.space.themeColor).ignoresSafeArea() }
        .onAppear { profileID = regularProfiles.first(where: { $0.id == store.space.profileID })?.id ?? regularProfiles.first?.id }
    }

    private var regularProfiles: [AvenProfile] {
        store.presentationWorkspace.profiles.filter { store.presentationWorkspace.protectedSpace(forProfile: $0.id) == nil }
    }

    private func add() {
        guard let profileID, store.setWebsiteProfile(profileID, for: host) else { return }
        host = ""
    }
}
