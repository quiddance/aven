import AvenKit
import SwiftUI

#if AVEN_FOLIO
    import CAvenFolio
#endif

private struct NewFolioButton<Label: View>: View {
    let store: AvenStore
    let library: FolioLibrary
    @ViewBuilder var label: () -> Label
    @State private var failure: String?

    var body: some View {
        Button {
            #if AVEN_FOLIO
                do {
                    guard let session = FolioSession() else { throw CocoaError(.fileWriteUnknown) }
                    store.selectedFolioID = try library.create(drawing: session.drawing)
                    failure = nil
                } catch { failure = "Couldn’t create Folio. " + error.localizedDescription }
            #endif
        } label: {
            label()
        }
        if let failure { Text(failure).font(.callout).foregroundStyle(.secondary) }
    }
}

struct FolioList: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var library: FolioLibrary
    @State private var query = ""
    @State private var recoveryError: UUID?
    @State private var showTrash = false
    @State private var problem: String?
    @State private var confirmation: Removal?

    private struct Removal: Identifiable {
        let entry: FolioLibrary.Entry
        let generation: UUID
        let permanent: Bool
        var id: UUID { entry.id }
    }

    var body: some View {
        VStack(spacing: 12) {
            LibrarySearchField(prompt: "Search Folios…", text: $query)
            NewFolioButton(store: store, library: library) {
                HStack {
                    Image(avenSymbol: "plus")
                    Text("New Folio").fontWeight(.medium)
                    Spacer()
                }.padding(10).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(AvenButtonStyle(layout: .row))
            #if AVEN_FOLIO_FILES
                if store.folioFileActivity != nil {
                    FolioFileProgress(store: store)
                } else {
                    Button {
                        FolioDocuments.choose(in: store)
                    } label: {
                        HStack {
                            Image(avenSymbol: "arrow.down.to.line").accessibilityHidden(true)
                            Text("Import Folio…")
                            Spacer()
                        }.padding(.horizontal, 10)
                    }.buttonStyle(AvenButtonStyle(layout: .row)).disabled(!available)
                }
            #endif
            if let failure = library.failure {
                Text(failure).font(.callout).foregroundStyle(.secondary)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.secondary) }
            let trash = library.trash.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            let entries = library.entries.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            let recoveries = library.recoveries.filter {
                query.isEmpty || $0.entry.name.localizedCaseInsensitiveContains(query)
            }
            if entries.isEmpty && recoveries.isEmpty && trash.isEmpty && !query.isEmpty {
                Text("No matching Folios").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(recoveries) { recovery in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(recovery.entry.name).fontWeight(.medium).lineLimit(2)
                            if library.entry(recovery.id) != nil {
                                Text("Some media is missing from the original.")
                            } else {
                                Text(
                                    recovery.incompatible
                                        ? "This version of Aven can’t read the original."
                                        : "The original couldn’t open.")
                            }
                            Text(
                                "Local backup · \(recovery.entry.modified.formatted(date: .abbreviated, time: .shortened))"
                            )
                            .foregroundStyle(.secondary)
                            Button("Open Recovered Copy") {
                                do {
                                    store.selectedFolioID = try library.recover(recovery.id)
                                    recoveryError = nil
                                    query = ""
                                } catch {
                                    recoveryError = recovery.id
                                }
                            }
                            .accessibilityLabel("Open recovered copy of \(recovery.entry.name)")
                            .help("Create a private copy on this Mac. The original stays unchanged.")
                            if recoveryError == recovery.id {
                                Text("Couldn’t save the copy. Check free space and file access, then try again.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityElement(children: .contain)
                    }
                    ForEach(entries) { entry in
                        let selected = store.selectedFolioID == entry.id
                        HStack(spacing: 2) {
                            Button {
                                store.selectedFolioID = entry.id
                                problem = nil
                            } label: {
                                HStack {
                                    Image(avenSymbol: "doc.text").accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.name).lineLimit(1).fontWeight(.medium)
                                        #if AVEN_FOLIO_SHARING
                                            if entry.objectIDs != nil && !store.isSpaceLocked(store.space.id)
                                                && !store.isPrivate
                                                && store.isProfileAccessible(store.selectedProfileID)
                                            {
                                                FolioApprovalHost(store: store, entry: entry) { approvals in
                                                    VStack {
                                                        if !approvals.requests.isEmpty {
                                                            Text("Approval requested").font(.caption.weight(.medium))
                                                        }
                                                    }
                                                }
                                            }
                                        #endif
                                        if library.unsaved.contains(entry.id) {
                                            Text("Not saved").font(.caption).foregroundStyle(.red)
                                        }
                                    }
                                    Spacer()
                                }.padding(10).contentShape(Rectangle())
                            }.buttonStyle(AvenButtonStyle(layout: .row)).help(entry.name)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityAction(named: "Duplicate") { duplicate(entry.id) }
                                .accessibilityAction(named: "Move to Trash") { ask(entry) }
                            menu(entry)
                        }
                        .background(.primary.opacity(selected ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 9))
                        .contextMenu { actions(entry) }
                    }
                    if !trash.isEmpty {
                        DisclosureGroup("Trash (\(trash.count))", isExpanded: $showTrash) {
                            ForEach(trash) { item in
                                HStack(spacing: 4) {
                                    Text(item.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    Button("Restore") { restore(item.id) }
                                        .accessibilityLabel("Restore \(item.name)")
                                    menu(item, permanent: true)
                                }.padding(.vertical, 5)
                                    .contextMenu { actions(item, permanent: true) }
                                    .accessibilityElement(children: .contain)
                            }
                        }.padding(.top, 10)
                    }
                }
            }
        }.padding(.horizontal, 12).onAppear { library.load() }
            .onChange(of: library.entries.first?.id) {
                if store.selectedFolioID == library.entries.first?.id { query = "" }
            }
            .alert(item: $confirmation) { request in
                let title =
                    request.permanent
                    ? "Delete “\(request.entry.name)” permanently?" : "Move “\(request.entry.name)” to Trash?"
                let message = removalMessage(request)
                return Alert(
                    title: Text(title), message: Text(message),
                    primaryButton: .destructive(Text(request.permanent ? "Delete Permanently" : "Move to Trash")) {
                        remove(request)
                    }, secondaryButton: .cancel())
            }
    }

    private func removalMessage(_ request: Removal) -> String {
        if request.permanent {
            return "This removes the drawing, its local media and its recovery copy from this Mac. You can’t undo this."
        }
        var message = "This closes the Folio in every window. You can restore it from Trash."
        if request.entry.objectIDs != nil {
            message += " Shared links stay active. To revoke access, choose Stop Sharing in the Folio first."
        }
        return message
    }

    private func menu(_ entry: FolioLibrary.Entry, permanent: Bool = false) -> some View {
        Menu {
            actions(entry, permanent: permanent)
        } label: {
            Image(avenSymbol: "ellipsis").frame(width: 26, height: 26).contentShape(Rectangle())
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .icon(28)))
            .accessibilityLabel("Actions for \(entry.name)").help("Folio actions")
    }

    @ViewBuilder private func actions(_ entry: FolioLibrary.Entry, permanent: Bool = false) -> some View {
        if permanent {
            Button("Restore") { restore(entry.id) }
            Button("Delete Permanently…", role: .destructive) { ask(entry, permanent: true) }
        } else {
            Button("Open in Tab") { store.openFolio(entry.id, split: false) }
            Button("Add to Split View") { store.openFolio(entry.id, split: true) }.disabled(!store.canAddSplit)
            #if AVEN_FOLIO_FILES
                Menu("Export") { FolioExportActions(store: store, id: entry.id) }
                    .disabled(!available || store.folioFileActivity != nil)
            #endif
            Divider()
            Button("Duplicate") { duplicate(entry.id) }
            Button("Move to Trash…", role: .destructive) { ask(entry) }
        }
    }

    private var available: Bool {
        !store.isPrivate && !store.isSpaceLocked(store.space.id) && store.isProfileAccessible(store.selectedProfileID)
    }

    private func ready(_ id: UUID) -> Bool {
        guard available else { return false }
        #if AVEN_FOLIO
            guard FolioSession.prepareForLibraryAction(id, in: library) else {
                problem = "Wait for the media import to finish, then try again."
                return false
            }
        #endif
        return true
    }

    private func duplicate(_ id: UUID) {
        guard ready(id) else { return }
        do {
            store.selectedFolioID = try library.duplicate(id)
            query = ""
            problem = nil
        } catch { problem = "Couldn’t copy this Folio. Check its media and the free space on this Mac." }
    }

    private func restore(_ id: UUID) {
        guard available else { return }
        do {
            try library.restore(id)
            store.selectedFolioID = id
            query = ""
            problem = nil
        } catch { problem = "Couldn’t restore this Folio. Check file access and try again." }
    }

    private func shared(_ entry: FolioLibrary.Entry) throws -> Bool {
        #if AVEN_FOLIO_SHARING
            return try FolioSharing.local(store: store).publication(entry.id) != nil
        #else
            if try library.needsSharingClient(entry) { throw CocoaError(.fileReadNoPermission) }
            return false
        #endif
    }

    private func ask(_ entry: FolioLibrary.Entry, permanent: Bool = false) {
        guard available else { return }
        if permanent {
            do {
                if try shared(entry) {
                    problem = "Restore this Folio and choose Share → Stop Sharing before deleting it permanently."
                    return
                }
            } catch {
                problem = "Sharing status unavailable. Restore this Folio in a sharing-enabled build to check access."
                return
            }
        }
        problem = nil
        confirmation = Removal(entry: entry, generation: library.generation(entry.id), permanent: permanent)
    }

    private func remove(_ request: Removal) {
        guard available, library.generation(request.id) == request.generation else { return }
        do {
            if request.permanent {
                try library.deletePermanently(request.id, generation: request.generation) { try shared(request.entry) }
            } else {
                guard ready(request.id) else { return }
                try store.trashFolio(request.id)
                showTrash = true
            }
            problem = nil
        } catch {
            problem =
                request.permanent
                ? "Couldn’t delete this Folio. Check sharing and file access."
                : "Couldn’t save this Folio or move it to Trash. Your edits are still open."
        }
    }
}

