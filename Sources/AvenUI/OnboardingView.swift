import AvenBrowser
import AppKit
import AvenKit
import SwiftUI

enum ImportBrowser: String, CaseIterable, Identifiable {
    case arc = "Arc"
    case zen = "Zen"
    case safari = "Safari"
    case firefox = "Firefox"
    case chrome = "Chrome"
    case other = "Another browser"

    var id: Self { self }

    var bundleIdentifier: String? {
        switch self {
        case .arc: "company.thebrowser.Browser"
        case .zen: "app.zen-browser.zen"
        case .safari: "com.apple.Safari"
        case .firefox: "org.mozilla.firefox"
        case .chrome: "com.google.Chrome"
        case .other: nil
        }
    }

    var exportInstructions: String {
        switch self {
        case .arc:
            "In Arc Settings, open Advanced and choose Export Data. Select the Markdown export to bring over links from your Spaces, including favorites, pins, folders and open tabs."
        case .zen:
            "Open Zen’s bookmark library and export bookmarks to HTML. To bring open tabs too, bookmark them in a folder before exporting."
        case .safari:
            "In Safari, choose File → Export Browsing Data to File and select Bookmarks. Choose the ZIP export or a bookmark HTML file."
        case .firefox:
            "Open Firefox’s bookmark library. In Import and Backup, choose Export Bookmarks to HTML. To include open tabs, bookmark them in a folder first."
        case .chrome:
            "Open Chrome’s Bookmark Manager and choose Export Bookmarks from its menu. To include open tabs, bookmark them in a folder first."
        case .other:
            "Export your bookmarks as an HTML file from your other browser."
        }
    }

    static func installed(using applicationURL: (String) -> URL?) -> [Self: URL] {
        var installed = [Self: URL]()
        for browser in allCases {
            installed[browser] = browser.bundleIdentifier.flatMap(applicationURL)
        }
        return installed
    }
}

struct OnboardingView: View {
    static let windowSize = NSSize(width: 840, height: 540)

    @ObservedObject var store: AvenStore
    let onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = OnboardingProgress()
    @State private var browserIcons: [ImportBrowser: NSImage]?
    @State private var browser: ImportBrowser?
    @State private var migration: WorkspaceMigrationMode?
    @State private var localImport: LocalBrowserImport?
    @State private var checkedCategories = Set<LocalBrowserImport.Category>()
    @State private var importActivity = ImportActivity()
    @State private var importReport: String?
    @State private var failure: String?

    private let background = Color(red: 0.055, green: 0.075, blue: 0.095)
    private let ice = Color(red: 0.67, green: 0.79, blue: 0.98)

    private var step: OnboardingProgress.Step { progress.step }
    private var stepIndex: Int { progress.index }
    private var importing: Bool { importActivity.applying }

    var body: some View {
        ZStack {
            if store.onboardingIntroPresented {
                OnboardingIntro { store.onboardingIntroPresented = false }
                    .transition(.opacity)
            } else {
                setup
                    .transition(.opacity)
            }
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .background(background)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: store.onboardingIntroPresented)
        .onDisappear { importActivity.dismiss() }
        .alert(
            "Aven",
            isPresented: Binding(
                get: { store.error != nil }, set: { if !$0 { store.error = nil } })
        ) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }

