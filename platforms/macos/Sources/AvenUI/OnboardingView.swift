import AppKit
import AvenCore
import AvenKit
import SwiftUI
import UniformTypeIdentifiers

enum ImportBrowser: String, CaseIterable, Identifiable {
    case arc = "Arc"
    case dia = "Dia"
    case zen = "Zen"
    case safari = "Safari"
    case firefox = "Firefox"
    case chrome = "Chrome"
    case opera = "Opera"
    case vivaldi = "Vivaldi"
    case brave = "Brave"
    case other = "Another browser"

    var id: Self { self }

    var bundleIdentifier: String? {
        switch self {
        case .arc: "company.thebrowser.Browser"
        case .dia: "company.thebrowser.dia"
        case .zen: "app.zen-browser.zen"
        case .safari: "com.apple.Safari"
        case .firefox: "org.mozilla.firefox"
        case .chrome: "com.google.Chrome"
        case .opera: "com.operasoftware.Opera"
        case .vivaldi: "com.vivaldi.Vivaldi"
        case .brave: "com.brave.Browser"
        case .other: nil
        }
    }

    var exportInstructions: String {
        switch self {
        case .arc:
            "In Arc Settings, open Advanced and choose Export Data. Select the Markdown export to bring over links from your Spaces, including favorites, pins, folders and open tabs."
        case .dia:
            "In Dia Settings, open Advanced and choose Export Data. Select its Markdown file on the source screen to include profiles, Favorites, groups and tabs."
        case .zen:
            "Open Zen’s bookmark library and export bookmarks to HTML. To bring open tabs too, bookmark them in a folder before exporting."
        case .safari:
            "In Safari, choose File → Export Browsing Data to File and select Bookmarks. Choose the ZIP export or a bookmark HTML file."
        case .firefox:
            "Open Firefox’s bookmark library. In Import and Backup, choose Export Bookmarks to HTML. To include open tabs, bookmark them in a folder first."
        case .chrome:
            "Open Chrome’s Bookmark Manager and choose Export Bookmarks from its menu. To include open tabs, bookmark them in a folder first."
        case .opera:
            "Open Opera’s Bookmarks page and choose Export Bookmarks. To include open tabs, bookmark them in a folder first."
        case .vivaldi:
            "In Vivaldi, choose File → Export → Export Bookmarks. To include open tabs, bookmark them in a folder first."
        case .brave:
            "Open Brave’s Bookmark Manager and choose Export Bookmarks from its menu. To include open tabs, bookmark them in a folder first."
        case .other:
            "Export your bookmarks as an HTML file from your other browser."
        }
    }

    func unavailableMessage(_ issue: BrowserImportIssue) -> String {
        let reason: String
        switch issue {
        case .missingFolder:
            reason = "Aven couldn’t find \(rawValue)’s data folder. Use Browse to choose its location."
        case .unsupportedLayout:
            reason = "Aven couldn’t find a supported \(rawValue) profile here. Use Browse to choose one profile."
        case .noData:
            reason = "Aven found \(rawValue)’s data folder but no supported data to import."
        case .accessDenied:
            reason =
                "Aven doesn’t have permission to read \(rawValue)’s data. Check access in System Settings → Privacy & Security."
        case .linked:
            reason = "Aven skips symbolic links in \(rawValue)’s data to keep imports inside the source folder."
        case .oversized:
            reason = "A file in \(rawValue)’s data exceeds Aven’s import size limit."
        case .tooManyProfiles:
            reason = "\(rawValue) has more profiles or Spaces than Aven can import at once."
        case .unreadableExport:
            return
                "Aven couldn’t read the selected \(rawValue) export. Use Change \(rawValue) Export to choose a new Markdown file."
        case .unreadable:
            reason = "Aven couldn’t read \(rawValue)’s data. Quit \(rawValue), then try again."
        }
        return reason + " You can also use More Options → Import from Files."
    }

