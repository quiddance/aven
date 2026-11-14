import AppKit
import SwiftUI

private struct QuickViewCoordinatorKey: EnvironmentKey {
    static let defaultValue: GlanceCoordinator? = nil
}

extension EnvironmentValues {
    var quickViewCoordinator: GlanceCoordinator? {
        get { self[QuickViewCoordinatorKey.self] }
        set { self[QuickViewCoordinatorKey.self] = newValue }
    }
}

struct QuickViewTabButton: View {
    @ObservedObject var coordinator: GlanceCoordinator
    let selected: Bool

    var body: some View {
        if selected, let session = coordinator.quickView, session.sourceID == nil {
            QuickViewFaviconButton(session: session)
        }
    }
}

private struct QuickViewFaviconButton: View {
    @ObservedObject var session: GlanceSession

    var body: some View {
        Button {
            session.page?.focus()
        } label: {
            Group {
                if let favicon = session.page?.favicon {
                    Image(nsImage: favicon).resizable().scaledToFit()
                } else {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(24)))
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .help("Focus Quick View")
        .accessibilityLabel("Focus Quick View")
        .accessibilityValue(session.record.title)
        .accessibilityIdentifier("quick-view-tab-button")
        .disabled(session.page == nil)
        .padding(.trailing, 6)
    }

}