struct FolioPane: View {
    static let headerHeight: CGFloat = 44

    #if AVEN_FOLIO
        static let available = true
    #else
        static let available = false
    #endif
    @ObservedObject var store: AvenStore
    @ObservedObject var library: FolioLibrary
    let id: UUID?
    let tabID: UUID?

    var body: some View {
        Group {
            #if AVEN_FOLIO
                if let id, let entry = library.entry(id) {
                    FolioEditor(store: store, library: library, entry: entry, tabID: tabID).id(library.generation(id))
                } else if tabID == nil {
                    FolioEmptyState(hasFolios: !library.entries.isEmpty || !library.recoveries.isEmpty) {
                        NewFolioButton(store: store, library: library) { Text("New Folio") }
                    }
                } else {
                    Text("This Folio isn’t available.").foregroundStyle(.secondary)
                }
            #else
                Text("Folios aren’t available in this build.")
            #endif
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: BrowserShape.cornerRadius))
    }
}

#if AVEN_FOLIO
    struct FolioEmptyState<Action: View>: View {
        let hasFolios: Bool
        @ViewBuilder var action: () -> Action

        var body: some View {
            VStack(spacing: 16) {
                SkyIllustration(subject: .folio).padding(.horizontal, 12)
                Text(hasFolios ? "Choose a Folio or start fresh." : "A little room to create.")
                    .font(.system(size: 17, weight: .medium))
                    .multilineTextAlignment(.center).padding(.horizontal, 12)
                    .accessibilityAddTraits(.isHeader)
                action().buttonStyle(AvenButtonStyle()).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private struct FolioEditor: View {
        @ObservedObject var store: AvenStore
        @ObservedObject var library: FolioLibrary
        let entry: FolioLibrary.Entry
        let tabID: UUID?
        @State private var session: FolioSession?

        var body: some View {
            let split = tabID != nil && store.space.activeSplit != nil
            VStack(spacing: 0) {
                HStack {
                    TextField(
                        "Untitled Folio",
                        text: Binding(
                            get: { library.entry(entry.id)?.title ?? "" },
                            set: {
                                store.renameFolio(entry.id, title: $0)
                                #if AVEN_FOLIO_SHARING
                                    session?.live?.changed()
                                    FolioApprovals.edited(store, id: entry.id)
                                #endif
                            }
                        )
                    ).font(.headline).textFieldStyle(.plain).accessibilityLabel("Folio title")
                        .frame(minWidth: split ? 0 : 72, maxWidth: .infinity).help("Rename Folio")
                    if split {
                        // Leave the center free for SplitBoard's hover controls without shifting the title.
                        Color.clear.frame(width: SplitTileControls.size.width).allowsHitTesting(false)
                    }
                    Group {
                        if library.unsaved.contains(entry.id) {
                            Button {
                                library.update(entry.id)
                                #if AVEN_FOLIO_SHARING
                                    FolioApprovals.edited(store, id: entry.id)
                                #endif
                            } label: {
                                ViewThatFits(in: .horizontal) {
                                    Text("Not saved · Retry")
                                    Text("Retry")
                                }
                            }.foregroundStyle(.red).accessibilityLabel("Not saved · Retry")
                        } else {
                            ViewThatFits(in: .horizontal) {
                                Text("Saved on this Mac").font(.caption).foregroundStyle(.secondary)
                                Text("Saved").font(.caption).foregroundStyle(.secondary)
                            }.accessibilityLabel("Saved on this Mac")
                        }
                    }
                    .frame(minWidth: 0, maxWidth: split ? .infinity : nil, alignment: .trailing)
                    #if AVEN_FOLIO_SHARING
                        if let session, !store.isPrivate, !store.isSpaceLocked(store.space.id),
                            store.isProfileAccessible(store.selectedProfileID)
                        {
                            FolioOnlineView(people: session.people)
                        }
                        FolioApprovalHost(store: store, entry: entry) { approvals in
                            FolioShareButton(store: store, entry: entry, approvals: approvals, session: session)
                        }.id(entry.id)
                            .disabled(store.isPrivate || store.isSpaceLocked(store.space.id) || session == nil)
                    #endif
                    #if AVEN_FOLIO_FILES
                        if store.folioFileActivity == nil {
                            Menu {
                                FolioExportActions(store: store, id: entry.id)
                            } label: {
                                Image(avenSymbol: "arrow.down.to.line")
                            }.menuStyle(.borderlessButton).fixedSize()
                                .accessibilityLabel("Export Folio").help("Export Folio")
                                .disabled(!FolioDocuments.available(store))
                        } else if tabID != nil {
                            FolioFileProgress(store: store)
                        }
                    #endif
                    if tabID == nil {
                        Button("Open in Tab") { store.openFolio(entry.id, split: false) }
                            .disabled(store.isSpaceLocked(store.space.id))
                    }
                }.padding(.horizontal, 14).frame(height: FolioPane.headerHeight)
                Divider()
                if let session {
                    FolioTools(session: session) {
                        if let tabID, store.selectedTab?.id != tabID { store.selectTab(tabID) }
                    }.id(ObjectIdentifier(session))
                } else {
                    AvenUnavailableView(
                        "Can’t open Folio", avenSymbol: "doc.text",
                        description: Text("Your file is still on this Mac."))
                }
            }
            .onChange(of: store.workspace.shortcutOverrides(for: .macOS)) {
                session?.shortcuts = FolioShortcuts(store.shortcutController())
            }
            .onChange(of: entry.drawing, initial: true) {
                guard entry.drawing != session?.drawing else { return }
                let next = FolioSession(entry.drawing)
                next?.shortcuts = FolioShortcuts(store.shortcutController())
                next?.mediaDirectory = library.mediaDirectory(entry.id)
                #if AVEN_FOLIO_SHARING
                    if let session { next?.restoreCamera(from: session) }
                #endif
                next?.browser = store
                next?.folioTabID = tabID
                session?.fileImport?.cancel()
                session?.save = nil
                next?.bindDrawing(to: library, entry: entry) { [weak store, id = entry.id] in
                    #if AVEN_FOLIO_SHARING
                        FolioApprovals.edited(store, id: id)
                    #endif
                }
                session = next
            }
        }
    }

    #if AVEN_FOLIO_EIDOS
        // The host receives hover locations for the whole surface. Keep the hint
        // anchored to the corresponding Eidos child without intercepting clicks.
        struct FolioContextHint: ViewModifier {
            let tip: FolioTooltip
            let target: CGRect
            @State private var inside = false
            @State private var visible = false
            @Environment(\.controlActiveState) private var active

            func body(content: Content) -> some View {
                content
                    .onContinuousHover { phase in
                        if case .active(let point) = phase {
                            inside = target.contains(point)
                        } else {
                            inside = false
                        }
                    }
                    .onChange(of: active) { _, value in if value == .inactive { inside = false } }
                    .onChange(of: tip) { _, _ in inside = false }
                    .task(id: inside) {
                        visible = false
                        guard inside else { return }
                        do { try await Task.sleep(for: FolioTooltip.delay) } catch { return }
                        visible = true
                    }
                    .folioTooltipTarget(inside && visible ? tip : nil, button: target)
            }
        }
    #endif

    struct FolioTools: View {
        @ObservedObject var session: FolioSession
        let activate: () -> Void
        @State private var toolsHeight: CGFloat = 0
        @State private var showingToolTip = false
        @Environment(\.accessibilityReduceTransparency) private var opaque
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            FolioCanvas(session: session, activate: activate)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(FolioMediaPresentation(session: session))
                .overlay {
                    FolioNavigation(
                        session: session, state: session.navigation, toolsHeight: toolsHeight, activate: activate)
                }
                .overlay(alignment: .top) {
                    if session.importing && session.loadingCard == nil {
                        ProgressView("Adding to Folio…").padding(12).background(
                            .regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    } else if let error = session.failure {
                        Text(error).foregroundStyle(.red).padding(8).background(.background, in: Capsule()).padding(16)
                    }
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 10) {
                        Group {
                            if session.tool == .connect {
                                FolioConnectionPrompt(session: session)
                            } else if session.tool == .select && session.status.multiple > 1 {
                                let action: FolioAction = session.status.grouped ? .ungroup : .group
                                #if AVEN_FOLIO_EIDOS
                                    let key = session.shortcuts.keyLabel(action)
                                    let count = UInt32(clamping: session.status.multiple).littleEndian
                                    let snapshot =
                                        Data([0, session.status.grouped ? 1 : 0])
                                        + withUnsafeBytes(of: count) { Data($0) } + Data((key ?? "").utf8)
                                    EidosFolioSurface(
                                        create: { aven_folio_context_create(false) }, snapshot: snapshot,
                                        onIntent: { data in
                                            guard data == Data([session.status.grouped ? 1 : 0]),
                                                session.available(action)
                                            else { return }
                                            activate()
                                            session.perform(action)
                                        }
                                    )
                                    .frame(width: 205, height: 28)
                                    .modifier(
                                        FolioContextHint(
                                            tip: FolioTooltip(title: action.rawValue, key: key),
                                            target: CGRect(x: 121, y: 0, width: 84, height: 28))
                                    )
                                    .padding(.horizontal, 6).frame(height: 38)
                                    .modifier(FolioControlPlate())
                                #else
                                    HStack(spacing: 10) {
                                        Text("\(session.status.multiple) selected").foregroundStyle(.secondary)
                                        Divider().frame(height: 16)
                                        Button(action.rawValue) {
                                            activate()
                                            session.perform(action)
                                        }.buttonStyle(.plain).fontWeight(.semibold)
                                            .folioTooltip(action.rawValue, key: session.shortcuts.keyLabel(action))
                                            .accessibilityHint(session.toolHelp(action))
                                    }
                                    .font(.system(size: 13))
                                    .padding(.horizontal, 12).frame(height: 38)
                                    .modifier(FolioControlPlate())
                                #endif
                            } else if session.tool == .select, let link = session.status.link,
                                let id = session.status.selection
                            {
                                FolioConnectionBar(session: session, id: id, link: link).id(id)
                            } else if session.tool == .select, let media = session.selectedMedia {
                                FolioMediaActions(session: session, media: media)
                            } else if let target = session.styleTarget, let style = session.style(for: target) {
                                FolioInspector(session: session, target: target, style: style).id(target)
                            } else if let hint = session.tool.hint {
                                Text(hint).font(.callout).lineLimit(1)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(.background, in: Capsule()).allowsHitTesting(false)
                            }
                        }
                        .opacity(showingToolTip ? 0 : 1)
                        FolioToolbar(session: session, activate: activate)
                            .onPreferenceChange(FolioTipAnchor.self) { showingToolTip = $0 != nil }
                            .padding(7)
                            .background {
                                let plate = RoundedRectangle(cornerRadius: 17, style: .continuous)
                                if opaque {
                                    plate.fill(Color(nsColor: .windowBackgroundColor))
                                } else {
                                    plate.fill(.regularMaterial)
                                }
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 17, style: .continuous)
                                    .strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.14))
                            }
                            .shadow(color: .black.opacity(0.13), radius: 10, y: 4)
                            .accessibilityElement(children: .contain).accessibilityLabel("Drawing tools")
                    }
                    .padding(.horizontal, 12).padding(.bottom, 18)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { toolsHeight = $0 }
                }
                .folioTooltipOverlay()
        }
    }
#endif