    static func installed(using applicationURL: (String) -> URL?) -> [Self: URL] {
        var installed = [Self: URL]()
        for browser in allCases {
            guard let identifier = browser.bundleIdentifier, let url = applicationURL(identifier) else { continue }
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else {
                continue
            }
            installed[browser] = url
        }
        return installed
    }
}

struct OnboardingView: View {
    static let windowSize = NSSize(width: 840, height: 540)

    @ObservedObject var store: AvenStore
    var importOnly = false
    let onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = OnboardingProgress()
    @State private var browserIcons: [ImportBrowser: NSImage]?
    @State private var browser: ImportBrowser?
    @State private var scanRequest = 0
    @State private var selectedFolder: URL?
    @State private var wrongFolder = false
    @State private var migration: WorkspaceMigrationMode?
    @State private var localImport: LocalBrowserImport?
    @State private var checkedCategories = Set<LocalBrowserImport.Category>()
    @State private var checkedExtensions = Set<String>()
    @State private var diaPins = Set<UUID>()
    @State private var diaProfiles = [UUID: String]()
    @State private var extensionSettings = false
    @State private var importActivity = ImportActivity()
    @State private var importReport: BrowserImportReport?
    @State private var flow = OnboardingFlow()
    @State private var movingForward = true
    @State private var migrationOptions = BrowserMigrationOptions()
    @State private var optionsInitialized = false
    @State private var defaultBrowserSet = false
    @State private var defaultStepVisited = false
    @State private var importProgress: BrowserImportProgress?
    @State private var preferencesOnly = false
    @State private var setupProfiles = Set<UUID>()
    @State private var importPreview: BrowserImportPreview?
    @State private var failure: String?
    @State private var choosingDiaExport = false
    @State private var diaExport: URL?
    @State private var tourRequested = false
    @State private var reporting = false

    private var step: OnboardingProgress.Step { progress.step }
    private var stepIndex: Int { progress.index }
    private var migrationStep: BrowserMigrationStep { flow.step }
    private var importing: Bool { importActivity.applying }
    private var offeringTour: Bool {
        if case .tour = step { return !tourRequested }
        return false
    }

    var body: some View {
        ZStack {
            if !importOnly && store.onboardingIntroPresented {
                OnboardingIntro { store.onboardingIntroPresented = false }
                    .transition(.opacity)
            } else {
                setup
                    .transition(.opacity)
            }
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .onboardingSurface()
        .interactiveDismissDisabled(importing || migration != nil)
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
        .fileImporter(
            isPresented: $choosingDiaExport, allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText]
        ) {
            result in
            switch result {
            case .success(let url):
                guard migrationStep == .source, browser == .dia, !importing else { return }
                diaExport = url
                requestScan()
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { store.error = error.localizedDescription }
            }
        }
    }

