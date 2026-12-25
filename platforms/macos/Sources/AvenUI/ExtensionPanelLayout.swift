import AvenBridge
import AvenKit
import SwiftUI

struct ExtensionPanelMetrics {
    let stacked: Bool
    let limit: CGFloat
    let length: CGFloat

    init(size: CGSize, width: CGFloat, height: CGFloat) {
        stacked = size.width < 560
        limit = max(0, min(600, stacked ? size.height - 200 : size.width - 300))
        length = min(limit, max(220, stacked ? height : width))
    }
}

struct ExtensionPanelLayout<Content: View>: View {
    @ObservedObject var store: AvenStore
    @ViewBuilder let content: Content
    @State private var width: CGFloat = 340
    @State private var height: CGFloat = 280
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let metrics = ExtensionPanelMetrics(size: geometry.size, width: width, height: height)
            let stacked = metrics.stacked
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let delta = stacked ? drag.height : drag.width
            let length = min(metrics.limit, max(220, metrics.length - delta))
            layout {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let panel = store.extensionPanel, !panel.view.closed {
                    divider(metrics)
                    ExtensionPanelContent(name: panel.name, view: panel.view) {
                        store.closeExtensionPanel(focus: true)
                    }
                    .id(ObjectIdentifier(panel.view))
                    .frame(width: stacked ? nil : length, height: stacked ? length : nil)
                    .clipped()
                    .transition(.identity)
                }
            }
            .onChange(of: store.extensionPanelTarget) { store.reconcileExtensionPanel() }
        }
    }

    private func divider(_ metrics: ExtensionPanelMetrics) -> some View {
        let stacked = metrics.stacked
        func adjust(_ delta: CGFloat) {
            let next = min(metrics.limit, max(220, metrics.length + delta))
            if stacked { height = next } else { width = next }
        }
        return Rectangle().fill(.primary.opacity(drag == .zero ? 0.07 : 0.18))
            .frame(width: stacked ? nil : 6, height: stacked ? 6 : nil)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { adjust(stacked ? -$0.translation.height : -$0.translation.width) }
            )
            .accessibilityLabel("Resize extension panel")
            .accessibilityValue("\(Int(metrics.length)) points")
            .accessibilityAdjustableAction { adjust($0 == .increment ? 20 : -20) }
            .focusable()
            .onMoveCommand { direction in
                switch (stacked, direction) {
                case (true, .up), (false, .left): adjust(20)
                case (true, .down), (false, .right): adjust(-20)
                default: break
                }
            }
    }
}

struct ExtensionPanelContent: View {
    let name: String
    let view: AVExtensionPopup
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(avenSymbol: "puzzlepiece.extension", size: 14).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button(action: close) { Image(avenSymbol: "xmark", size: 12, weight: .medium) }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .help("Close extension panel")
                    .accessibilityLabel("Close extension panel")
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(height: 38)
            Divider()
            ExtensionPopupHost(popup: view).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: BrowserShape.cornerRadius))
    }
}
