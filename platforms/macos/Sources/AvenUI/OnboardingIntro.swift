import AppKit
import SwiftUI

struct OnboardingIntro: View {
    let start: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()
    private let ink = Color(red: 0.075, green: 0.12, blue: 0.27)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = reduceMotion ? 1.8 : max(0, context.date.timeIntervalSince(startedAt))
            ZStack {
                lightField(at: time)
                    .accessibilityHidden(true)
                VStack(spacing: 19) {
                    wordmark(at: time)
                    slogan.opacity(reveal(time, after: 1.04))
                    Button(action: start) {
                        HStack(spacing: 9) {
                            Text("Start").font(.headline)
                            Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 17)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .tint(ink)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(32)
            }
        }
        .clipped()
    }

    private func wordmark(at time: Double) -> some View {
        VStack(spacing: 5) {
            if let icon = avenIcon("ivory") ?? NSApp.applicationIconImage {
                let arrival = reveal(time, after: 0.04)
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .scaleEffect(0.9 + 0.1 * arrival)
                    .opacity(arrival)
                    .padding(.bottom, 9)
                    .shadow(color: ink.opacity(0.17), radius: 14, y: 7)
            }
            HStack(spacing: -5) {
                ForEach(Array("Aven".enumerated()), id: \.offset) { index, letter in
                    revealedText(String(letter), at: time, after: 0.45 + Double(index) * 0.13)
                }
            }
            .font(.system(size: 91, weight: .bold))
        }
        .foregroundStyle(ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Aven")
        .accessibilityAddTraits(.isHeader)
    }

    private var slogan: some View {
        let emphasis = Text("at home")
            .font(.system(size: 25, weight: .semibold, design: .serif).italic())
            .foregroundColor(Color(red: 0.24, green: 0.23, blue: 0.62))
        return VStack(spacing: 2) {
            Text("Make yourself \(emphasis)")
            Text("on the web.")
        }
        .font(.system(size: 25, weight: .medium))
        .foregroundStyle(ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Make yourself at home on the web.")
    }

    private func revealedText(_ title: String, at time: Double, after delay: Double) -> some View {
        let progress = reveal(time, after: delay)
        return Text(title)
            .opacity(progress)
            .blur(radius: 11 * (1 - progress))
            .offset(x: 15 * (1 - progress), y: 13 * (1 - progress))
    }

    private func lightField(at time: Double) -> some View {
        let phase = time * 2 * .pi / 13
        return Canvas { context, size in
            let field = Path(CGRect(origin: .zero, size: size))
            let base = Gradient(colors: [
                Color(red: 0.26, green: 0.39, blue: 0.98),
                Color(red: 0.49, green: 0.70, blue: 0.99),
                Color(red: 0.72, green: 0.89, blue: 1),
            ])
            context.fill(
                field,
                with: .linearGradient(base, startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            let blooms: [(Color, Double, Double, Double)] = [
                (Color(red: 0.78, green: 0.58, blue: 1), 0.20 + 0.23 * sin(phase), 0.28 + 0.23 * cos(phase), 0.61),
                (Color(red: 0.32, green: 0.91, blue: 0.87), 0.91 - 0.23 * cos(phase), 0.68 + 0.21 * sin(phase), 0.63),
                (Color(red: 1, green: 0.71, blue: 0.63), 0.16 + 0.18 * cos(phase), 0.96 - 0.18 * sin(phase), 0.50),
                (Color(red: 0.95, green: 0.96, blue: 1), 0.51 + 0.04 * sin(phase), 0.48 + 0.04 * cos(phase), 0.51),
            ]
            for (color, x, y, radius) in blooms {
                context.fill(
                    field,
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: color, location: 0),
                            .init(color: color.opacity(0.82), location: 0.22),
                            .init(color: color.opacity(0.22), location: 0.65),
                            .init(color: color.opacity(0), location: 1),
                        ]),
                        center: CGPoint(x: x * size.width, y: y * size.height),
                        startRadius: 0, endRadius: radius * size.width))
            }
        }
    }

    private func reveal(_ time: Double, after delay: Double) -> Double {
        let progress = min(1, max(0, (time - delay) / 0.75))
        return 1 - pow(1 - progress, 3)
    }
}
