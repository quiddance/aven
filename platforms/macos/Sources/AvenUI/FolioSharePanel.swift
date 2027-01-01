#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import SwiftUI
    #if AVEN_FOLIO_EIDOS
        import CAvenFolio
        import EidosHost
    #endif

    struct FolioShareButton: View {
        @ObservedObject var store: AvenStore
        let entry: FolioLibrary.Entry
        @ObservedObject var approvals: FolioApprovals
        let session: FolioSession?
        private struct LiveKey: Equatable {
            let space: UUID
            let profile: UUID
            let session: ObjectIdentifier?
            let published: Bool
            let available: Bool
        }
        @State private var presented = false

        var body: some View {
            let count = approvals.requests.count
            let label = count == 0 ? "Share Folio" : "Share Folio, approval requested (\(count))"
            let description = approvals.syncFailed ? label + ", changes pending" : label
            Button {
                presented.toggle()
            } label: {
                Image(avenSymbol: "square.and.arrow.up", size: 16)
                    .overlay(alignment: .topTrailing) {
                        if approvals.syncFailed && count == 0 {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                                .offset(x: 7, y: -7)
                        } else if count > 0 {
                            Text("\(count)").font(.caption2.bold()).foregroundStyle(.white)
                                .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                                .background(Color.accentColor, in: Capsule()).offset(x: 9, y: -8)
                        }
                    }
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(30)))
            .help(description).accessibilityLabel(description)
            .task(
                id: LiveKey(
                    space: store.space.id, profile: store.selectedProfileID,
                    session: session.map(ObjectIdentifier.init), published: approvals.status != nil,
                    available: entry.objectIDs != nil && !store.isPrivate && !store.isSpaceLocked(store.space.id)
                        && store.isProfileAccessible(store.selectedProfileID))
            ) {
                guard let session, entry.objectIDs != nil, !store.isSpaceLocked(store.space.id),
                    store.isProfileAccessible(store.selectedProfileID),
                    let client = try? FolioSharing.local(store: store)
                else { return }
                let live = FolioLive(local: entry.id, canvas: session)
                session.live = live
                defer {
                    live.stop()
                    if session.live === live { session.live = nil }
                }
                await live.observe(client, monitor: approvals)
            }
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                if let client = try? FolioSharing.local(store: store) {
                    FolioSharePanel(
                        client: client, id: entry.id, title: entry.name, publication: try? client.publication(entry.id),
                        approvals: approvals)
                } else {
                    Text("Sharing is unavailable here.").padding()
                }
            }
        }
    }

    struct FolioSharePanel: View {
        let client: FolioSharing
        let id: UUID
        let title: String
        @State var publication: FolioShareVault.Record?
        @ObservedObject var approvals: FolioApprovals
        private var status: FolioSharing.Status? { approvals.status }
        private var busy: Bool { approvals.busy || approvals.sending }
        @State private var contacts = [UUID: FolioShareVault.NamedContact]()
        @State private var ready = false
        @State private var error: String?
        @State private var notice: String?
        @State private var remembered = Set<String>()
        @State private var editor = false
        @State private var stopping = false
        @State private var needsPublish = false
        private struct Recovery {
            let publication: String
            let revision: Int
        }
        @State private var recovery: Recovery?

        var body: some View {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Share Folio").font(.headline)
                        Text(title).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    if publication != nil || error != nil {
                        Button {
                            perform {}
                        } label: {
                            Image(avenSymbol: "arrow.clockwise")
                        }
                        .buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Refresh access")
                        .accessibilityLabel("Refresh access")
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else if let notice {
                    Label(notice, avenSymbol: "checkmark").foregroundStyle(.secondary)
                }
                if let publication {
                    shared(publication)
                } else if ready {
                    FolioShareChoices(contacts: contacts) { visibility, trusted in
                        guard !busy, publication == nil, ready, trusted.map({ contacts[$0] != nil }) ?? true else {
                            return
                        }
                        perform(confirmed: true) {
                            let url = try await client.publish(id, visibility: visibility)
                            if visibility != .invite {
                                copy(url)
                            } else if let trusted {
                                copy(try await client.inviteAgain(id, contactID: trusted, editor: false))
                            } else {
                                copy(try await client.invite(id, editor: false))
                            }
                        }
                    }
                }
                #if AVEN_FOLIO_DISTRIBUTION
                    Text("Only this Mac can manage access. If you lose it, you may be unable to stop sharing.")
                        .font(.caption).foregroundStyle(.secondary)
                #else
                    Text("Preview links work only on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                #endif
            }
            .frame(width: 312, alignment: .leading).padding(16)
            .fixedSize(horizontal: false, vertical: true)
            .disabled(busy)
            .onChange(of: approvals.requests) {
                remembered.formIntersection(approvals.requests.map(\.digest))
            }
            .onChange(of: approvals.lastSent) {
                publication = try? client.publication(id)
                needsPublish = false
                if !ready || status == nil { perform {} }
            }
            .onChange(of: approvals.sending) {
                if !approvals.sending && !ready { perform {} }
            }
            .onAppear { perform {} }
            .onChange(of: stopping || recovery != nil) { _, shown in approvals.confirming = shown }
            .onDisappear { approvals.confirming = false }
            .alert(
                "Keep both versions?",
                isPresented: Binding(get: { recovery != nil }, set: { if !$0 { recovery = nil } }),
                presenting: recovery
            ) { choice in
                Button("Cancel", role: .cancel) {}
                Button("Keep Both") {
                    perform {
                        _ = try await client.keepBoth(
                            id, publication: choice.publication, revision: choice.revision)
                        approvals.resetSync()
                        notice = "Your edits are in a private copy in the Library."
                    }
                }
            } message: { _ in
                Text("Save your edits as a private copy in the Library and load the shared version here.")
            }
            .alert("Stop sharing this Folio?", isPresented: $stopping) {
                Button("Cancel", role: .cancel) {}
                Button("Stop Sharing", role: .destructive) {
                    stopSharing()
                }
            } message: {
                Text("The link and all invitations will stop working. Your local Folio will stay on this Mac.")
            }
        }

        private func stopSharing() {
            perform {
                try await client.makePrivate(id)
                approvals.resetSync()
                editor = false
                notice = "This Folio is private."
            }
        }

        @ViewBuilder private func shared(_ record: FolioShareVault.Record) -> some View {
            let restricted = record.visibility == .invite
            if record.withdrawalPending == true {
                Text("The link may still work. New edits stay on this Mac until sharing stops.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry Stop Sharing") { stopSharing() }
            } else if record.revision == 0 {
                Text("Sharing hasn’t finished. Retry to confirm publication.")
                Button("Retry") { perform { _ = try await client.publish(id, visibility: record.visibility) } }
            } else {
                if !approvals.requests.isEmpty {
                    review(record)
                    Divider()
                }
                HStack {
                    Label(
                        restricted ? "Invite only" : "Anyone with the link",
                        avenSymbol: restricted ? "lock.fill" : "globe"
                    )
                    .fontWeight(.medium)
                    Spacer()
                    if !restricted {
                        Button("Copy Link") {
                            do { try copy(client.publicURL(id)) } catch { self.error = "Couldn’t copy the link." }
                        }
                    }
                }
                if let status {
                    if status.revision > record.revision {
                        let localChanges = needsPublish || approvals.syncFailed
                        Text(
                            localChanges
                                ? "The shared version changed. Keep both to save your edits as a private copy."
                                : "A newer version is available."
                        )
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Get Changes") {
                                perform {
                                    try await client.update(id)
                                    approvals.resetSync()
                                    notice = "Changes saved on this Mac."
                                }
                            }
                            if localChanges {
                                Button("Keep Both…") {
                                    recovery = Recovery(publication: record.id, revision: status.revision)
                                }
                            }
                        }
                    } else if approvals.sending {
                        Text("Updating shared copy…").foregroundStyle(.secondary)
                    } else if needsPublish || approvals.syncFailed {
                        Button("Publish Changes") {
                            perform {
                                try await client.update(id); approvals.resetSync(); notice = "Changes published."
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Text("Changes are shared automatically.").foregroundStyle(.secondary)
                    }
                    if !restricted && (status.allowsEditors || status.publicEdit) {
                        Toggle(
                            "Anyone with the link can edit",
                            isOn: Binding(
                                get: { status.publicEdit && status.allowsEditors },
                                set: { enabled in
                                    perform { try await client.setPublicEditing(id, enabled: enabled) }
                                })
                        ).disabled(!status.allowsEditors).toggleStyle(.switch).controlSize(.small)
                    }
                    if restricted || (status.allowsEditors && !status.publicEdit) {
                        Divider()
                        invitations(status)
                    }
                    let rows = status.pending.filter { $0.contact == nil }.count + status.grants.count
                    if rows > 0 {
                        Divider()
                        ScrollView { people(status) }.frame(height: CGFloat(min(rows, 3)) * 48)
                    }
                }
            }
            if record.withdrawalPending != true {
                Divider()
                Button("Stop Sharing…", role: .destructive) { stopping = true }
                    .buttonStyle(.plain).foregroundStyle(.red)
            }
        }

        @ViewBuilder private func invitations(_ status: FolioSharing.Status) -> some View {
            #if AVEN_FOLIO_EIDOS
                FolioShareControls(
                    contacts: contacts, published: true, allowsEditors: status.allowsEditors,
                    editor: editor && status.allowsEditors
                ) { action in
                    guard !busy, let current = self.status, let publication, publication.revision > 0,
                        publication.visibility == .invite || (current.allowsEditors && !current.publicEdit)
                    else { return }
                    switch action {
                    case .role(let next):
                        if current.allowsEditors { editor = next }
                    case .invite(let contact, let editing):
                        guard editing == (editor && current.allowsEditors) else { return }
                        if let contact {
                            guard contacts[contact] != nil else { return }
                            perform(confirmed: true) {
                                copy(try await client.inviteAgain(id, contactID: contact, editor: editing))
                            }
                        } else {
                            perform(confirmed: true) { copy(try await client.invite(id, editor: editing)) }
                        }
                    default: break
                    }
                }
            #else
                HStack {
                    if status.allowsEditors {
                        Picker("Invite as", selection: $editor) {
                            Text("Viewer").tag(false)
                            Text("Editor").tag(true)
                        }.labelsHidden().frame(width: 90)
                    } else {
                        Text("Viewer").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !contacts.isEmpty {
                        Menu("Trusted") {
                            ForEach(contacts.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { contact in
                                Button(contacts[contact]?.label ?? "Saved browser") {
                                    perform(confirmed: true) {
                                        let url = try await client.inviteAgain(id, contactID: contact, editor: editor)
                                        copy(url)
                                    }
                                }
                            }
                        }.fixedSize()
                    }
                    Button("New Invite") {
                        perform(confirmed: true) { copy(try await client.invite(id, editor: editor)) }
                    }.buttonStyle(.borderedProminent)
                }
            #endif
        }

        @ViewBuilder private func review(_ record: FolioShareVault.Record) -> some View {
            let requests = approvals.requests
            if requests.count == 1, let invite = requests.first {
                requestCard(invite, record: record).id(invite.digest)
            } else {
                Text("\(requests.count) approval requests").font(.headline)
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(requests, id: \.digest) { invite in
                            requestCard(invite, record: record)
                            Divider()
                        }
                    }
                }.frame(height: 228)
            }
        }

        @ViewBuilder private func requestCard(_ invite: FolioSharing.Invite, record: FolioShareVault.Record)
            -> some View
        {
            if let contact = invite.contact {
                let name = record.visitorName(invite) ?? "Guest"
                let symbols = contact.symbols(for: record.id, digest: invite.digest)
                let code = contact.code(for: record.id, digest: invite.digest)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label(name, avenSymbol: "person").font(.headline).lineLimit(1).help(name)
                        Spacer()
                        Text(invite.editor ? "Editor" : "Viewer").foregroundStyle(.secondary)
                    }
                    Text("Compare with your visitor over a separate chat or call. Approve only if the codes match.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 5) {
                        Text("\(symbols.prefix(4))  \(symbols.suffix(4))").font(.system(size: 25)).lineLimit(1)
                            .minimumScaleFactor(0.7).environment(\.layoutDirection, .leftToRight)
                        Text(code).font(.system(.caption, design: .monospaced)).tracking(2)
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }.padding(.vertical, 9).frame(maxWidth: .infinity)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    Toggle(
                        "Remember this browser on this Mac",
                        isOn: Binding(
                            get: { remembered.contains(invite.digest) },
                            set: { enabled in
                                if enabled {
                                    remembered.insert(invite.digest)
                                } else {
                                    remembered.remove(invite.digest)
                                }
                            }
                        )
                    ).toggleStyle(.checkbox).font(.callout)
                    HStack {
                        Button("Decline") { perform { try await client.cancel(id, digest: invite.digest) } }
                            .accessibilityLabel("Decline \(name)")
                        Spacer()
                        Button(invite.editor ? "Approve Editor" : "Approve Viewer") {
                            let remember = remembered.contains(invite.digest)
                            perform(confirmed: true) {
                                try await client.approve(id, invite: invite, remember: remember)
                                approvals.granted(invite)
                                notice = "Access granted."
                            }
                        }.buttonStyle(.borderedProminent)
                            .accessibilityLabel("Approve \(name) as \(invite.editor ? "editor" : "viewer")")
                    }
                }
            }
        }

        private func people(_ status: FolioSharing.Status) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(status.pending.filter { $0.contact == nil }, id: \.digest) { invite in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Waiting for visitor").fontWeight(.medium)
                            Text(
                                "\(invite.editor ? "Editor" : "Viewer") · Expires in \(Date(timeIntervalSince1970: Double(invite.expires)), style: .relative)"
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Cancel") { perform { try await client.cancel(id, digest: invite.digest) } }
                    }
                }
                ForEach(status.grants, id: \.signer) { member in
                    HStack {
                        let name =
                            publication?.visitorNames?[member.signer]
                            ?? contacts.values.first { $0.contact.signer == member.signer }?.label
                        Label(name ?? "Guest · \(member.signer.suffix(6))", avenSymbol: "person").lineLimit(1)
                        Spacer()
                        Text(member.editor && status.allowsEditors ? "Editor" : "Viewer").foregroundStyle(.secondary)
                        Button("Remove") { perform { try await client.revoke(id, signer: member.signer) } }
                    }
                }
            }
        }

        private func copy(_ url: URL) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(url.absoluteString, forType: .string) {
                notice = "Link copied."
            } else {
                error = "Couldn’t copy the link."
            }
        }

        private func perform(confirmed: Bool = false, _ action: @escaping @MainActor () async throws -> Void) {
            guard !busy else {
                error = Self.message(ShareFailure.busy)
                return
            }
            approvals.beginAction(); error = nil; notice = nil
            Task { @MainActor in
                var released = false
                defer { if !released { approvals.endAction() } }
                do {
                    try await action()
                    publication = try client.publication(id)
                    ready = true
                    contacts = try client.contacts()
                    if let record = publication, record.canSync() {
                        needsPublish = (try? client.snapshot(id).fingerprint()) != record.synced
                        if confirmed {
                            released = true
                            do {
                                guard try await approvals.refreshAfterConfirmation({ try await client.status(id) })
                                else { return }
                            } catch {
                                self.error = "Couldn’t refresh access. Refresh to see the latest list."
                                return
                            }
                        } else {
                            approvals.update(try await client.status(id))
                        }
                        if status?.allowsEditors != true { editor = false }
                    } else {
                        approvals.update(nil)
                    }
                } catch {
                    if let pending = try? client.publication(id) {
                        publication = pending
                        if pending.withdrawalPending == true {
                            approvals.update(nil)
                            approvals.markPending()
                        }
                    }
                    self.error = Self.message(error)
                }
            }
        }

        static func message(_ error: Error) -> String {
            switch error {
            case ShareFailure.tooLarge:
                "Sharing allows 8 MiB for the drawing and 32 MiB for media in up to 64 parts. Try removing large files."
            case ShareFailure.missingMedia: "A file is missing. Restore it before sharing."
            case ShareFailure.conflict, ManagedError.conflict:
                "Versions differ. Refresh to check the shared copy, or keep both versions."
            case ManagedError.storage: "Couldn’t access secure storage on this Mac. Unlock it and retry."
            case ShareFailure.invalid: "Couldn’t read this version of the Folio. Your local file is unchanged."
            case ManagedError.refused: "This action is unavailable. Refresh to check access."
            case ShareFailure.busy: "Another sharing action is in progress. Try again shortly."
            default:
                #if AVEN_FOLIO_DISTRIBUTION
                    "Couldn’t reach the shared copy. Check your connection and retry."
                #else
                    "Couldn’t reach the shared copy. Check the local service and retry."
                #endif
            }
        }
    }

    struct FolioShareChoices: View {
        var contacts = [UUID: FolioShareVault.NamedContact]()
        let publish: (FolioSharing.Visibility, UUID?) -> Void
        @State private var trusted: UUID?
        @State private var selected = FolioSharing.Visibility.invite

        #if AVEN_FOLIO_EIDOS
            var body: some View {
                FolioShareControls(contacts: contacts, publicLink: selected == .publicRead, trusted: trusted) {
                    action in
                    switch action {
                    case .visibility(let mode): selected = mode
                    case .visitor(let id): trusted = id
                    case .publish(let mode, let id):
                        guard mode == selected, mode != .invite || id == trusted else { return }
                        publish(mode, id)
                    default: break
                    }
                }
                .onChange(of: contacts.keys.sorted { $0.uuidString < $1.uuidString }) {
                    if let trusted, contacts[trusted] == nil { self.trusted = nil }
                }
            }
        #else
            var body: some View {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Private · Saved only on this Mac", avenSymbol: "lock.fill").foregroundStyle(.secondary)
                    Divider()
                    choice(
                        "person", "Invite only",
                        trusted == nil
                            ? "Verify a new visitor with a code. Invitations expire after 48 hours."
                            : "This trusted browser can view the Folio without another code.", .invite)
                    choice("globe", "Anyone with the link", "Anyone who has the link can view this Folio.", .publicRead)
                    if selected == .invite && !contacts.isEmpty {
                        Picker("Invite", selection: $trusted) {
                            Text("New visitor").tag(UUID?.none)
                            ForEach(contacts.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                                Text(contacts[id]?.label ?? "Trusted browser").tag(Optional(id))
                            }
                        }
                    }
                    Text("Future edits will be shared automatically.").font(.caption).foregroundStyle(.secondary)
                    Button {
                        publish(selected, selected == .invite ? trusted : nil)
                    } label: {
                        Text(selected == .invite ? "Share & Copy Invite" : "Share & Copy Link").frame(
                            maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }

            private func choice(_ symbol: String, _ title: String, _ detail: String, _ mode: FolioSharing.Visibility)
                -> some View
            {
                Button {
                    selected = mode
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(avenSymbol: symbol, size: 16).frame(width: 30, height: 30)
                            .background(.primary.opacity(0.06), in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).fontWeight(.medium)
                            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if selected == mode { Image(avenSymbol: "checkmark").padding(.top, 8) }
                    }.padding(8).contentShape(Rectangle())
                }.buttonStyle(AvenButtonStyle(layout: .row)).background(
                    .primary.opacity(selected == mode ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10)
                ).accessibilityAddTraits(selected == mode ? .isSelected : [])
            }
        #endif
    }

    #if AVEN_FOLIO_EIDOS
        private struct FolioShareControls: View {
            enum Action {
                case visibility(FolioSharing.Visibility)
                case visitor(UUID?)
                case publish(FolioSharing.Visibility, UUID?)
                case role(Bool)
                case invite(UUID?, Bool)
            }

            let contacts: [UUID: FolioShareVault.NamedContact]
            var published = false
            var allowsEditors = false
            var editor = false
            var publicLink = false
            var trusted: UUID?
            let perform: (Action) -> Void
            @Environment(\.isEnabled) private var enabled

            var body: some View {
                // One immutable menu order per mounted surface. Names and identities stay on the Mac.
                let ids = contacts.keys.sorted { $0.uuidString < $1.uuidString }
                let index = trusted.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                let ready = enabled && (publicLink || trusted == nil || index > 0)
                EidosFolioSurface(
                    create: { aven_folio_sharing_create(published) },
                    snapshot: snapshot(ready, ids.count, index),
                    onIntent: { if ready { receive($0, ids) } },
                    configure: { registry in
                        let names = ids.map { contacts[$0]?.label ?? "Trusted browser" }
                        registry.register("dev.aven.folio.share-menu", version: 1) { label, initial, emit, _ in
                            let menu = ShareMenu(frame: .zero, pullsDown: initial.first == 2)
                            menu.configure(label, initial, names, emit)
                            return EidosNativeComponent(
                                view: menu, update: { menu.apply($0) }, measure: { _ in menu.fittingSize },
                                dispose: { menu.emit = nil })
                        }
                    }
                )
                .id(ids)
                .frame(width: 312, height: published ? 30 : (!publicLink && !ids.isEmpty ? 303 : 267))
            }

            private func snapshot(_ ready: Bool, _ count: Int, _ index: Int) -> Data {
                var bytes = Data([ready ? 1 : 0, publicLink ? 1 : 0, allowsEditors ? 1 : 0, editor ? 1 : 0])
                for n in [count, index] {
                    withUnsafeBytes(of: UInt32(n).littleEndian) { bytes.append(contentsOf: $0) }
                }
                return bytes
            }

            private func receive(_ data: Data, _ ids: [UUID]) {
                guard data.count == 2 || data.count == 6, data[1] <= 1 else { return }
                let flag = data[1] == 1
                if data.count == 2 {
                    if !published, data[0] == 0 { perform(.visibility(flag ? .publicRead : .invite)) }
                    if published, data[0] == 3, flag == editor { perform(.invite(nil, flag)) }
                    return
                }
                let index = Int(
                    data.dropFirst(2).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
                if published, data[0] == 4, allowsEditors, index <= 1 {
                    perform(.role(index == 1))
                    return
                }
                guard index <= ids.count else { return }
                let id = index == 0 ? nil : ids[index - 1]
                if !published, data[0] == 1, flag == publicLink, !flag || id == nil {
                    perform(.publish(flag ? .publicRead : .invite, id))
                } else if !published, data[0] == 2, !publicLink {
                    perform(.visitor(id))
                } else if published, data[0] == 5, flag == editor, let id {
                    perform(.invite(id, flag))
                }
            }
        }

        private final class ShareMenu: NSPopUpButton {
            var emit: ((Data) -> Void)?

            func configure(_ label: String, _ initial: Data, _ names: [String], _ emit: @escaping (Data) -> Void) {
                self.emit = emit
                setAccessibilityLabel(label)
                let labels =
                    initial.first == 1 ? ["Viewer", "Editor"] : [pullsDown ? "Trusted" : "New visitor"] + names
                menu = NSMenu()
                menu?.autoenablesItems = false
                // Keep duplicate names as separate items with their own identity.
                for (index, name) in labels.enumerated() {
                    let item = NSMenuItem(title: name, action: #selector(choose(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = index
                    menu?.addItem(item)
                }
                apply(initial)
            }

            func apply(_ bytes: Data) {
                guard bytes.count == 6 else { return }
                isEnabled = bytes[1] == 1
                let index = bytes.dropFirst(2).withUnsafeBytes {
                    UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
                }
                if Int(index) < numberOfItems { selectItem(at: Int(index)) }
            }

            @objc private func choose(_ item: NSMenuItem) {
                guard isEnabled, window != nil, item.tag >= 0, item.tag < numberOfItems else { return }
                withUnsafeBytes(of: UInt32(item.tag).littleEndian) { emit?(Data($0)) }
            }
        }
    #endif
#endif
