#if os(iOS)
    import AvenCore
    import AvenWebKit
    import QuickLook
    import QuickLookThumbnailing
    import SwiftUI
    import WebKit

    struct MobileMediaLibrary: View {
        struct OpeningDocument {
            let presentationID = UUID()
            let tabID: UUID
            let pageID: ObjectIdentifier
            let documentRevision: UUID
            let actionRevision: UUID

            @MainActor init?(tab: AvenTab?, page: WebKitPage?) {
                guard let tab, let page, page.hasCommittedDocument else { return nil }
                tabID = tab.id
                pageID = ObjectIdentifier(page)
                documentRevision = page.documentRevision
                actionRevision = page.pageActionRevision
            }

            @MainActor func matches(_ page: WebKitPage, tabID: UUID) -> Bool {
                self.tabID == tabID && pageID == ObjectIdentifier(page) && documentRevision == page.documentRevision
                    && actionRevision == page.pageActionRevision
            }
        }

        @ObservedObject var store: WebKitWorkspace
        @Binding var keyboardDismissalBlocked: Bool
        @Environment(\.scenePhase) private var scenePhase
        let openingDocument: OpeningDocument?
        let isPresented: @MainActor () -> Bool
        let dismiss: @MainActor () -> Void

        var body: some View {
            MobileDownloads(
                downloads: store.downloads, profiles: store.workspace.profiles,
                keyboardDismissalBlocked: $keyboardDismissalBlocked, mediaOnly: true,
                pageMedia: selectedPageMedia)
        }

        private var selectedPageMedia: MobileDownloads.PageMediaSource? {
            guard scenePhase == .active, !store.isPrivate, store.allowsNetworkNavigation,
                let openingDocument, let tab = store.selectedTab, let page = store.selectedPage,
                openingDocument.matches(page, tabID: tab.id), let url = page.pageActionURL,
                let host = WebsiteProfile.host(of: url)
            else { return nil }
            let revision = openingDocument.actionRevision
            return MobileDownloads.PageMediaSource(
                page: page, revision: revision, title: tab.displayTitle, host: host,
                isCurrent: {
                    isPresented() && scenePhase == .active && !store.isPrivate && store.allowsNetworkNavigation
                        && store.space.selectedTabID == tab.id
                        && store.workspace.profile(forTab: tab.id) == page.profile
                        && store.selectedPage === page && openingDocument.matches(page, tabID: tab.id)
                        && page.pageActionURL == url
                        && page.view.window?.windowScene?.activationState == .foregroundActive
                },
                returnToTab: dismiss)
        }
    }

    struct MobileDownloads: View {
        struct PageMediaSource {
            let page: WebKitPage
            let revision: UUID
            let title: String
            let host: String
            let isCurrent: @MainActor () -> Bool
            let returnToTab: @MainActor () -> Void
        }

        @ObservedObject var downloads: WebKitDownloads
        var profiles: [AvenProfile] = []
        @Binding var keyboardDismissalBlocked: Bool
        var mediaOnly = false
        var pageMedia: PageMediaSource?

        @State private var mediaObservation: (revision: UUID, available: Bool)?
        @State private var pictureInPictureToken: UUID?
        @State private var pictureInPictureFailed = false
        @State private var pictureInPictureSuppressed = false
        @State private var filter = DownloadFilter()
        @State private var searchPresented = false
        @State private var preview: URL?
        @State private var share: ShareFile?
        @State private var fileUnavailable = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private struct ShareFile: Identifiable {
            let id = UUID()
            let url: URL
        }

        private var items: [DownloadRecord] {
            var selection = filter
            selection.configure(mediaOnly: mediaOnly)
            return downloads.matching(selection)
        }

        private var filtered: Bool {
            !filter.query.isEmpty || filter.state != nil || filter.kind != .all || filter.profile != nil
        }

        private var groupedByDate: [(day: Date, files: [DownloadRecord])] {
            Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.started) }
                .map { (day: $0.key, files: $0.value) }
                .sorted { $0.day > $1.day }
        }

        var body: some View {
            Group {
                if mediaOnly {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if let source = availablePageMedia {
                                pageMediaCard(source)
                                if items.isEmpty, filtered {
                                    ContentUnavailableView("No Matches", systemImage: "magnifyingglass")
                                }
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148))], spacing: 12) {
                                ForEach(items) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let file = downloads.verifiedURL(for: item) {
                                            DownloadThumbnail(file: file).frame(height: 100)
                                        }
                                        row(item)
                                    }
                                    .padding(8)
                                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                        .padding()
                    }
                } else {
                    List {
                        if let problem = downloads.catalogError {
                            Label(problem, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(groupedByDate, id: \.day) { group in
                            Section(DownloadPresentation.day(group.day)) {
                                ForEach(group.files) { row($0) }
                            }
                        }
                    }
                }
            }
            .searchable(
                text: $filter.query, isPresented: $searchPresented,
                prompt: mediaOnly ? "Search Media" : "Search Downloads"
            )
            .onChange(of: hasActivePresentation, initial: true) { _, active in
                keyboardDismissalBlocked = active
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { filterMenu }
            }
            .task(id: pageMedia?.revision) { await observePageMedia() }
            .overlay {
                if items.isEmpty, availablePageMedia == nil, downloads.catalogError == nil {
                    ContentUnavailableView(
                        filtered ? "No Matches" : (mediaOnly ? "No Media Yet" : "No Downloads Yet"),
                        systemImage: filtered ? "magnifyingglass" : "arrow.down.circle"
                    )
                    .allowsHitTesting(false)
                }
            }
            .quickLookPreview($preview)
            .sheet(item: $share) { item in
                DownloadShareSheet(url: item.url).presentationDetents([.medium, .large])
            }
            .alert("Preview Unavailable", isPresented: $fileUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(
                    "The file moved, changed, or can’t be previewed. Use Share File to open supported files in another app."
                )
            }
        }

        private var availablePageMedia: PageMediaSource? {
            guard let pageMedia, mediaObservation?.revision == pageMedia.revision,
                mediaObservation?.available == true, pageMedia.isCurrent()
            else { return nil }
            return pageMedia
        }

        private func observePageMedia() async {
            guard !Task.isCancelled, let pageMedia, pageMedia.isCurrent() else { return }
            mediaObservation = (pageMedia.revision, false)
            pictureInPictureToken = nil
            pictureInPictureFailed = false
            pictureInPictureSuppressed = false
            let state = await pageMedia.page.view.requestMediaPlaybackState()
            guard !Task.isCancelled, pageMedia.isCurrent() else { return }
            // A preloaded player can report playing before the page starts it.
            mediaObservation = (pageMedia.revision, state == .playing || state == .paused)
            guard mediaObservation?.available == true else { return }
            let token = await pageMedia.page.prepareVideoPictureInPicture()
            if !Task.isCancelled, !pictureInPictureSuppressed, pageMedia.isCurrent() {
                pictureInPictureToken = token
            }
        }

        private func pageMediaCard(_ source: PageMediaSource) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Page Media").font(.headline).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.title).font(.body)
                    Text(source.host).font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    guard source.isCurrent() else { return }
                    pictureInPictureSuppressed = true
                    pictureInPictureToken = nil
                    pictureInPictureFailed = false
                    source.page.view.pauseAllMediaPlayback(completionHandler: nil)
                } label: {
                    Label("Pause Page Media", systemImage: "pause.fill").frame(minHeight: 44)
                }
                if let token = pictureInPictureToken {
                    Button {
                        startVideoPictureInPicture(token, source: source)
                    } label: {
                        Label("Picture in Picture", systemImage: "pip.enter").frame(minHeight: 44)
                    }
                    .disabled(hasActivePresentation)
                }
                if pictureInPictureFailed {
                    Text("Picture in Picture is unavailable for this video.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    if source.isCurrent() { source.returnToTab() }
                } label: {
                    Label("Return to Tab", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12))
        }

        private func startVideoPictureInPicture(_ token: UUID, source: PageMediaSource) {
            guard pictureInPictureToken == token, !hasActivePresentation, source.isCurrent() else { return }
            pictureInPictureToken = nil
            Task {
                guard !hasActivePresentation, !pictureInPictureSuppressed, source.isCurrent() else { return }
                let entered = await source.page.startVideoPictureInPicture(token)
                guard !hasActivePresentation, !pictureInPictureSuppressed, source.isCurrent() else { return }
                if entered {
                    source.returnToTab()
                } else {
                    pictureInPictureFailed = true
                }
            }
        }

        private var hasActivePresentation: Bool {
            searchPresented || preview != nil || share != nil || fileUnavailable
        }

        private var filterMenu: some View {
            Menu {
                Button(mediaOnly ? "All Media" : "All Downloads") {
                    filter = filter.resetting(mediaOnly: mediaOnly)
                }
                if profiles.count > 1 {
                    Menu("Profile") {
                        Picker("Profile", selection: $filter.profile) {
                            Text("All Profiles").tag(UUID?.none)
                            ForEach(profiles) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                Menu("Status") {
                    Picker("Status", selection: $filter.state) {
                        Text("All Statuses").tag(DownloadState?.none)
                        ForEach(DownloadState.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                }
                Menu("File Type") {
                    Picker("File Type", selection: $filter.kind) {
                        ForEach(DownloadKind.visible(mediaOnly: mediaOnly), id: \.self) {
                            Text($0 == .all ? "All File Types" : $0.rawValue.capitalized).tag($0)
                        }
                    }
                }
            } label: {
                Label(
                    "Filter Downloads",
                    systemImage: filtered
                        ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
                )
                .labelStyle(.iconOnly)
            }
        }

        private func row(_ item: DownloadRecord) -> some View {
            let presentation = DownloadPresentation(
                state: item.state, blocked: item.blocked, paused: item.paused, canResume: item.canResume)
            let verified = downloads.verifiedURL(for: item)
            let detail = presentation.detail(
                received: item.received, total: item.total, type: item.webKitType?.localizedDescription ?? "File",
                host: item.host)
            return VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if verified != nil {
                        Button {
                            open(item)
                        } label: {
                            rowLabel(item, detail: detail)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens a file preview")
                    } else {
                        rowLabel(item, detail: item.state == .complete ? "File unavailable" : detail)
                    }
                    if verified != nil || item.state != .running || !item.source.isEmpty {
                        Menu {
                            actions(item, fileAvailable: verified != nil)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Actions for \(item.name)")
                        .accessibilityIdentifier("download-actions")
                    }
                }
                if item.state == .running || item.canResume {
                    transferControls(item)
                }
            }
            .contextMenu { actions(item, fileAvailable: verified != nil) }
        }

        private func transferControls(_ item: DownloadRecord) -> some View {
            HStack(spacing: 12) {
                if item.canResume {
                    transferButton("Resume Download", systemImage: "play") { downloads.resume(item.id) }
                } else if downloads.canPause(item.id) {
                    transferButton("Pause Download", systemImage: "pause") { downloads.pause(item.id) }
                }
                transferButton("Cancel Download", systemImage: "xmark") { downloads.cancel(item.id) }
            }
            .foregroundStyle(.tint)
        }

        private func transferButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .frame(width: 44, height: 44)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .help(title)
        }

        private func rowLabel(_ item: DownloadRecord, detail: String) -> some View {
            HStack(alignment: .top, spacing: 12) {
                if !mediaOnly {
                    Image(systemName: "doc")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.body)
                        .lineLimit(2)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let failure = downloads.failure(for: item.id) {
                        Text(failure).font(.footnote).foregroundStyle(.secondary)
                    }
                    if item.state == .running, !item.paused {
                        if let progress = item.progress {
                            ProgressView(value: progress).accessibilityLabel("Download Progress")
                        } else if !reduceMotion {
                            ProgressView().accessibilityLabel("Downloading")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }

        @ViewBuilder
        private func actions(_ item: DownloadRecord, fileAvailable: Bool) -> some View {
            if fileAvailable {
                Button("Open", systemImage: "doc", action: { open(item) })
                Button("Share File", systemImage: "square.and.arrow.up") {
                    if let url = downloads.verifiedURL(for: item) {
                        share = ShareFile(url: url)
                    } else {
                        fileUnavailable = true
                    }
                }
            }
            if let source = URL(string: item.source), !item.source.isEmpty {
                Button("Copy Download Link", systemImage: "link") { UIPasteboard.general.url = source }
            }
            if item.state != .running {
                Button("Remove from List", systemImage: "trash", role: .destructive) {
                    downloads.removeFromList(item.id)
                }
            }
        }

        private func open(_ item: DownloadRecord) {
            guard let file = downloads.verifiedURL(for: item), QLPreviewController.canPreview(file as NSURL) else {
                fileUnavailable = true
                return
            }
            preview = file
        }
    }

    private struct DownloadThumbnail: View {
        let file: URL
        @State private var image: UIImage?
        @Environment(\.displayScale) private var scale

        var body: some View {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.fill.secondary)
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true)
                } else {
                    Image(systemName: "photo.on.rectangle").font(.title2).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .task(id: file) {
                let request = QLThumbnailGenerator.Request(
                    fileAt: file, size: CGSize(width: 200, height: 100), scale: scale, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
            }
        }
    }

    private struct DownloadShareSheet: UIViewControllerRepresentable {
        let url: URL

        func makeUIViewController(context: Context) -> UIActivityViewController {
            UIActivityViewController(activityItems: [url], applicationActivities: nil)
        }

        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
#endif