    private var screenIdentity: Int {
        if importReport != nil && migrationStep == .review { return 6 }
        if importing { return 5 }
        if importActivity.approval != nil { return 8 }
        if offeringTour { return 7 }
        if case .migration = step { return migrationStep.rawValue }
        return 10 + stepIndex
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .offset(x: movingForward ? 24 : -24).combined(with: .opacity),
            removal: .offset(x: movingForward ? -24 : 24).combined(with: .opacity))
    }

    private var setup: some View {
        ZStack { setupContent.id(screenIdentity).transition(stepTransition) }
            .clipped()
            .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.24), value: screenIdentity)
            .onAppear {
                if !optionsInitialized {
                    migrationOptions.blockAds = store.preferences.contentBlocking.blockAds
                    migrationOptions.blockTrackers = store.preferences.contentBlocking.blockTrackers
                    setupProfiles = [store.space.profileID]
                    optionsInitialized = true
                }
                refreshDefaultBrowser()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshDefaultBrowser()
            }
            .task {
                guard browserIcons == nil else { return }
                let installed = ImportBrowser.installed {
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
                }
                browserIcons = installed.mapValues { NSWorkspace.shared.icon(forFile: $0.path) }
            }
            .task(id: scanRequest) { await checkBrowser() }
    }

    private var setupContent: some View {
        VStack(spacing: 0) {
            if let importReport, migrationStep == .review {
                BrowserImportResults(
                    report: importReport, finishTitle: importOnly ? "Done" : "Continue Setup",
                    onBack: {
                        guard self.importReport != nil, migrationStep == .review else { return }
                        movingForward = false; self.importReport = nil
                    },
                    onFinish: {
                        guard self.importReport != nil, migrationStep == .review else { return }
                        if importOnly { onFinish() } else { beginPreferences() }
                    })
            } else if importing, let importProgress {
                BrowserMigrationProgressView(
                    source: browser?.rawValue ?? "your browser", progress: importProgress,
                    setupOnly: preferencesOnly)
            } else if let approval = importActivity.approval {
                BrowserImportApproval(approval: approval, importOnly: importOnly) { decision in
                    resolveApproval(approval, decision: decision)
                }
            } else if migrationStep == .review, let localImport {
                BrowserImportReview(
                    importer: localImport, preview: importPreview, destination: store.space.name,
                    checkedCategories: $checkedCategories, checkedExtensions: $checkedExtensions,
                    extensionSettings: $extensionSettings, diaPins: $diaPins, diaProfiles: $diaProfiles,
                    applying: importing,
                    cancelTitle: importOnly ? "Cancel" : "Skip Import",
                    onBack: backFromReview,
                    onCancel: skipReview, onImport: reviewImport)
            } else if !importOnly, case .migration = step, migrationStep != .source {
                let expectedStep = migrationStep
                BrowserMigrationSetup(
                    step: migrationStep, options: $migrationOptions, isDefault: defaultBrowserSet,
                    defaultAvailable: store.engine != nil, cancelTitle: "Skip Setup",
                    onMakeDefault: {
                        guard migrationStep == .defaultBrowser else { return }
                        store.makeDefaultBrowser { _ in refreshDefaultBrowser() }
                    },
                    onBack: { backSetup(from: expectedStep) },
                    onCancel: {
                        guard !importing, migrationStep == expectedStep else { return }
                        if diagnosticsChoice != nil {
                            // Keep the opt-in visible even when skipping browsing preferences.
                            flow.skipPreferences()
                            movingForward = true
                            tourRequested = false
                            _ = progress.advance()
                        } else {
                            finish()
                        }
                    },
                    onNext: {
                        advanceSetup(from: expectedStep)
                    })
            } else if offeringTour {
                OnboardingReady(
                    failure: failure,
                    diagnostics: diagnosticsChoice,
                    onBack: {
                        guard offeringTour else { return }
                        movingForward = false
                        progress.back()
                        flow.backFromTour()
                    },
                    onTour: {
                        movingForward = true; tourRequested = true
                    }, onFinish: startBrowsing)
            } else {
                HStack(spacing: 0) {
                    explanation
                        .frame(width: 292)
                        .frame(maxHeight: .infinity)
                    Rectangle().fill(OnboardingStyle.line).frame(width: 1)
                    rightPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if migration == nil && !importing && migrationStep == .source && !offeringTour {
                Divider()
                footer
                    .onboardingButtons()
                    .padding(.horizontal, 26)
                    .padding(.vertical, 16)
            }
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Aven").font(.system(size: 18, weight: .semibold))
            Spacer(minLength: 0)
            switch step {
            case .migration:
                OnboardingHeading(title: "Bring your web\nwith you.", detail: "Choose a browser to get started.")
                OnboardingArtwork().frame(height: 184)
                Label("Your Aven data stays.", avenSymbol: "lock")
                    .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
            case .tour(let feature):
                OnboardingHeading(title: feature.title, detail: feature.description)
                Label(
                    feature.instruction(newTabShortcut: store.shortcuts(for: .newTab).first?.display),
                    avenSymbol: feature.symbol
                )
                .font(.system(size: 12, weight: .medium)).foregroundStyle(OnboardingStyle.blue)
                .fixedSize(horizontal: false, vertical: true)
            case .finish:
                OnboardingHeading(title: "Make yourself\nat home.", detail: "You’re ready to browse.")
                OnboardingArtwork(name: "App").frame(height: 190)
            }
            Spacer(minLength: 0)
            if let failure {
                Label(failure, avenSymbol: "exclamationmark.circle").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(30)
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
                        importChoices.padding(28)
                    }
                case .tour(let feature):
                    OnboardingTourPreview(feature: feature)
                        .padding(24)
                case .finish:
                    if defaultStepVisited {
                        OnboardingHeading(
                            title: "All set.", detail: "Preferences and import are always available in Settings."
                        ).padding(32)
                    } else {
                        defaultBrowserCard.padding(28)
                    }
                }
            }
        }
    }

    private var importChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Your browser").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Installed on this Mac")
                    .font(.system(size: 11)).foregroundStyle(OnboardingStyle.secondary)
            }
            if let browserIcons {
                if browserIcons.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No supported browsers found.").font(.system(size: 14, weight: .medium))
                        Text("Import an export file under More Options, or skip this step.")
                            .font(.system(size: 13)).foregroundStyle(OnboardingStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    browserChoices.disabled(importing)
                    importAvailability
                }
            } else {
                ProgressView("Looking for browsers…").controlSize(.small)
            }
            if store.workspaceRestoreScheduled {
                Text("Your backup will be restored the next time Aven opens.")
                    .font(.caption)
                    .foregroundStyle(OnboardingStyle.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var browserChoices: some View {
        let icons = browserIcons ?? [:]
        let installed = ImportBrowser.allCases.filter { icons[$0] != nil }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(installed) { choice in
                if let icon = icons[choice] {
                    let selected = browser == choice
                    Button {
                        guard migrationStep == .source, !importing, browser != choice else { return }
                        diaExport = nil
                        selectedFolder = nil
                        browser = choice
                        requestScan()
                    } label: {
                        VStack(spacing: 6) {
                            Image(nsImage: icon).resizable().scaledToFit()
                                .frame(width: 34, height: 34).accessibilityHidden(true)
                            Text(choice.rawValue)
                                .font(.callout.weight(selected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 70)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(OnboardingChoiceStyle(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityValue("Found on this Mac")
                }
            }
        }
    }

    @ViewBuilder private var importAvailability: some View {
        if browser == .dia {
            VStack(alignment: .leading, spacing: 6) {
                Button(diaExport == nil ? "Choose Dia Export…" : "Change Dia Export…") { choosingDiaExport = true }
                    .onboardingButtons()
                Text(
                    diaExport?.lastPathComponent
                        ?? "Optional: include Dia’s Spaces and tabs from its Markdown export."
                )
                .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary).lineLimit(3)
                .help(diaExport?.path ?? "")
            }
        }
        if let browser, let source = LocalBrowserImport.Source(rawValue: browser.rawValue) {
            BrowserFolderChoice(source: source, wrongFolder: wrongFolder) { url in
                guard self.browser == browser, migrationStep == .source, !importing else { return }
                selectedFolder = url
                requestScan()
            }
            .id(browser)
        }
        if let localImport, !localImport.categories.isEmpty {
            Text("Ready to review.")
                .font(.callout).foregroundStyle(OnboardingStyle.secondary)
        } else if let browser {
            if browser != .other, localImport == nil, !wrongFolder, !awaitingFolder || diaExport != nil {
                ProgressView("Checking for browser data…").controlSize(.small)
            } else if let issue = localImport?.discoveryIssue {
                VStack(alignment: .leading, spacing: 8) {
                    Text(browser.unavailableMessage(issue))
                        .font(.callout).foregroundStyle(OnboardingStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try Again", action: requestScan)
                        .onboardingButtons()
                        .accessibilityLabel("Check \(browser.rawValue) for data again")
                }
            }
        } else {
            Text("You’ll choose what to import next.").font(.callout).foregroundStyle(OnboardingStyle.secondary)
        }
    }

    private func showReview() {
        guard migrationStep == .source else { return }
        guard let localImport, !localImport.categories.isEmpty,
            let request = importActivity.begin(.reading)
        else { return }
        movingForward = true
        guard flow.showReview() else { importActivity.dismiss(); return }
        importPreview = nil
        Task {
            let preview = await Task.detached(priority: .userInitiated) { localImport.preview() }.value
            if importActivity.finish(request), migrationStep == .review { importPreview = preview }
        }
    }

    private func backFromReview() {
        guard !importing, migrationStep == .review, importActivity.approval == nil, importReport == nil else { return }
        importActivity.dismiss()
        movingForward = false
        _ = flow.backFromReview()
        importPreview = nil
    }

    private func skipReview() {
        guard !importing, migrationStep == .review, importActivity.approval == nil, importReport == nil else { return }
        if importOnly { onFinish() } else { beginPreferences() }
    }

    private func beginPreferences() {
        guard !importing, flow.beginPreferences(importOnly: importOnly) else { return }
        importActivity.dismiss()
        movingForward = true
    }

    private func advanceSetup(from expected: BrowserMigrationStep) {
        guard !importOnly, !importing, migrationStep == expected else { return }
        movingForward = true
        if expected == .blocking { defaultStepVisited = true }
        if flow.advanceSetup(from: expected) { savePreferences(); return }
        refreshDefaultBrowser()
    }

    private func backSetup(from expected: BrowserMigrationStep) {
        guard !importOnly, !importing, migrationStep == expected else { return }
        movingForward = false
        flow.backSetup(from: expected, hasImportResult: importReport != nil)
        refreshDefaultBrowser()
    }

    private func refreshDefaultBrowser() {
        guard let identifier = Bundle.main.bundleIdentifier else { defaultBrowserSet = false; return }
        defaultBrowserSet = ["http", "https"].allSatisfy { scheme in
            guard let url = URL(string: "\(scheme)://example.com"),
                let app = NSWorkspace.shared.urlForApplication(toOpen: url)
            else { return false }
            return Bundle(url: app)?.bundleIdentifier == identifier
        }
    }

    private var awaitingFolder: Bool {
        LocalBrowserImport.requiresFolderSelection && selectedFolder == nil
    }

    private func requestScan() {
        checkedCategories.removeAll()
        checkedExtensions.removeAll()
        diaPins.removeAll()
        diaProfiles.removeAll()
        extensionSettings = false
        wrongFolder = false
        localImport = nil
        scanRequest += 1
    }

    private func checkBrowser() async {
        let request = scanRequest
        guard let browser, let source = LocalBrowserImport.Source(rawValue: browser.rawValue) else { return }
        let includeProfileData = store.engine != nil
        let export = diaExport
        let folder = selectedFolder
        guard !awaitingFolder || export != nil else { return }
        let result = await Task.detached(priority: .userInitiated) {
            let access = export?.startAccessingSecurityScopedResource() == true
            defer { if access { export?.stopAccessingSecurityScopedResource() } }
            return LocalBrowserImport.discover(
                source: source, includeProfileData: includeProfileData, diaExport: export,
                selectedFolder: folder, requiresSelection: LocalBrowserImport.requiresFolderSelection)
        }.value
        guard !Task.isCancelled, request == scanRequest, self.browser == browser, diaExport == export else { return }
        if folder != nil, result?.usesSelectedFolder != true {
            wrongFolder = true
        }
        guard let result else { return }
        localImport = result
        checkedCategories = Set(result.defaultCategories)
        checkedExtensions = Set(
            (result.arc ?? result.chrome)?.profiles.flatMap { profile in
                profile.extensions.filter { $0.unavailableReason == nil }.map { "\(profile.id)/\($0.id)" }
            } ?? [])
    }

    private var currentSelection: BrowserImportSelection? {
        guard migrationStep == .review, !importing, importReport == nil, let importPreview, let localImport else {
            return nil
        }
        return localImport.selection(
            preview: importPreview, categories: checkedCategories, extensions: checkedExtensions,
            copySettings: extensionSettings, diaPins: diaPins, diaProfiles: diaProfiles)
    }

    private func reviewImport() {
        guard let selection = currentSelection else { return }
        movingForward = true
        guard let categories = importActivity.review(selection) else { return }
        importLocalData(selection, categories: categories)
    }

    private func resolveApproval(_ approval: ImportActivity.Approval, decision: ImportActivity.Decision) {
        guard importActivity.approval == approval, let selection = currentSelection else { return }
        movingForward = decision != .back
        guard let categories = importActivity.resolve(approval, decision: decision, currentSelection: selection)
        else { return }
        if decision == .skip { checkedCategories.subtract(selection.protectedCategories) }
        guard !categories.isEmpty else { skipReview(); return }
        importLocalData(selection, categories: categories)
    }

    private func importLocalData(_ selection: BrowserImportSelection, categories: [BrowserImportCategory]) {
        guard let source = localImport else { return }
        let target = ImportDestination(space: store.space.id, profile: store.space.profileID)
        guard !categories.isEmpty, target.space != nil,
            let request = importActivity.begin(.applying(target))
        else { return }
        let ids = selection.extensions, settings = selection.copySettings, pins = selection.diaPins
        preferencesOnly = false
        movingForward = true
        importProgress = BrowserImportProgress(source: source, categories: categories, extensions: ids)
        let observer: BrowserImportObserver = { event in
            guard importActivity.current == request else { return }
            importProgress?.receive(event)
        }
        Task {
            let report = await importSelectedData(
                source, categories: categories, target: target,
                extensions: ids, settings: settings, diaPins: pins, diaProfiles: selection.diaProfiles,
                observer: observer)
            if importActivity.finish(request) {
                setupProfiles.formUnion(report.destinationProfiles)
                setupProfiles.insert(target.profile)
                importReport = report
            }
        }
    }

    private func savePreferences() {
        guard !importOnly, migrationStep == .search else { return }
        let target = ImportDestination(space: store.space.id, profile: store.space.profileID)
        guard let request = importActivity.begin(.applying(target)) else { return }
        let options = migrationOptions, profiles = setupProfiles
        preferencesOnly = true
        importProgress = BrowserImportProgress(source: nil, categories: [], extensions: [])
        importProgress?.receive(.started(.setup))
        Task {
            do {
                try await store.applyMigrationOptions(options, profiles: profiles)
                guard importActivity.finish(request) else { return }
                preferencesOnly = false
                flow.preferencesSaved()
                tourRequested = false
                _ = progress.advance()
            } catch {
                guard importActivity.finish(request) else { return }
                preferencesOnly = false
                store.error = error.localizedDescription
            }
        }
    }

    private func importSelectedData(
        _ source: LocalBrowserImport, categories: [LocalBrowserImport.Category],
        target: ImportDestination, extensions: Set<String>, settings: Bool, diaPins: Set<UUID>,
        diaProfiles: [UUID: String],
        observer: @escaping BrowserImportObserver
    ) async -> BrowserImportReport {
        if let arc = source.arc ?? source.chrome {
            return await store.importArc(
                arc, categories: categories, extensions: extensions,
                extensionSettings: settings, diaPins: diaPins, diaProfiles: diaProfiles, progress: observer)
        }
        if let zen = source.zen { return await store.importZen(zen, categories: categories, progress: observer) }
        var report = BrowserImportReport(source: source.name)
        guard let space = target.space else { return report }
        for category in categories {
            observer(.started(.category(category)))
            do {
                let contents = try await Task.detached(priority: .userInitiated) {
                    try source.read(category)
                }.value
                let imported: Int
                let skipped: Int
                var detail: String?
                switch contents {
                case .bookmarks(let bookmarks):
                    let summary = try store.importBookmarks(bookmarks, into: space)
                    imported = summary.pins
                    skipped = summary.skipped
                    detail = summary.duplicateDetail
                case .history(let history):
                    let summary = try await store.importHistory(history, into: target.profile)
                    imported = summary.imported
                    skipped = summary.skipped
                case .cookies(let cookies):
                    let summary = try await store.importCookies(cookies, into: target.profile)
                    imported = summary.imported
                    skipped = summary.skipped
                }
                report.rows.append(.init(category, .imported(imported, skipped: skipped), detail: detail))
            } catch {
                report.rows.append(.init(category, .failed(error.localizedDescription)))
            }
            observer(.finished(.category(category), failed: report.rows.last?.failed == true))
        }
        return report
    }

    private var defaultBrowserCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(avenSymbol: "globe", size: 32, weight: .light)
                .foregroundStyle(OnboardingStyle.blue)
                .accessibilityHidden(true)
            Text("Open web links in Aven").font(.title3.weight(.semibold))
            Text("You can change your default browser later in Settings → General.")
                .font(.callout)
                .foregroundStyle(OnboardingStyle.secondary)
            Button("Make Aven My Default Browser…") { store.makeDefaultBrowser() }
                .onboardingButtons()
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
            Menu("More Options") {
                Button("Import from Files…") { migration = .links }
                Button("Restore Aven Backup…") { migration = .backup }
                    .disabled(store.workspaceRestoreScheduled)
            }
            .menuStyle(.button)
            .fixedSize()
            Spacer()
            if importing { ProgressView().controlSize(.small).accessibilityLabel("Importing browser data") }
            if importOnly {
                Button("Cancel", action: onFinish)
                    .keyboardShortcut(.cancelAction)
            } else {
                Button("Skip Import") {
                    guard migrationStep == .source else { return }
                    beginPreferences()
                }
            }
            Button("Continue", action: showReview)
                .onboardingPrimary()
                .keyboardShortcut(.defaultAction)
                .disabled(localImport?.categories.isEmpty != false)
        }
        .disabled(importing)
    }

    private var tourFooter: some View {
        let expectedIndex = stepIndex
        return HStack {
            Button("Skip Setup", action: finish)
                .foregroundStyle(OnboardingStyle.secondary)
                .keyboardShortcut(.cancelAction)
            Spacer()
            if progress.canGoBack {
                Button("Back") {
                    guard stepIndex == expectedIndex else { return }
                    movingForward = false; progress.back()
                    if case .migration = step { flow.backFromTour() }
                }
            }
            Button(progress.isLast ? "Start Browsing" : "Continue") {
                guard stepIndex == expectedIndex else { return }
                movingForward = true
                if progress.advance() { startBrowsing() }
            }
            .onboardingPrimary()
            .keyboardShortcut(.defaultAction)
        }
    }

    private var diagnosticsChoice: Binding<Bool>? {
        guard !importOnly, store.workspace.onboardingPending == true, store.diagnostics?.awaitingChoice == true
        else { return nil }
        return $reporting
    }

    private func startBrowsing() {
        finishSetup(sharing: reporting)
    }

    private func finish() {
        finishSetup(sharing: false)
    }

    private func finishSetup(sharing: Bool) {
        let presented = diagnosticsChoice != nil
        do {
            try store.completeOnboarding()
            if presented, store.workspace.onboardingPending != true {
                store.diagnostics?.completeSetup(sharing: sharing)
                if let warning = store.diagnostics?.warning { store.error = warning }
            }
            onFinish()
        } catch {
            failure = "Couldn’t save setup. \(error.localizedDescription)"
            store.error = failure
        }
    }
}
