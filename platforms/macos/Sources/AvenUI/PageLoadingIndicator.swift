import AppKit
import AvenKit
import SwiftUI

struct PageLoadingIndicator: View {
    var progress: Double = 0
    var inset: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageOpacity) private var opacity

    private var fraction: Double? {
        // A full estimate can precede the engine's loading-complete notification.
        progress.isFinite && progress > 0 && progress < 1 ? progress : nil
    }

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: 2.5)
            if let fraction {
                Circle().trim(from: 0, to: fraction)
                    .stroke(.primary.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: fraction)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || opacity == 0)) { time in
                    Circle().trim(from: 0, to: 0.28)
                        .stroke(.primary.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(
                            .degrees(
                                reduceMotion
                                    ? -90
                                    : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1)
                                        / 1.1 * 360))
                }
            }
        }
        .frame(width: 18, height: 18)
        .frame(width: 36, height: 36)
        .background(Color(nsColor: .windowBackgroundColor), in: Circle())
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        .padding(inset)
        .opacity(opacity)
        .allowsHitTesting(false)
        .accessibilityRepresentation {
            if let fraction { ProgressView("Loading page", value: fraction) } else { ProgressView("Loading page") }
        }
    }
}

struct PageStatusControls<Accessory: View>: View {
    let loading: Bool
    var progress: Double = 0
    var load: PageLoadPresentation?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            if load?.loading ?? loading {
                PageLoadingIndicator(progress: load?.progress ?? progress, inset: 0)
            }
            accessory
        }.padding(16)
    }
}