    private var setup: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                explanation
                    .frame(width: 292)
                    .frame(maxHeight: .infinity)
                    .background(alignment: .topLeading) {
                        LinearGradient(
                            colors: [ice.opacity(0.09), ice.opacity(0.015)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                Divider()
                rightPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if migration == nil {
                Divider()
                footer
                    .padding(.horizontal, 26)
                    .padding(.vertical, 13)
            }
        }
        .task {
            guard browserIcons == nil else { return }
            let installed = ImportBrowser.installed {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
            }
            browserIcons = installed.mapValues { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        .task(id: browser) { await checkBrowser() }
        .alert(
            "Import Results",
            isPresented: Binding(get: { importReport != nil }, set: { if !$0 { importReport = nil } })
        ) {
            Button("Continue to Tour") { _ = progress.advance() }
            Button("Back to Import", role: .cancel) {}
        } message: {
            Text(importReport ?? "")
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 0) {
            progressIndicator
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 15) {
                switch step {
                case .migration:
                    title(
                        "Bring your browser data",
                        "Choose your browser and bring over the data Aven can read from its local profile."
                    )
                    note("Imports stay on this Mac.", symbol: "lock")
                case .tour(let feature):
                    title(feature.title, feature.description)
                    note(
                        feature.instruction(newTabShortcut: store.shortcuts(for: .newTab).first?.display),
                        symbol: feature.symbol)
                case .finish:
                    title(
                        "Ready to browse",
                        "Your first Space is ready. Start browsing, or make Aven the app that opens your web links."
                    )
                }
            }
            .id(stepIndex)
            .transition(.opacity)
            Spacer(minLength: 24)
            if let failure {
                Label(failure, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: stepIndex)
    }

    private var progressIndicator: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("STEP \(stepIndex + 1) OF \(OnboardingProgress.steps.count)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.5)
            HStack(spacing: 5) {
                ForEach(OnboardingProgress.steps.indices, id: \.self) { index in
                    Capsule()
                        .fill(ice.opacity(index <= stepIndex ? 1 : 0.20))
                        .frame(width: index == stepIndex ? 22 : 10, height: 3)
                }
            }
        }
        .foregroundStyle(ice)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(stepIndex + 1) of \(OnboardingProgress.steps.count)")
    }

    @ViewBuilder private var rightPane: some View {
        if let migration {
            ScrollView {
                WorkspaceMigrationView(store: store, mode: migration, source: browser) { self.migration = nil }
            }
        } else {
            Group {
                switch step {
                case .migration:
                    ScrollView {
                        importChoices
                            .padding(28)
                    }
                case .tour(let feature):
                    OnboardingTourPreview(feature: feature)
                        .padding(24)
                case .finish:
                    defaultBrowserCard
                        .padding(28)
                }
            }
            .id(stepIndex)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: stepIndex)
        }
    }

    private var importChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Where are you coming from?")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("A blue dot marks a browser installed on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            browserChoices
                .disabled(importing)
            importChecklist
            if store.workspaceRestoreScheduled {
                Text("Your backup will be restored the next time Aven opens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var browserChoices: some View {
        let icons = browserIcons ?? [:]
        let browsers = ImportBrowser.allCases
        let ordered = browsers.filter { icons[$0] != nil } + browsers.filter { icons[$0] == nil }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(ordered) { choice in
                let icon = icons[choice]
                let selected = browser == choice
                Button {
                    guard browser != choice else { return }
                    localImport = nil
                    checkedCategories.removeAll()
                    browser = choice
                } label: {
                    VStack(spacing: 6) {
                        Group {
                            if let icon {
                                Image(nsImage: icon).resizable().scaledToFit()
                            } else {
                                Image(systemName: "globe")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(ice)
                            }
                        }
                        .frame(width: 34, height: 34)
                        .accessibilityHidden(true)
                        Text(choice == .other ? "Other browser" : choice.rawValue)
                            .font(.callout.weight(selected ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 74)
                    .contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if icon != nil {
                            Circle()
                                .fill(ice)
                                .frame(width: 5, height: 5)
                                .padding(7)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .settingsSurface(selected: selected)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(icon == nil ? "" : "Found on this Mac")
            }
        }
    }

    @ViewBuilder private var importChecklist: some View {
        if let localImport, !localImport.categories.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("Available to import").font(.headline)
                ForEach(localImport.categories, id: \.self) { category in
                    Toggle(
                        category.rawValue,
                        isOn: Binding(
                            get: { checkedCategories.contains(category) },
                            set: { checked in
                                if checked {
                                    checkedCategories.insert(category)
                                } else {
                                    checkedCategories.remove(category)
                                }
                            })
                    )
                    .toggleStyle(.checkbox)
                }
                if localImport.categories.contains(.cookies) {
                    Text("Cookies can carry active sign-ins.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(importing)
        } else if let browser {
            if browser != .other, localImport == nil {
                ProgressView("Checking for browser data…").controlSize(.small)
            } else {
                Text("Aven couldn’t find readable data for this browser. Use Advanced to import an export file.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } else {
            Text("Select a browser to see what Aven can bring over.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func checkBrowser() async {
        guard let browser, let source = LocalBrowserImport.Source(rawValue: browser.rawValue) else { return }
        let includeProfileData = store.engine != nil
        let result = await Task.detached(priority: .userInitiated) {
            LocalBrowserImport(source: source, includeProfileData: includeProfileData)
        }.value
        guard !Task.isCancelled, self.browser == browser else { return }
        localImport = result
        checkedCategories = Set(result.categories)
    }

    private func importLocalData() {
        guard let localImport else { return }
        let categories = ImportActivity.orderedSelection(localImport.categories, selected: checkedCategories)
        let target = ImportDestination(space: store.space.id, profile: store.space.profileID)
        guard !categories.isEmpty, let space = target.space,
            let request = importActivity.begin(.applying(target))
        else { return }
        Task {
            var results = [String]()
            for category in categories {
                do {
                    let contents = try await Task.detached(priority: .userInitiated) {
                        try localImport.read(category)
                    }.value
                    let imported: Int
                    let skipped: Int
                    switch contents {
                    case .bookmarks(let bookmarks):
                        let summary = try store.importBookmarks(bookmarks, into: space)
                        imported = summary.pins
                        skipped = summary.skipped + summary.duplicates
                    case .history(let history):
                        let summary = try await store.importHistory(history, into: target.profile)
                        imported = summary.imported
                        skipped = summary.skipped
                    case .cookies(let cookies):
                        let summary = try await store.importCookies(cookies, into: target.profile)
                        imported = summary.imported
                        skipped = summary.skipped
                    }
                    results.append("\(category.rawValue) — \(imported) imported, \(skipped) skipped")
                } catch {
                    results.append("\(category.rawValue) couldn’t be imported.")
                }
            }
            if importActivity.finish(request) { importReport = results.joined(separator: "\n") }
        }
    }

    private var defaultBrowserCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(ice)
                .accessibilityHidden(true)
            Text("Open web links in Aven").font(.title3.weight(.semibold))
            Text("You can change your default browser later in Settings → General.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Make Aven My Default Browser…") { store.makeDefaultBrowser() }
                .buttonStyle(.bordered)
                .disabled(store.engine == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .settingsSurface()
    }

    @ViewBuilder private var footer: some View {
        if case .migration = step {
            importFooter
        } else {
            tourFooter
        }
    }

    private var importFooter: some View {
        HStack {
            Menu("Advanced") {
                Button("Import from Files…") { migration = .links }
                Button("Restore Aven Backup…") { migration = .backup }
                    .disabled(store.workspaceRestoreScheduled)
            }
            .fixedSize()
            Spacer()
            if importing { ProgressView().controlSize(.small).accessibilityLabel("Importing browser data") }
            Button("Skip Import") { _ = progress.advance() }
                .buttonStyle(AvenButtonStyle())
            Button("Import Data", action: importLocalData)
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(checkedCategories.isEmpty)
        }
        .disabled(importing)
    }

    private var tourFooter: some View {
        HStack {
            Button("Skip Setup", action: finish)
                .buttonStyle(AvenButtonStyle())
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
            Spacer()
            if progress.canGoBack {
                Button("Back") { progress.back() }
                    .buttonStyle(AvenButtonStyle())
            }
            Button(progress.isLast ? "Start Browsing" : "Continue") {
                if progress.advance() { finish() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func title(_ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.system(size: 32, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(ice)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func finish() {
        do {
            try store.completeOnboarding()
            onFinish()
        } catch {
            failure = "Couldn’t save setup. \(error.localizedDescription)"
        }
    }
}
