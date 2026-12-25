import AvenCore
import AvenKit
import SwiftUI

struct DynamicEssentialSettings: View {
    @ObservedObject var store: AvenStore
    @State private var spaceID: UUID
    init(store: AvenStore) { self.store = store; _spaceID = State(initialValue: store.space.id) }
    private var preferences: DynamicEssentialPreferences { store.dynamicEssentialPreferences(inSpace: spaceID) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                EssentialSharingSettings(store: store)
                Picker("Preview settings for", selection: $spaceID) {
                    ForEach(store.presentationWorkspace.spaces) { Text($0.name).tag($0.id) }
                }
                Text(
                    "Previews and badges use the selected Space’s profile, even when Essentials are shared."
                )
                .font(.callout).foregroundStyle(Color.primary.opacity(0.72))
                if store.isSpaceLocked(spaceID) {
                    Text("Unlock this Space to manage its previews.").foregroundStyle(.secondary)
                }
                GroupBox("Previews") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Show previews when hovering Essentials", isOn: preference(\.enabled))
                        Toggle("Update previews in the background", isOn: preference(\.automaticRefresh))
                        Toggle("Show a badge for available preview items", isOn: preference(\.badges))
                        Picker("Refresh every", selection: preference(\.refreshMinutes)) {
                            ForEach([1, 5, 15, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                        }.disabled(!preferences.automaticRefresh)
                        Text(
                            "Add a supported site to Essentials and sign in normally. Previews use this Space’s profile and signed-in account, stay on this device, and are kept only for this Aven session."
                        )
                        .font(.callout).foregroundStyle(Color.primary.opacity(0.72))
                    }.padding(8)
                }.disabled(store.isSpaceLocked(spaceID))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Services").font(.headline).padding(.bottom, 10)
                    ForEach(EssentialService.allCases) { service in
                        Toggle(
                            isOn: Binding(
                                get: { !preferences.disabledServices.contains(service) },
                                set: { enabled in
                                    store.updateDynamicEssentialPreferences(inSpace: spaceID) {
                                        if enabled {
                                            $0.disabledServices.remove(service)
                                        } else {
                                            $0.disabledServices.insert(service)
                                        }
                                    }
                                }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(service.name)
                                Text(service.heading).font(.callout).foregroundStyle(Color.primary.opacity(0.72))
                            }
                        }.padding(.vertical, 10)
                        if service != EssentialService.allCases.last { Divider() }
                    }
                }.disabled(!preferences.enabled || store.isSpaceLocked(spaceID))
                Text(
                    "Right-click an Essential and choose Customize Preview to change its view, item limit or account address. Music previews use the open player. A service may need to be opened again when its sign-in expires or its page changes."
                )
                .font(.callout).foregroundStyle(Color.primary.opacity(0.72))
            }.settingsPaneInsets()
        }
        .onChange(of: store.presentationWorkspace.spaces.map(\.id)) { _, ids in
            if !ids.contains(spaceID), let first = ids.first { spaceID = first }
        }
    }
    private func preference<Value>(_ key: WritableKeyPath<DynamicEssentialPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { preferences[keyPath: key] },
            set: { value in
                store.updateDynamicEssentialPreferences(inSpace: spaceID) { $0[keyPath: key] = value }
            })
    }
}

struct EssentialSharingSettings: View {
    @ObservedObject var store: AvenStore

    private var explanation: String {
        if store.isPrivate || store.isTabWindow || store.space.protection != nil {
            return "Switch to a regular Space to change sharing. Protected Spaces keep their own Essentials."
        }
        if store.workspace.sharesEssentials {
            return "Each Space uses its own profile. Turning this off restores local grids and keeps new items in Pins."
        }
        if !store.canToggleSharedEssentials {
            return "Sharing requires up to 12 web shortcuts. Move other Essentials to Pins first."
        }
        return "Use the grid from “\(store.space.name)” in all regular Spaces, each with its own profile. "
            + "Other grids move to Pins until you turn sharing off."
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(
                    "Share Essentials across Spaces",
                    isOn: Binding(get: { store.workspace.sharesEssentials }, set: store.setSharedEssentials)
                )
                .toggleStyle(.switch)
                .disabled(!store.canToggleSharedEssentials)
                .accessibilityHint(explanation)
                Text(explanation)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }
}
