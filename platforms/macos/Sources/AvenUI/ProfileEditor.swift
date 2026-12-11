import AvenCore
import AvenKit
import SwiftUI

struct ProfileEditor: View {
    let profile: AvenProfile?
    let dismiss: () -> Void
    let save: (String, String?) -> Bool
    @State private var name: String
    @State private var symbol: String
    @State private var failed = false

    init(profile: AvenProfile?, dismiss: @escaping () -> Void, save: @escaping (String, String?) -> Bool) {
        self.profile = profile
        self.dismiss = dismiss
        self.save = save
        _name = State(initialValue: profile?.name ?? "")
        _symbol = State(initialValue: profile?.icon ?? "person.crop.circle.fill")
    }

    var body: some View {
        CreationCard(
            title: profile == nil ? "New Profile" : "Edit Profile",
            subtitle: "Keep sign-ins, history, and extensions separate."
        ) {
            VStack(alignment: .leading, spacing: 20) {
                CreationIdentity(name: $name, symbol: symbol, submit: commit)
                SpaceIconPicker(symbol: $symbol)
                if failed {
                    Text("The profile could not be saved. Try again.").font(.callout).foregroundStyle(.red)
                }
            }
        } footer: {
            HStack(spacing: 8) {
                Spacer()
                CreationButton(title: "Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                CreationButton(title: profile == nil ? "Create Profile" : "Save", primary: true, action: commit)
                    .keyboardShortcut(.defaultAction).disabled(BrowserEditorInput.name(name).isEmpty)
            }
        }
    }

    private func commit() {
        guard !BrowserEditorInput.name(name).isEmpty else { return }
        if save(name, symbol) { dismiss() } else { failed = true }
    }
}
