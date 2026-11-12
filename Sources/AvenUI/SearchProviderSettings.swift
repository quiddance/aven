import AvenKit
import SwiftUI

struct SearchProviderSettings: View {
    @ObservedObject var store: AvenStore
    let profileID: UUID
    @State private var name = ""
    @State private var queryURL = ""

    private var provider: SearchProvider? { SearchProvider(name: name, queryURL: queryURL) }
    private var duplicate: Bool {
        store.profilePreferences(profileID).searchProviders.contains {
            $0.name.compare(
                name.trimmingCharacters(in: .whitespacesAndNewlines),
                options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    var body: some View {
        SettingsGroup("Command bar search providers") {
            Text("Type a provider’s name in the command bar, then press Tab to search with it.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(store.profilePreferences(profileID).searchProviders) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                        Text(item.queryURL).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button {
                        AvenPrompt(
                            title: "Remove “\(item.name)”?",
                            message: "Its saved search address will be removed from this profile’s command bar.",
                            accept: "Remove Provider", destructive: true
                        ).confirm {
                            store.updateProfilePreferences(profileID) {
                                $0.searchProviders.removeAll { $0.id == item.id }
                            }
                        }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .accessibilityLabel("Remove \(item.name)")
                }
                Divider()
            }
            TextField("Provider name (for example, YouTube)", text: $name)
                .textFieldStyle(.roundedBorder).accessibilityLabel("Provider name")
            TextField("Query URL", text: $queryURL)
                .textFieldStyle(.roundedBorder).accessibilityLabel("Provider query URL")
            Text(
                "Use {query} or %s where the search text goes, for example `https://www.youtube.com/results?search_query={query}`."
            )
            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if duplicate {
                Text("A provider with this name already exists.").font(.caption).foregroundStyle(.red)
            } else if !queryURL.isEmpty && provider == nil {
                Text("Enter a name and an HTTP or HTTPS query URL with {query} in its path or query.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Add Provider") {
                guard let provider, !duplicate else { return }
                store.updateProfilePreferences(profileID) { $0.searchProviders.append(provider) }
                name = ""
                queryURL = ""
            }.disabled(provider == nil || duplicate)
        }
    }
}
