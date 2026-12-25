import AvenBridge
import AvenCore
import AvenKit
import SwiftUI

struct SitePickerOverlay: View {
    @ObservedObject var store: AvenStore
    let page: AVPage
    let session: SiteStyleSession
    @State private var pending = false
    @State private var proposal: SiteTransparencyRule?
    @State private var problem: String?

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.contentShape(Rectangle())
            if proposal != nil {
                HStack {
                    Text("Element hidden").fontWeight(.medium)
                    Button("Undo") {
                        session.stop()
                        proposal = nil
                        problem = nil
                    }
                    Button("Cancel") { finish() }
                    Button("Save") { save() }.keyboardShortcut(.defaultAction)
                }
                .controlSize(.small).padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)).padding(8)
            } else {
                RegionCaptureOverlay(
                    page: page, pick: pick, instruction: pending ? "Checking element…" : "Click an element to hide",
                    capture: { _ in }, cancel: { finish() })
            }
            if let problem {
                Text(problem).font(.callout).padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.top, 60).allowsHitTesting(false)
            }
        }
        .task {
            while !Task.isCancelled && store.sitePicker === session {
                guard session.current(in: store) else { finish(focus: false); return }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        .onDisappear { finish(focus: false) }
    }

    private func pick(_ point: CGPoint) {
        guard !pending, proposal == nil, session.current(in: store), let probe = page.siteElement else { return }
        pending = true
        problem = nil
        probe(point, session.document) { path in
            Task { @MainActor in
                guard store.sitePicker === session, session.current(in: store) else { return }
                pending = false
                var draft = store.styleUpdates.catalog.appearanceDraft(for: session.host, inheriting: session.original)
                guard let path, let element = SiteElementPath(path), draft.hide(element),
                    session.preview(draft, in: store)
                else {
                    problem = "Can’t hide this element. Try another one."
                    return
                }
                proposal = draft
            }
        }
    }

    private func save() {
        guard let proposal, store.sitePicker === session, session.current(in: store) else {
            finish(focus: false)
            return
        }
        do {
            try store.setSiteTransparency(proposal)
            finish()
        } catch {
            problem = "Couldn’t save this rule."
        }
    }

    private func finish(focus: Bool = true) {
        guard store.sitePicker === session else { return }
        store.sitePicker = nil
        if focus, store.selectedPage === page { page.focus() }
    }
}
