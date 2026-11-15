#if os(iOS)
    import AvenCore
    import SwiftUI

    @MainActor
    struct MobileOnboarding: View {
        @ObservedObject var store: WebKitWorkspace
        @Environment(\.horizontalSizeClass) private var width
        @Environment(\.dynamicTypeSize) private var typeSize
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @AccessibilityFocusState private var focus: Focus?
        @State private var welcome: Bool
        @State private var progress = OnboardingProgress()
        @State private var importsPresented = false
        @State private var failure: String?

        private enum Focus: Hashable { case heading, failure }

        init(store: WebKitWorkspace) {
            self.store = store
            _welcome = State(initialValue: store.onboardingShowsIntro)
        }

        var body: some View {
            NavigationStack {
                GeometryReader { viewport in
                    ScrollView {
                        content
                            .frame(maxWidth: 760)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 32)
                            .frame(maxWidth: .infinity, minHeight: width == .regular ? viewport.size.height : nil)
                    }
                    .id(welcome ? -1 : progress.index)
                    .transition(.opacity)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { footer }
                .navigationTitle("Getting Started with Aven")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Skip Setup", action: finish)
                            .disabled(importsPresented)
                            .keyboardShortcut(importsPresented ? nil : .cancelAction)
                    }
                }
                .sheet(isPresented: $importsPresented) {
                    UIKitWorkspaceMigration(
                        workspace: store.workspace, recoveryFiles: store.recoveryWorkspaceFiles,
                        commit: store.applyWorkspaceMigration, importHistory: store.importHistory,
                        importCookies: store.importCookies)
                }
            }
            .interactiveDismissDisabled()
        }

        @ViewBuilder private var content: some View {
            if welcome {
                VStack(alignment: .leading, spacing: 16) {
                    if let file = Bundle.main.url(forResource: "ivory", withExtension: "png"),
                        let icon = UIImage(contentsOfFile: file.path)
                    {
                        Image(uiImage: icon).resizable().scaledToFit().frame(width: 72, height: 72)
                            .accessibilityHidden(true)
                    }
                    heading("Make yourself at home on the web.")
                    Text(
                        "Give your work and personal browsing their own Spaces, and keep the pages you return to close."
                    )
                    .foregroundStyle(.primary.opacity(0.76))
                }
                .frame(maxWidth: 460, alignment: .leading)
            } else {
                switch progress.step {
                case .migration:
                    VStack(alignment: .leading, spacing: 16) {
                        stepText(
                            "Bring your browser data",
                            "You can import bookmarks or browsing history from Files, or restore an Aven backup.")
                        Button("Import or Restore from Files", systemImage: "folder") { importsPresented = true }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                    }
                    .frame(maxWidth: 460, alignment: .leading)
                case .tour(let feature):
                    if width == .regular && !typeSize.isAccessibilitySize {
                        HStack(alignment: .center, spacing: 28) {
                            tourText(feature).frame(maxWidth: 300)
                            tourPreview(feature)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            tourText(feature)
                            tourPreview(feature)
                        }
                        .frame(maxWidth: 460)
                    }
                case .finish:
                    stepText("Ready to browse", "Open a tab to search the web or enter an address.")
                        .frame(maxWidth: 460, alignment: .leading)
                }
            }
        }

        private func heading(_ title: String) -> some View {
            Text(title).font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focus, equals: .heading)
                .onAppear { focus = .heading }
        }

        private func stepText(_ title: String, _ description: String) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                heading(title)
                Text(description).foregroundStyle(.primary.opacity(0.76))
                Text("Step \(progress.index + 1) of \(OnboardingProgress.steps.count)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.76))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func tourText(_ feature: OnboardingFeature) -> some View {
            VStack(alignment: .leading, spacing: 16) {
                stepText(
                    feature.title,
                    feature == .glance
                        ? "Open a smaller browser for a quick lookup. Send the page to a Space if you want to keep it."
                        : feature.description)
                Text(instruction(feature)).font(.callout)
            }
        }

        private func tourPreview(_ feature: OnboardingFeature) -> some View {
            OnboardingTourPreview(feature: feature)
                .environment(\.colorScheme, .dark)
                .dynamicTypeSize(.large)
                .fixedSize(horizontal: false, vertical: true)
        }

        private func instruction(_ feature: OnboardingFeature) -> String {
            switch feature {
            case .spaces: "Switch Spaces at the bottom of the sidebar."
            case .pins: "Drag a tab to Essentials or into a pinned folder."
            case .commandBar: "Tap the address to edit it, or choose New Tab to search."
            case .splits: "Choose Add Split in Page Actions."
            case .glance: "Choose New Glance in Page Actions."
            }
        }

        private var footer: some View {
            VStack(spacing: 8) {
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityFocused($focus, equals: .failure)
                        .onAppear { focus = .failure }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        backButton
                        Spacer(minLength: 0)
                        nextButton
                    }
                    VStack(spacing: 8) {
                        nextButton
                        backButton
                    }
                }
                .controlSize(.large)
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }

        @ViewBuilder private var backButton: some View {
            if progress.canGoBack {
                Button("Back") { changeStep { progress.back() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("onboarding-back")
            }
        }

        private var nextButton: some View {
            Button(nextTitle, action: next)
                .buttonStyle(.borderedProminent)
                .disabled(importsPresented)
                .keyboardShortcut(importsPresented ? nil : .defaultAction)
        }

        private var nextTitle: String {
            if welcome { return "Start" }
            if progress.isLast { return "Start Browsing" }
            if case .migration = progress.step { return "Continue to Tour" }
            return "Continue"
        }

        private func changeStep(_ change: () -> Void) {
            failure = nil
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.20), change)
        }

        private func next() {
            if progress.isLast {
                finish()
            } else {
                changeStep {
                    if welcome { welcome = false } else { _ = progress.advance() }
                }
            }
        }

        private func finish() {
            guard !importsPresented else { return }
            do {
                try store.completeOnboarding()
            } catch {
                failure = "Aven couldn’t save setup. Try again."
            }
        }
    }
#endif
