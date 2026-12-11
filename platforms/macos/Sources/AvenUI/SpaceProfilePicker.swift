import AvenCore
import SwiftUI

struct SpaceProfilePicker: View {
    let profiles: [AvenProfile]
    @Binding var profileID: UUID?
    @Binding var newProfile: AvenProfile
    let submit: () -> Void

    private var creating: Bool { profileID == newProfile.id }
    private var selected: AvenProfile? { creating ? newProfile : profiles.first { $0.id == profileID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Menu {
                Picker("Profile", selection: $profileID) {
                    ForEach(profiles) { profile in
                        Label {
                            Text(profile.name)
                        } icon: {
                            SpaceIcon(symbol: profile.icon ?? "person.crop.circle.fill")
                        }
                        .tag(Optional(profile.id))
                    }
                    if profiles.isEmpty { Text("Use Space name").tag(Optional<UUID>.none) }
                    Divider()
                    Label("New Profile…", avenSymbol: "plus").tag(Optional(newProfile.id))
                }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 8) {
                    Text("Profile").foregroundStyle(Color.primary.opacity(0.72))
                    Spacer()
                    SpaceIcon(symbol: selected?.icon ?? "person.crop.circle.fill")
                    Text(creating ? "New Profile" : selected?.name ?? "New profile for this Space").lineLimit(1)
                    Image(avenSymbol: "chevron.down", size: 10)
                }.font(.system(size: 13)).padding(12)
                    .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
            }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .row))
                .accessibilityLabel("Profile")
                .accessibilityValue(creating ? "New Profile" : selected?.name ?? "New profile for this Space")

            if creating {
                CreationIdentity(
                    name: $newProfile.name, symbol: newProfile.icon ?? "person.crop.circle.fill",
                    label: "Profile name", submit: submit)
                DisclosureGroup("Profile icon") {
                    SpaceIconPicker(
                        symbol: Binding(
                            get: { newProfile.icon ?? "person.crop.circle.fill" },
                            set: { newProfile.icon = $0 })
                    ).padding(.top, 12)
                }
                Text("Created together with this Space.").font(.caption).foregroundStyle(Color.primary.opacity(0.72))
            } else if profiles.isEmpty {
                Text("A new profile will be created because the existing profiles belong to private Spaces.")
                    .font(.callout).foregroundStyle(Color.primary.opacity(0.72))
            }
        }
    }
}
