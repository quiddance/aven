import AppKit
import AvenKit
import SwiftUI

enum OnboardingStyle {
    static let ivory = Color(red: 0.96, green: 0.94, blue: 0.90)
    static let paper = Color(red: 1, green: 0.99, blue: 0.96)
    static let graphite = Color(red: 0.14, green: 0.15, blue: 0.16)
    static let secondary = Color(red: 0.39, green: 0.37, blue: 0.34)
    static let line = Color(red: 0.84, green: 0.82, blue: 0.78)
    static let blue = Color(red: 0.10, green: 0.29, blue: 0.90)
    static let warning = Color(red: 0.60, green: 0.28, blue: 0.07)
    static let success = Color(red: 0.17, green: 0.40, blue: 0.25)
    static let heading = Font.system(size: 32, weight: .regular, design: .serif)
}

struct OnboardingArtwork: View {
    var name = "Folders"
    private static let images = ["App", "Armour", "Folders", "Shield"].reduce(into: [String: NSImage]()) {
        images, name in
        images[name] = OnboardingResources.image(name).flatMap { NSImage(contentsOf: $0) }
    }

    var body: some View {
        if let image = Self.images[name] {
            Image(nsImage: image).resizable().scaledToFit().accessibilityHidden(true)
        }
    }
}

struct OnboardingHeading: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(OnboardingStyle.heading).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty {
                Text(detail).font(.system(size: 13)).foregroundStyle(OnboardingStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct OnboardingReady: View {
    var failure: String?
    var diagnostics: Binding<Bool>? = nil
    let onBack: () -> Void
    let onTour: () -> Void
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                OnboardingArtwork(name: "App")
                    .frame(width: diagnostics == nil ? 280 : 210)
                    .padding(diagnostics == nil ? 30 : 24)
                VStack(alignment: .leading, spacing: 18) {
                    if let diagnostics {
                        OnboardingHeading(title: "Make yourself at home.", detail: "Aven is ready for you.")
                        HStack(spacing: 14) {
                            tourPrompt
                            exploreButton
                        }
                        diagnosticsChoice(diagnostics)
                    } else {
                        OnboardingHeading(title: "Make yourself\nat home.", detail: "Aven is ready for you.")
                        tourPrompt
                        exploreButton
                    }
                    if let failure {
                        Text(failure).font(.system(size: 12)).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 32)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Button("Back", action: onBack).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Start Browsing", action: onFinish).onboardingPrimary().keyboardShortcut(.defaultAction)
            }.onboardingButtons().padding(.horizontal, 26).padding(.vertical, 16)
        }.onboardingSurface()
    }

    private var tourPrompt: some View {
        Text("Want a quick look around?").font(.system(size: 14)).foregroundStyle(OnboardingStyle.secondary)
    }

    private var exploreButton: some View {
        Button("Explore Aven", action: onTour).onboardingButtons()
    }

    private func diagnosticsChoice(_ choice: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DiagnosticsSwitch(isOn: choice, hintColor: OnboardingStyle.secondary)
                .tint(OnboardingStyle.blue)
            Divider()
            DiagnosticsSummary(
                secondaryColor: OnboardingStyle.secondary,
                sharingColor: OnboardingStyle.blue, privacyColor: OnboardingStyle.success)
        }
        .padding(16)
        .background(OnboardingStyle.paper.opacity(0.65), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(OnboardingStyle.line, lineWidth: 0.8) }
    }
}

struct OnboardingButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).frame(minHeight: 36)
            .foregroundStyle(primary ? OnboardingStyle.paper : OnboardingStyle.graphite)
            .background(
                primary ? OnboardingStyle.graphite : OnboardingStyle.graphite.opacity(hovered ? 0.10 : 0.055),
                in: .rect(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(
                    focused ? OnboardingStyle.blue : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 10))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.36)
            .onHover { hovered = $0 }
    }
}

struct OnboardingChoiceStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isFocused) private var focused
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                selected ? OnboardingStyle.paper : OnboardingStyle.paper.opacity(hovered ? 0.8 : 0.35),
                in: .rect(cornerRadius: 12)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(
                    selected || focused ? OnboardingStyle.blue : OnboardingStyle.line,
                    lineWidth: selected || focused ? 1.5 : 0.7)
            }
            .contentShape(.rect(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .onHover { hovered = $0 }
    }
}

extension View {
    func onboardingSurface() -> some View {
        foregroundStyle(OnboardingStyle.graphite)
            .tint(OnboardingStyle.blue)
            .background(OnboardingStyle.ivory)
            .environment(\.colorScheme, .light)
    }

    func onboardingButtons() -> some View { buttonStyle(OnboardingButtonStyle()) }

    func onboardingPrimary() -> some View { buttonStyle(OnboardingButtonStyle(primary: true)) }

    func onboardingCheckboxTile(selected: Bool) -> some View {
        background(
            selected ? OnboardingStyle.paper : OnboardingStyle.paper.opacity(0.3),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(
                selected ? OnboardingStyle.blue.opacity(0.6) : OnboardingStyle.line, lineWidth: 0.8)
        }
        .accessibilityElement(children: .contain)
    }
}
