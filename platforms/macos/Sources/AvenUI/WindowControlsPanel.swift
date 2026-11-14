import AppKit
import SwiftUI

struct WindowControlsPanel<Background: View>: View {
    static var height: CGFloat { 32 }
    static var compactWidth: CGFloat { 82 }

    let background: Background
    var compact = false
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let height = compact ? ReaderView.toolbarHeight : Self.height
        ZStack(alignment: .topLeading) {
            if revealed {
                HStack {
                    WindowControls().frame(width: 71, height: 28)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 6).frame(maxWidth: compact ? Self.compactWidth : .infinity)
                .frame(height: height)
                .background(background)
                .transition(reduceMotion ? .opacity : .move(edge: .top))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: height, alignment: .top)
        .background(
            WindowHoverRegion(region: .topPanel(revealed: revealed)) { inside in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { revealed = inside }
            }
        )
        .allowsHitTesting(revealed)
        .accessibilityElement(children: .contain).accessibilityLabel("Window Controls")
        .accessibilityHidden(!revealed)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            revealed = false
        }
    }
}
