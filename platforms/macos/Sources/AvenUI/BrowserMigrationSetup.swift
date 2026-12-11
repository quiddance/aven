import AppKit
import AvenKit
import SwiftUI

struct BrowserMigrationSetup: View {
    let step: BrowserMigrationStep
    @Binding var options: BrowserMigrationOptions
    let isDefault: Bool
    let defaultAvailable: Bool
    var cancelTitle = "Cancel"
    let onMakeDefault: () -> Void
    let onBack: () -> Void
    let onCancel: () -> Void
    let onNext: () -> Void
    @AccessibilityFocusState private var headingFocused: Bool

    private var title: String {
        switch step {
        case .blocking: "Less noise.\nMore web."
        case .defaultBrowser: "Open links\nin Aven."
        case .search: "Find your\nway."
        default: "Set up Aven"
        }
    }

    private var subtitle: String {
        switch step {
        case .blocking: "Choose what Aven blocks."
        case .defaultBrowser: "Your browser, wherever a link takes you."
        case .search: "Choose your search engine."
        default: "Make Aven yours."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Aven").font(.system(size: 18, weight: .semibold))
                    Spacer(minLength: 0)
                    OnboardingHeading(title: title, detail: subtitle).accessibilityFocused($headingFocused)
                    OnboardingArtwork(name: step == .blocking ? "Shield" : "App").frame(height: 190)
                    Spacer(minLength: 0)
                }.padding(30).frame(width: 292)
                Rectangle().fill(OnboardingStyle.line).frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch step {
                        case .blocking:
                            Text("Built-in protection").font(.system(size: 17, weight: .semibold))
                            blockingToggle(
                                "Block ads", detail: "A quieter page.",
                                symbol: "shield.lefthalf.filled", value: $options.blockAds)
                            blockingToggle(
                                "Block trackers", detail: "Less cross-site tracking.",
                                symbol: "hand.raised", value: $options.blockTrackers)
                            DisclosureGroup("About blocking") {
                                Text(
                                    "Uses Aven’s filter lists across profiles. Site exceptions are kept. Choices save at the end of setup."
                                )
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                            }.font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                        case .defaultBrowser:
                            Label(
                                isDefault ? "Aven is your default" : "Make yourself at home",
                                avenSymbol: isDefault ? "checkmark.circle.fill" : "globe"
                            )
                            .font(.system(size: 17, weight: .semibold))
                            Text(
                                isDefault
                                    ? "You’re all set for links from other apps."
                                    : "Open links from mail, messages and other apps here."
                            )
                            .font(.system(size: 14)).foregroundStyle(OnboardingStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            if !isDefault {
                                Button("Make Aven Default…", action: onMakeDefault)
                                    .onboardingPrimary().disabled(!defaultAvailable)
                                Text(
                                    defaultAvailable
                                        ? "macOS will ask you to confirm." : "Available in the full Aven app."
                                )
                                .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                            }
                        case .search:
                            Text("Search with").font(.system(size: 17, weight: .semibold))
                            Picker("Default search engine", selection: $options.searchEngine) {
                                ForEach(SearchEngine.allCases) { engine in
                                    HStack(spacing: 12) {
                                        SearchEngineIcon(engine: engine)
                                        Text(engine.rawValue).font(.system(size: 14, weight: .medium))
                                        Spacer()
                                        Text(engine.keyword).font(.system(size: 12)).foregroundStyle(
                                            OnboardingStyle.secondary)
                                    }.tag(engine).padding(.vertical, 8)
                                }
                            }.pickerStyle(.radioGroup).labelsHidden()
                            DisclosureGroup("Where this applies") {
                                Text(
                                    "Applies to your current profile and profiles created during onboarding. Save and Continue saves search and blocking choices. Change them anytime in Settings."
                                )
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                            }.font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                        default: EmptyView()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(32)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(minHeight: 0, maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                Button("Back", action: onBack).keyboardShortcut(.cancelAction)
                Spacer()
                Button(cancelTitle, action: onCancel)
                Button(
                    step == .search
                        ? "Save and Continue" : step == .defaultBrowser && !isDefault ? "Not Now" : "Continue",
                    action: onNext
                )
                .onboardingPrimary().keyboardShortcut(.defaultAction)
            }.onboardingButtons().padding(.horizontal, 26).padding(.vertical, 16)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onboardingSurface().onAppear { headingFocused = true }
    }

    private func blockingToggle(_ title: String, detail: String, symbol: String, value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            HStack(spacing: 12) {
                Image(avenSymbol: symbol, size: 22).foregroundStyle(OnboardingStyle.blue).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(detail).font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).accessibilityLabel(title).accessibilityHint(detail).padding(.vertical, 12)
    }
}

struct SearchEngineIcon: View {
    let engine: SearchEngine

    var body: some View {
        AvenIconShape(
            commands: SearchEngineArtwork.commands(for: engine)
                ?? AvenIconCatalog.commands(for: "magnifyingglass") ?? []
        ).fill(.primary).frame(width: 20, height: 20).accessibilityHidden(true)
    }
}

extension LocalBrowserImport.Category {
    var migrationSymbol: String {
        switch self {
        case .spaces: "rectangle.on.rectangle"
        case .bookmarks: "bookmark.fill"
        case .history: "clock"
        case .passwords: "key"
        case .cookies: "globe"
        case .extensions: "puzzlepiece.extension"
        }
    }
}

struct BrowserMigrationProgressView: View {
    let source: String
    let progress: BrowserImportProgress
    var setupOnly = false
    @AccessibilityFocusState private var headingFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Aven").font(.system(size: 18, weight: .semibold))
                    Spacer(minLength: 0)
                    OnboardingHeading(
                        title: setupOnly ? "A few finishing touches." : "Making the move.",
                        detail: setupOnly ? "Saving your preferences." : "From \(source). Your Aven data stays."
                    )
                    .accessibilityFocused($headingFocused)
                    OnboardingArtwork(name: setupOnly ? "App" : "Folders").frame(height: 190)
                    Spacer(minLength: 0)
                }.padding(30).frame(width: 292)
                Rectangle().fill(OnboardingStyle.line).frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(setupOnly ? "Setting up Aven" : "Moving your browser data")
                            .font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        ForEach(progress.rows) { row in
                            HStack(spacing: 12) {
                                Group {
                                    if row.active {
                                        ProgressView().controlSize(.small)
                                            .accessibilityLabel("\(row.id.title): \(status(row))")
                                    } else {
                                        Image(
                                            avenSymbol: row.complete
                                                ? (row.failures > 0
                                                    ? "exclamationmark.triangle" : "checkmark.circle.fill")
                                                : "circle", size: 18
                                        )
                                        .foregroundStyle(
                                            row.complete
                                                ? (row.failures > 0 ? OnboardingStyle.warning : OnboardingStyle.blue)
                                                : OnboardingStyle.secondary
                                        )
                                        .accessibilityHidden(true)
                                    }
                                }.frame(width: 22)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.id.title).font(.system(size: 14, weight: .medium))
                                    Text(status(row)).font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }.padding(.vertical, 9).accessibilityElement(children: .combine)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(32)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(minHeight: 0, maxHeight: .infinity)
            Divider()
            HStack {
                Label(setupOnly ? "Saving setup…" : "Keep Aven open until this finishes.", avenSymbol: "lock")
                    .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                Spacer()
            }.padding(.horizontal, 28).frame(height: 68)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onboardingSurface().onAppear { headingFocused = true }
    }

    private func status(_ row: BrowserImportProgress.Row) -> String {
        if row.authorizing { return "Waiting for macOS approval…" }
        if row.active {
            if row.id == .setup { return "Saving preferences…" }
            return row.id == .category(.extensions) ? "Installing; approval may be requested…" : "Copying…"
        }
        if row.complete { return row.failures > 0 ? "Finished with issues" : "Done" }
        return row.finished > 0 ? "\(row.finished) of \(row.total) finished" : "Waiting"
    }
}
