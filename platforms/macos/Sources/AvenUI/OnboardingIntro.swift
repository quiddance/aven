import SwiftUI

struct OnboardingIntro: View {
    let start: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Aven").font(.system(size: 25, weight: .semibold))
                Spacer()
                Text("Make room\nfor your web.")
                    .font(.system(size: 46, weight: .regular, design: .serif))
                    .tracking(-1.2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Your spaces. Your pace.")
                    .font(.system(size: 15)).foregroundStyle(OnboardingStyle.secondary).padding(.top, 16)
                Button(action: start) {
                    HStack(spacing: 18) {
                        Text("Get Started")
                        Image(avenSymbol: "arrow.right", size: 14).accessibilityHidden(true)
                    }
                }.onboardingPrimary().keyboardShortcut(.defaultAction).padding(.top, 30)
                Spacer()
            }.padding(.leading, 48).padding(.vertical, 38).frame(width: 352, alignment: .leading)
            OnboardingArtwork(name: "App").padding(34)
                .scaleEffect(arrived || reduceMotion ? 1 : 0.96)
                .offset(y: arrived || reduceMotion ? 0 : 16)
                .opacity(arrived || reduceMotion ? 1 : 0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onboardingSurface()
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7)) { arrived = true } }
    }
}
