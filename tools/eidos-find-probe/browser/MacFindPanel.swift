import AppKit
import AvenKit
import EidosHost
import SwiftUI

@_silgen_name("aven_find_presented_create") private func makePresentation() -> OpaquePointer?

// Only the isolated browser build substitutes this view at AvenView's Find site.
struct MacFindPanel: View {
    let store: AvenStore
    // Guest tests inspect the actual projection. A nil report identifies the native fallback.
    var onPresentation: (@MainActor (EidosProjectedInput?) -> Void)?

    var body: some View {
        FindPresentation(store: store, onPresentation: onPresentation).id(ObjectIdentifier(store))
    }
}

private struct FindPresentation: View {
    @ObservedObject var store: AvenStore
    let onPresentation: (@MainActor (EidosProjectedInput?) -> Void)?
    @State private var mount: FindMount?
    @State private var unavailable = false

    var body: some View {
        Group {
            if unavailable || mount?.failed == true {
                PageFindBar(store: store).onAppear { onPresentation?(nil) }
            } else {
                GeometryReader { geometry in
                    Color.clear.allowsHitTesting(false).overlay(alignment: .trailing) {
                        if let mount {
                            mount.panel.onAppear { onPresentation?(mount.field) }
                        }
                    }
                    .onChange(of: geometry.size.width, initial: true) { _, width in
                        guard width.isFinite, width > 0 else { return }
                        if let mount {
                            mount.resize(width)
                        } else {
                            mount = FindMount(store: store, width: width)
                            unavailable = mount == nil
                        }
                    }
                }
                .frame(maxWidth: 360)
                .frame(height: PageFindBar.height)
                .padding(.horizontal, PageFindBar.edgeInset)
                .padding(.top, PageFindBar.topInset(for: store))
                .onChange(of: FindInputs(store)) { mount?.binding.refresh() }
                .onDisappear {
                    if mount?.failed == true { unavailable = true }
                    mount?.close()
                    mount = nil
                }
            }
        }
    }
}

// The engine publishes match changes independently of the window's store.
private struct FindInputs: Equatable {
    let tab: UUID?
    let page: ObjectIdentifier?
    let document: String?
    let query: String
    let focus: Int
    let current: Int
    let total: Int
    let help: [String]

    @MainActor init(_ store: AvenStore) {
        tab = store.selectedTab?.id
        page = store.selectedPage.map(ObjectIdentifier.init)
        let load = store.selectedPageLoad
        // Observe page-only commits even when the selected tab URL stays the same.
        document = load?.protectionDocument ?? store.selectedPage?.profileDocument
        query = store.findQuery
        focus = store.findFocusRequest
        current = load?.activeMatch ?? store.selectedPage?.findActiveMatch ?? 0
        total = load?.matches ?? store.selectedPage?.findMatchCount ?? 0
        help = [
            store.shortcutHelp("Find Previous", .findPrevious),
            store.shortcutHelp("Find Next", .findNext),
            store.shortcutHelp("Close Find", .dismissFeature),
        ]
    }
}

@MainActor @Observable
private final class FindMount {
    let binding: MacFindBinding
    private let host: EidosHost
    let field: EidosProjectedInput
    private let layers: EidosTemplateLayers
    private var proposal: CGFloat
    private var fitted: CGFloat
    private(set) var failed = false

    init?(store: AvenStore, width: CGFloat) {
        guard let registry = try? FindTemplates.registry(), let surface = makePresentation() else { return nil }
        let host = EidosHost(application: surface, registry: registry)
        let binding = MacFindBinding(store: store)
        host.lifecycle(0)
        var rejected = false
        binding.failed = { rejected = true }
        binding.attach(host: host)
        guard !rejected, let fitted = Self.fit(host, width: width),
            let field = EidosProjectedInput(host: host, automationID: "find.query", usesControlTextColor: true)
        else {
            binding.retire()
            host.close()
            return nil
        }
        self.host = host
        self.binding = binding
        self.field = field
        layers = EidosTemplateLayers(host: host, tintOpacityFor: "find.magnifier")
        proposal = width
        self.fitted = fitted
        binding.didUpdate = { [weak self] in
            guard let self else { return }
            self.resize(self.proposal)
        }
        binding.failed = { [weak self] in self?.failed = true }
    }

    // Always measure at the original proposal so the panel shrinks again when the count clears.
    private static func fit(_ host: EidosHost, width: CGFloat) -> CGFloat? {
        host.resize(CGSize(width: width, height: PageFindBar.height))
        let overflow = host.horizontalOverflow
        let width = width + overflow.left
        guard width.isFinite, overflow.left >= 0, overflow.right == 0 else { return nil }
        if overflow.left > 0 { host.resize(CGSize(width: width, height: PageFindBar.height)) }
        return width
    }

    func resize(_ width: CGFloat) {
        proposal = width
        guard let width = Self.fit(host, width: width) else {
            binding.retire()
            failed = true
            return
        }
        if fitted != width { fitted = width }
    }

    func close() {
        binding.retire()
        host.close()
    }

    var panel: some View {
        ZStack {
            EidosTemplateOverlay(layers: layers, partition: .only("find.magnifier"))
            field.zIndex(1)
            FindSurface(host: host).frame(width: fitted).zIndex(2)
            EidosTemplateOverlay(layers: layers, partition: .excluding("find.magnifier")).zIndex(3)
        }
        .frame(width: fitted, height: PageFindBar.height)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }
}

private struct FindSurface: NSViewRepresentable {
    let host: EidosHost

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        container.addSubview(host.root)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
