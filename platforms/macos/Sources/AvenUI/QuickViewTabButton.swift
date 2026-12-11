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
    let tabID: UUID
    var cornerBadge = false

    var body: some View {
        if let session = coordinator.quickView(for: tabID) {
            QuickViewFaviconButton(session: session, cornerBadge: cornerBadge) { coordinator.focusQuickView(session) }
        }
    }
}

private struct QuickViewFaviconButton: View {
    @ObservedObject var session: GlanceSession
    let cornerBadge: Bool
    let focus: () -> Void

    var body: some View {
        Button(action: focus) {
            Group {
                if let favicon = session.page?.favicon {
                    Image(nsImage: favicon).resizable().scaledToFit()
                } else {
                    Image(avenSymbol: "globe").foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(24)))
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(cornerBadge ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.primary.opacity(0.08)))
        }
        .overlay {
            if cornerBadge {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.22), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .help("Focus Quick View")
        .accessibilityLabel("Focus Quick View")
        .accessibilityValue(session.record.title)
        .accessibilityIdentifier("quick-view-tab-button")
        .padding(.trailing, cornerBadge ? 0 : 6)
    }

}
