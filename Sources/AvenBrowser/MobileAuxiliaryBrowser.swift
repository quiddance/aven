#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import WebKit

    @MainActor
    final class MobileAuxiliarySession: ObservableObject, Identifiable {
        let id: UUID
        let kind: AuxiliarySessionKind
        let page: WebKitPage
        var record: GlanceRecord
        @Published var message: String?
        @Published var dialog: WebKitDialog?

        init(record: GlanceRecord, kind: AuxiliarySessionKind, page: WebKitPage) {
            id = record.id
            self.record = record
            self.kind = kind
            self.page = page
        }

        func dismissDialog(_ value: String? = nil) {
            guard let dialog else { return }
            self.dialog = nil
            dialog.finish(value)
        }
    }

    struct MobileAuxiliaryPromotion: Identifiable {
        let id = UUID()
        let session: UUID
        let name: String
        let destination: UUID
        let profile: UUID
        let url: URL
        let binding: UUID?
        let pageActionRevision: UUID
    }

    struct MobileAuxiliaryBrowser: View {
        @ObservedObject var store: WebKitWorkspace
        @ObservedObject var session: MobileAuxiliarySession
        @State private var address = ""
        @Environment(\.scenePhase) private var scenePhase
        @FocusState private var editingAddress: Bool

        private var quickView: Bool { session.kind.isQuickView }
        private var view: WKWebView { session.page.view }
        private var url: URL? { session.page.pageActionURL ?? session.page.committedURL }
        private var profileName: String {
            store.workspace.profiles.first { $0.id == session.page.profile }?.name ?? "Profile"
        }

        var body: some View {
            NavigationStack {
                VStack(spacing: 0) {
                    header
                    if store.blockingPending {
                        ProgressView("Preparing content blocking…").font(.footnote)
                    } else if let failure = store.blockingFailure {
                        VStack(spacing: 3) {
                            Label(failure, systemImage: "exclamationmark.triangle")
                            Button("Retry Content Blocking", action: store.retryContentBlocking)
                                .frame(minHeight: 44)
                        }.font(.footnote)
                    }
                    if let message = session.message {
                        HStack {
                            Label(message, systemImage: "exclamationmark.circle")
                                .font(.footnote)
                            Spacer(minLength: 8)
                            Button("Dismiss Message", systemImage: "xmark") { session.message = nil }
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .padding(.horizontal, 12)
                        .background(Color(uiColor: .secondarySystemBackground))
                    }
                    Divider()
                    ZStack(alignment: .top) {
                        MobilePageView(view: view, hidesAccessibility: false, chromeVisibility: nil, select: {})
                            .id(session.id)
                        if view.isLoading { PageProgress(progress: view.estimatedProgress) }
                        if let failure = session.page.failure {
                            ContentUnavailableView {
                                Label("Couldn’t load the page", systemImage: "exclamationmark.triangle")
                            } description: {
                                Text(failure)
                            } actions: {
                                Button("Try Again") { retry() }
                                    .buttonStyle(.bordered)
                                    .disabled(!store.allowsNetworkNavigation)
                            }.background(Color(uiColor: .systemBackground))
                        }
                    }
                }
                .navigationTitle(quickView ? "Quick View" : "Glance")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(quickView ? "Close" : "Done", action: store.closePresentedAuxiliary)
                            .keyboardShortcut(.escape, modifiers: [])
                    }
                    ToolbarItem(placement: .primaryAction) { promotionMenu }
                }
            }
            .interactiveDismissDisabled(quickView)
            .presentationDragIndicator(quickView ? .hidden : .visible)
            .modifier(AuxiliaryCloseAlert(store: store))
            .onAppear {
                address = url.map { NavigationInput.withoutCredentials($0).absoluteString } ?? ""
                editingAddress = !quickView && url == nil && session.record.url.absoluteString == "about:blank"
            }
            .onChange(of: url) { _, value in
                if !editingAddress {
                    address = value.map { NavigationInput.withoutCredentials($0).absoluteString } ?? ""
                }
            }
            .alert(
                store.auxiliaryPromotion.map { "Open in “\($0.name)”?" } ?? "Open in Space?",
                isPresented: Binding(
                    get: { store.auxiliaryPromotion != nil },
                    set: { if !$0 { store.auxiliaryPromotion = nil } }), presenting: store.auxiliaryPromotion
            ) { request in
                Button("Cancel", role: .cancel) { store.auxiliaryPromotion = nil }
                Button("Open in Space") { store.confirmAuxiliaryPromotion(request) }
            } message: { _ in
                Text(
                    "The page will reopen with the destination profile’s cookies and logins. Unsaved changes may be lost."
                )
            }
            .background {
                if let dialog = session.dialog {
                    MobilePageDialog(request: dialog, finish: session.dismissDialog).id(dialog.id)
                }
                if let permission = session.page.mediaPermission {
                    MobilePagePermission(request: permission) {
                        session.page.answerMediaPermission(permission.id, allowed: $0 && scenePhase == .active)
                    }.id(permission.id)
                }
            }
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 1) {
                    BrowserNavigation(
                        state: navigation, engineHasPage: store.allowsNetworkNavigation || view.isLoading,
                        back: { view.goBack() }, forward: { view.goForward() },
                        reload: { if view.isLoading { view.stopLoading() } else { retry() } })
                    Spacer(minLength: 8)
                    Label(
                        store.isPrivate ? "Private" : profileName,
                        systemImage: store.isPrivate ? "eye.slash" : "person.crop.circle"
                    )
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(store.isPrivate ? "Private" : profileName)
                    .accessibilityIdentifier("auxiliary-profile")
                }
                if quickView {
                    Label(
                        url.flatMap { ScrollChromePolicy.displayHost(for: $0) } ?? "Opening page",
                        systemImage: identitySymbol
                    )
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .accessibilityLabel("Previewed website")
                    .accessibilityValue(url.flatMap { ScrollChromePolicy.displayHost(for: $0) } ?? "Opening page")
                } else {
                    TextField("Search or Enter URL", text: $address)
                        .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().keyboardType(.webSearch).submitLabel(.go)
                        .focused($editingAddress)
                        .accessibilityIdentifier("glance-address")
                        .onSubmit {
                            store.navigateAuxiliary(session, text: address)
                            editingAddress = false
                        }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 11)
        }

        private var identitySymbol: String {
            let connection = session.page.connection
            if connection.security == .secure { return "lock" }
            return connection.insecure ? "lock.open" : "globe"
        }

        private var navigation: MenuPageState {
            var state = MenuPageState()
            state.exists = true
            state.canGoBack = store.allowsNetworkNavigation && view.canGoBack
            state.canGoForward = store.allowsNetworkNavigation && view.canGoForward
            state.loading = view.isLoading
            return state
        }

        private var promotionMenu: some View {
            let canPromote = session.page.pageActionURL != nil
            return Menu {
                if let preferred = store.workspace.maximizeDestination(for: session.record, isPrivate: store.isPrivate)
                {
                    Button("Open in \(preferred.name)", systemImage: "arrow.up.right") {
                        store.promoteAuxiliary(session, into: preferred.id)
                    }
                    .keyboardShortcut("o")
                    .disabled(!canPromote)
                }
                ForEach(store.workspace.spaces) { target in
                    Button(target.name) { store.promoteAuxiliary(session, into: target.id) }.disabled(!canPromote)
                }
                if !quickView {
                    Button("Close and Archive Glance", systemImage: "archivebox") { store.archiveGlance(session.id) }
                }
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(quickView && !canPromote)
            .accessibilityLabel(quickView ? "Open Quick View in Space" : "Open Glance in Space")
        }

        private func retry() {
            guard store.allowsNetworkNavigation else { return }
            if view.url != nil { view.reload() } else { _ = session.page.load(session.record.url) }
        }
    }

    struct AuxiliaryBrowserSheets: ViewModifier {
        @ObservedObject var store: WebKitWorkspace
        @Binding var showsGlances: Bool
        @State private var nextGlance: UUID?

        func body(content: Content) -> some View {
            content
                .sheet(
                    isPresented: Binding(
                        get: { store.auxiliary != nil },
                        set: { if !$0 { store.closePresentedAuxiliary() } })
                ) {
                    if let session = store.auxiliary {
                        MobileAuxiliaryBrowser(store: store, session: session).id(session.id)
                    }
                }
                .sheet(
                    isPresented: $showsGlances,
                    onDismiss: {
                        if let id = nextGlance {
                            nextGlance = nil
                            store.reopenGlance(id)
                        }
                    }
                ) {
                    MobileGlanceList(store: store) { id in
                        nextGlance = id
                        showsGlances = false
                    } close: {
                        showsGlances = false
                    }
                }
        }
    }

    struct MobileGlanceList: View {
        @ObservedObject var store: WebKitWorkspace
        let open: (UUID) -> Void
        let close: () -> Void

        var body: some View {
            NavigationStack {
                List(store.availableGlances) { record in
                    Button {
                        open(record.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.title).foregroundStyle(.primary)
                            Text(record.url.host ?? "Blank Glance").font(.subheadline).foregroundStyle(.secondary)
                        }.frame(minHeight: 44, alignment: .leading)
                    }
                    .swipeActions {
                        Button("Archive", systemImage: "archivebox", role: .destructive) {
                            store.archiveGlance(record.id)
                        }
                    }
                    .contextMenu {
                        Button("Archive Glance", systemImage: "archivebox") { store.archiveGlance(record.id) }
                    }
                }
                .overlay {
                    if store.availableGlances.isEmpty {
                        ContentUnavailableView("No Glances", systemImage: "rectangle.on.rectangle")
                    }
                }
                .navigationTitle("Glances")
                .toolbar { Button("Done", action: close) }
            }
            .modifier(AuxiliaryCloseAlert(store: store))
        }
    }

    private struct AuxiliaryCloseAlert: ViewModifier {
        @ObservedObject var store: WebKitWorkspace

        func body(content: Content) -> some View {
            content.background {
                if let request = store.auxiliaryCloseRequest {
                    Color.clear.alert(
                        request.title,
                        isPresented: Binding(
                            get: { store.auxiliaryCloseRequest?.id == request.id },
                            set: { if !$0 { store.resolveAuxiliaryClose(request, close: false) } })
                    ) {
                        Button("Keep Page", role: .cancel) { store.resolveAuxiliaryClose(request, close: false) }
                        Button(request.action, role: .destructive) { store.resolveAuxiliaryClose(request, close: true) }
                    } message: {
                        Text("Closing this page may discard unsaved changes.")
                    }
                } else if let message = store.auxiliaryCloseFailure {
                    Color.clear.alert(
                        "Couldn’t Close Page",
                        isPresented: Binding(
                            get: { store.auxiliaryCloseFailure != nil },
                            set: { if !$0 { store.auxiliaryCloseFailure = nil } })
                    ) {
                        Button("OK") { store.auxiliaryCloseFailure = nil }
                    } message: {
                        Text(message)
                    }
                }
            }
        }
    }
#endif
