#if AVEN_FOLIO
    import SwiftUI
    #if AVEN_FOLIO_EIDOS
        import CAvenFolio
    #endif
    import UniformTypeIdentifiers

    enum FolioMediaPanel: Identifiable {
        case file, link, image(UInt32, FolioMedia)
        var id: String {
            switch self {
            case .file: "file"
            case .link: "link"
            case .image(let id, _): "image-\(id)"
            }
        }
    }

    struct FolioMediaPresentation: ViewModifier {
        @ObservedObject var session: FolioSession
        func body(content: Content) -> some View {
            content
                .fileImporter(
                    isPresented: Binding(
                        get: { session.mediaPanel?.id == "file" },
                        set: { value in
                            if !value && session.mediaPanel?.id == "file" { session.mediaPanel = nil }
                        }), allowedContentTypes: [.image, .audio, .movie]
                ) { result in
                    switch result {
                    case .success(let file):
                        guard !session.importing else { return }
                        session.fileImport = Task { [weak session] in
                            guard !Task.isCancelled else { return }
                            await session?.importMedia(file)
                        }
                    case .failure(let error): session.mediaError = error.localizedDescription
                    }
                }
                .onDisappear { session.fileImport?.cancel() }
                .sheet(
                    item: Binding(
                        get: { session.mediaPanel?.id == "file" ? nil : session.mediaPanel },
                        set: { session.mediaPanel = $0 })
                ) { panel in
                    switch panel {
                    case .link: FolioLinkForm(session: session)
                    case .image(let id, let media):
                        FolioImageEditor(session: session, id: id, item: media)
                    case .file: EmptyView()
                    }
                }
                .alert(
                    "Media unavailable",
                    isPresented: Binding(
                        get: { session.mediaError != nil }, set: { if !$0 { session.mediaError = nil } })
                ) {
                    Button("OK") { session.mediaError = nil }
                } message: {
                    Text(session.mediaError ?? "")
                }
        }
    }

    struct FolioMediaActions: View {
        @ObservedObject var session: FolioSession
        let media: FolioMedia

        #if AVEN_FOLIO_EIDOS
            // Measure with the system font and elide whole graphemes, preserving
            // the extension. The custom hover hint shows the original name.
            private var caption: String {
                let name = media.displayName.components(separatedBy: .controlCharacters).joined(separator: " ")
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
                if (name as NSString).size(withAttributes: attributes).width <= 126 { return name }
                var count = min(name.count / 2, 16)
                while count > 0 {
                    let candidate = String(name.prefix(count)) + "…" + String(name.suffix(count))
                    if (candidate as NSString).size(withAttributes: attributes).width <= 126 { return candidate }
                    count -= 1
                }
                return "…"
            }

            private func actions(compact: Bool) -> some View {
                let id = session.status.selection
                let visible = id.map { session.wantsPlayer($0, item: media) } ?? false
                let kind: UInt8 =
                    switch media.kind {
                    case .page: 1
                    case .image: 2
                    case .video, .audio: 3
                    default: 4
                    }
                return EidosFolioSurface(
                    create: { aven_folio_context_create(compact) },
                    snapshot: Data([kind, visible ? 1 : 0]) + Data(caption.utf8),
                    onIntent: { intent in
                        guard let id, id == session.status.selection, session.selectedMedia == media,
                            session.wantsPlayer(id, item: media) == visible
                        else { return }
                        if intent == Data([3]) && visible {
                            session.hidePlayer(id)
                        } else if intent == Data([2]) && !visible {
                            session.openMedia()
                        }
                    }
                )
                .frame(width: compact ? 119 : 264, height: 28)
            }

            var body: some View {
                ViewThatFits(in: .horizontal) {
                    actions(compact: false)
                        .modifier(
                            FolioContextHint(
                                tip: FolioTooltip(title: media.displayName),
                                target: CGRect(x: 0, y: 0, width: 128, height: 28)))
                    actions(compact: true)
                }
                .id(session.status.selection)
                .id(media.kind)
                .id(media.source)
                .padding(.leading, 6).modifier(FolioControlPlate())
            }
        #else
            private var action: (label: String, icon: String) {
                if media.kind == .page { return ("Open link", "arrow.up.right") }
                if media.kind == .image { return ("Edit image", "pencil") }
                if let id = session.status.selection, session.wantsPlayer(id, item: media) {
                    return ("Hide player", "minus")
                }
                return (media.kind.local ? "Play" : "Show player", "play.fill")
            }

            var body: some View {
                HStack(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            Text(media.displayName).lineLimit(1).truncationMode(.middle)
                                .frame(minWidth: 76, idealWidth: 128, maxWidth: 138, alignment: .leading)
                                .font(.callout).foregroundStyle(.primary.opacity(0.76)).folioTooltip(media.displayName)
                            Divider().frame(height: 18)
                        }
                        EmptyView()
                    }
                    Button {
                        if let id = session.status.selection, session.wantsPlayer(id, item: media) {
                            session.hidePlayer(id)
                        } else {
                            session.openMedia()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(avenSymbol: action.icon)
                            Text(action.label).fontWeight(.medium)
                        }.padding(.horizontal, 6).frame(height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).fixedSize()
                }.padding(.leading, 6).modifier(FolioControlPlate())
            }
        #endif
    }

    struct FolioLinkForm: View {
        @ObservedObject var session: FolioSession
        @Environment(\.dismiss) private var dismiss
        @State var url = ""
        @State var title = ""
        #if AVEN_FOLIO_EIDOS
            @State private var oversized = false
        #else
            @FocusState private var focus: Bool
        #endif
        private var media: FolioMedia? { FolioMedia.namedLink(url, title: title) }

        #if AVEN_FOLIO_EIDOS
            private var snapshot: Data {
                let provider = FolioMedia.link(url)?.kind.title ?? ""
                let state: UInt8
                if provider.isEmpty {
                    state = url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1
                } else {
                    state = media == nil ? 2 : 3
                }
                var data = Data([state, UInt8(provider.utf8.count)])
                data.append(contentsOf: provider.utf8)
                data.append(contentsOf: url.utf8)
                data.append(0)
                data.append(contentsOf: title.utf8)
                return data
            }

            private func updateDraft(_ data: Data) {
                if data == Data([2]) { oversized = true; return }
                guard let action = data.first, action <= 1, let separator = data.dropFirst().firstIndex(of: 0) else {
                    return
                }
                let input = String(decoding: data[1..<separator], as: UTF8.self)
                let name = String(decoding: data[(separator + 1)...], as: UTF8.self)
                oversized = false
                url = input
                title = name
                if action == 1, let item = FolioMedia.namedLink(input, title: name) {
                    insert(item)
                }
            }

            private func insert(_ item: FolioMedia) {
                guard session.mediaPanel?.id == "link" else { return }
                session.applyMedia(item)
                dismiss()
            }

            var body: some View {
                VStack(spacing: 16) {
                    EidosFolioSurface(
                        create: { aven_folio_link_form_create() }, snapshot: snapshot, onIntent: updateDraft
                    )
                    .frame(
                        width: 432,
                        height: url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !oversized ? 104 : 136)
                    HStack {
                        Spacer()
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                        Button("Add to Folio") {
                            if let media, !oversized { insert(media) }
                        }.keyboardShortcut(.defaultAction).disabled(oversized || media == nil)
                    }
                }
                .padding(22).frame(width: 476).fixedSize(horizontal: false, vertical: true)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        #else
            var body: some View {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Add media link").font(.system(size: 17, weight: .semibold))
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Paste a video or music link", text: $url).focused($focus)
                            .accessibilityLabel("Video or music link")
                        if let link = FolioMedia.link(url) {
                            TextField("Title (optional)", text: $title).accessibilityLabel("Card title")
                            if media != nil {
                                HStack {
                                    Text(link.kind.title).fontWeight(.medium)
                                    Spacer()
                                    Text("Preview loads on the canvas.")
                                }.font(.callout).foregroundStyle(.primary.opacity(0.76)).padding(.top, 6)
                            } else {
                                Text("Shorten the title to add this link.").foregroundStyle(.red)
                            }
                        } else {
                            if !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("Copy the full link from the video or music app’s Share menu.")
                                    .foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                            Text("Supports YouTube, YouTube Music, Spotify and Apple Music.")
                                .foregroundStyle(.primary.opacity(0.76)).font(.callout)
                        }
                    }.textFieldStyle(.roundedBorder).controlSize(.large)
                    HStack {
                        Spacer()
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                        Button("Add to Folio") {
                            guard let media else { return }
                            session.applyMedia(media)
                            dismiss()
                        }.keyboardShortcut(.defaultAction).disabled(media == nil)
                    }
                }.padding(22).frame(width: 476).fixedSize(horizontal: false, vertical: true)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .onAppear { focus = true }
            }
        #endif
    }

#endif
