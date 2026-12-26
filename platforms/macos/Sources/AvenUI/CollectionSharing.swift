#if AVEN_FOLIO_SHARING
    import AppKit
    import AvenCore
    import AvenKit
    import SwiftUI

    @MainActor
    enum CollectionSharing {
        static func window(_ store: AvenStore) -> NSWindow? {
            NSApp.windows.first { $0.isVisible && ($0.windowController as? AvenWindowController)?.store === store }
        }

        static func prompt(_ doc: CollectionDocument, origin: URL) -> AvenPrompt {
            let pages = doc.items.count == 1 ? "1 page" : "\(doc.items.count) pages"
            let warning = doc.hasParameters ? " Some addresses include potentially sensitive parameters." : ""
            let scope = origin.scheme == "https" ? "" : "\n\nThis preview link works on this Mac only."
            return AvenPrompt(
                title: "Share “\(doc.title)”?",
                message:
                    "Anyone with the link can see and save \(pages), including titles and addresses. Site permissions still apply. Later edits stay local.\(warning)\(scope)",
                accept: "Copy Link"
            )
        }

        static func share(_ scope: LinkCollection.Scope, in space: UUID, store: AvenStore) {
            guard let snapshot = store.linkCollection(in: space, scope: scope),
                let client = try? CollectionSnapshots.local(store: store)
            else {
                store.showToast("No shareable collection here", symbol: "exclamationmark")
                return
            }
            let doc = snapshot.document
            prompt(doc, origin: client.collectionOrigin).confirm(in: window(store)) {
                Task {
                    do {
                        let url = try await client.publishCollection(doc) { store.canPublish(snapshot) }
                        store.copyLink(url.absoluteString, confirmation: "Share link copied")
                    } catch {
                        store.showToast("Couldn’t share. Try again or check Shared Links.", symbol: "exclamationmark")
                    }
                }
            }
        }

        static func manage(_ store: AvenStore) {
            guard let parent = window(store) else { return }
            do {
                let client = try CollectionSnapshots.local(store: store)
                let records = try client.receipts()
                _ = AvenPrompt.presentSheet(in: parent, title: "Shared Links", size: NSSize(width: 460, height: 440)) {
                    panel in
                    AnyView(
                        CollectionManager(store: store, client: client, records: records) { [weak panel] in
                            guard let panel else { return }
                            panel.sheetParent?.endSheet(panel, returnCode: .OK)
                        })
                } completion: { _ in
                }
            } catch {
                store.showToast("Couldn’t open Shared Links", symbol: "exclamationmark")
            }
        }

        static func source(_ store: AvenStore) -> URL? {
            guard store.hasSpaceSidebar, store.space.protection == nil, let url = store.selectedTab?.url,
                url.lastPathComponent.utf8.count == 43,
                let origin = try? CollectionSnapshots.local(store: store).collectionOrigin
            else { return nil }
            let page = origin.appendingPathComponent("collection").appendingPathComponent(url.lastPathComponent)
            guard url.absoluteString == page.absoluteString || url.absoluteString == page.absoluteString + "#add",
                CollectionDocument.collectionID(page, origin: origin) != nil
            else { return nil }
            return page
        }

        static func add(_ store: AvenStore) {
            guard let url = source(store), let tab = store.selectedTab?.id else { return }
            let target = store.space
            func current() -> Bool {
                source(store) == url && store.selectedTab?.id == tab && store.space.id == target.id
                    && store.space.profileID == target.profileID
            }
            func failed() {
                store.showToast(
                    "Couldn’t add this collection. Check the link and try again.", symbol: "exclamationmark")
            }
            Task {
                do {
                    let client = try CollectionSnapshots.local(store: store)
                    let doc = try await client.readCollection(url)
                    guard current() else { return }
                    let destination = doc.kind == .space ? "as a new Space" : "to “\(target.name)”"
                    AvenPrompt(
                        title: "Add “\(doc.title)” to Aven?",
                        message:
                            "Save an independent copy of \(doc.items.count) \(doc.items.count == 1 ? "page" : "pages") \(destination). Only add links you trust.",
                        accept: "Add to Aven"
                    ).confirm(in: window(store)) {
                        Task {
                            guard current(), let fresh = try? await client.readCollection(url), fresh == doc,
                                current(), store.importCollection(fresh, into: target.id)
                            else { failed(); return }
                        }
                    }
                } catch { if current() { failed() } }
            }
        }
    }

    private struct CollectionManager: View {
        @ObservedObject var store: AvenStore
        let client: CollectionSnapshots
        @State var records: [CollectionReceipt]
        let close: () -> Void
        @State private var confirming: String?
        @State private var revoking: String?
        @State private var error: String?

        var body: some View {
            CreationCard(
                title: "Shared Links", subtitle: "Revoking a link ends access. People keep any copies they saved."
            ) {
                if store.isSpaceLocked(store.space.id) || !store.isProfileAccessible(store.selectedProfileID) {
                    Text("Unlock this Space to manage links.")
                } else if records.isEmpty {
                    Text("No shared collections on this Mac.").foregroundStyle(.secondary)
                } else {
                    ForEach(records) { record in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: record.title).lineLimit(2).font(.headline)
                            Text("\(record.count) · \(record.created.formatted()) · …\(String(record.id.suffix(6)))")
                                .font(.caption).foregroundStyle(.secondary)
                            controls(record)
                        }.padding(.vertical, 8)
                        Divider()
                    }
                }
            } footer: {
                HStack {
                    if let error { Text(error).font(.caption) }
                    Spacer()
                    CreationButton(title: "Done", primary: true, action: close).keyboardShortcut(.defaultAction)
                }
            }
        }

        private func controls(_ record: CollectionReceipt) -> some View {
            HStack {
                if revoking == record.id {
                    ProgressView().controlSize(.small)
                    Text("Revoking…")
                } else if confirming == record.id {
                    Button("Cancel") { confirming = nil }
                    Button("Revoke Link", role: .destructive) { revoke(record.id) }
                } else {
                    if record.state == .live {
                        Button("Copy Link") {
                            guard (try? client.receipts().contains { $0.id == record.id && $0.state == .live }) == true
                            else { error = "Link no longer available."; return }
                            store.copyLink(client.collectionURL(record.id).absoluteString)
                            close()
                        }
                    } else {
                        Text(record.state == .publishing ? "Share unconfirmed" : "Revocation unconfirmed").font(
                            .caption)
                    }
                    Button(record.state == .withdrawing ? "Retry Revoke" : "Revoke…") { confirming = record.id }
                }
            }.disabled(revoking != nil)
        }

        private func revoke(_ id: String) {
            confirming = nil
            revoking = id
            error = nil
            Task {
                defer { revoking = nil }
                do {
                    try await client.revokeCollection(id)
                    records = try client.receipts()
                } catch {
                    if let current = try? client.receipts() { records = current }
                    self.error = "Couldn’t confirm revocation. Try again."
                }
            }
        }
    }
#endif
