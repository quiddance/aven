import AvenCore
import AvenKit
import SwiftUI

struct SidebarFeedback: View {
    @ObservedObject var store: AvenStore
    let open: () -> Void
    @AppStorage private var dismissed: Bool

    init(store: AvenStore, defaults: UserDefaults = .standard, open: @escaping () -> Void) {
        self.store = store
        self.open = open
        _dismissed = AppStorage(wrappedValue: false, PublicFeedback.sidebarDismissalKey, store: defaults)
    }

    var body: some View {
        if PublicFeedback.showsSidebarRow(
            dismissed: dismissed, hasSpaceSidebar: store.hasSpaceSidebar, protectedSpace: store.space.protection != nil
        ) {
            HStack(spacing: 2) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        Image(avenSymbol: "character.bubble", size: 14).accessibilityHidden(true)
                        Text("Send Feedback").font(.system(size: 12, weight: .medium)).lineLimit(1)
                    }
                    .padding(.leading, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 30)
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .help("Send Feedback…")
                .accessibilityIdentifier("sidebar-send-feedback")

                Button(action: dismiss) {
                    Image(avenSymbol: "xmark", size: 10, weight: .medium)
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(26), radius: 6))
                .accessibilityLabel("Permanently hide feedback in the sidebar")
                .accessibilityHint("Send Feedback stays in Help and About Aven.")
                .help("Permanently hide this row. Send Feedback stays in Help and About Aven.")
                .accessibilityIdentifier("sidebar-dismiss-feedback")
            }
            .foregroundStyle(.secondary)
            .padding(.trailing, 2)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 8)
        }
    }

    func dismiss() {
        guard !dismissed else { return }
        dismissed = true
        store.showToast("You can still send feedback from Help or About Aven.", symbol: "character.bubble")
    }
}
