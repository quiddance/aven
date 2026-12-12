import AppKit
import AvenKit
import SwiftUI

extension View {
    func avenCreationSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>, height: CGFloat,
        @ViewBuilder content: @escaping (Item, @escaping () -> Void) -> Content
    ) -> some View {
        background(CreationSheet(item: item, height: height, content: content))
    }
}

private struct CreationSheet<Item: Identifiable, Content: View>: NSViewRepresentable {
    @Binding var item: Item?
    let height: CGFloat
    let content: (Item, @escaping () -> Void) -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        let coordinator = context.coordinator
        view.update = { [weak view, weak coordinator] in
            guard let view, let parent = view.window else { return }
            coordinator?.update(self, in: parent)
        }
        coordinator.refresh = view.update
        DispatchQueue.main.async { [weak view] in view?.update?() }
    }

    static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) {
        view.update = nil
        coordinator.refresh = nil
        coordinator.close()
    }

    final class Anchor: NSView {
        var update: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.update?() }
        }
    }

    @MainActor final class Coordinator {
        private var panel: NSWindow?
        private var id: Item.ID?
        var refresh: (() -> Void)?

        func close() {
            guard let panel else { return }
            panel.sheetParent?.endSheet(panel, returnCode: .cancel)
        }

        func update(_ source: CreationSheet, in parent: NSWindow) {
            guard let item = source.item else { close(); return }
            guard panel == nil else {
                if id != item.id { close() }
                return
            }
            id = item.id
            panel = AvenPrompt.presentSheet(
                in: parent, title: "", size: NSSize(width: 460, height: source.height)
            ) { panel in
                AnyView(
                    source.content(item) { [weak panel] in
                        guard let panel else { return }
                        panel.sheetParent?.endSheet(panel, returnCode: .OK)
                    })
            } completion: { [weak self] _ in
                self?.panel = nil
                self?.id = nil
                if source.item?.id == item.id { source.item = nil }
                DispatchQueue.main.async { [weak self] in self?.refresh?() }
            }
            if panel == nil { source.item = nil }
        }
    }
}

struct CreationCard<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(24)
            ScrollView {
                content().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 20)
            }.scrollBounceBehavior(.basedOnSize)
            Divider().padding(.horizontal, 24)
            footer().padding(20)
        }
        .background { SettingsBackdrop(themeColor: nil) }
        .clipShape(.rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false) }
        .accessibilityAddTraits(.isModal)
    }
}

struct CreationIdentity: View {
    @Binding var name: String
    let symbol: String
    var label = "Name"
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 14) {
            SpaceIcon(symbol: symbol).font(.system(size: 24, weight: .medium))
                .frame(width: 52, height: 52)
                .background(.primary.opacity(0.07), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.caption.weight(.medium)).foregroundStyle(Color.primary.opacity(0.72))
                    .accessibilityHidden(true)
                TextField(label, text: $name).textFieldStyle(.plain)
                    .font(.system(size: 17, weight: .medium)).focused($focused).onSubmit(submit)
                    .padding(8).background(.primary.opacity(0.055), in: .rect(cornerRadius: 6))
            }
        }.task { focused = true }
    }
}

struct CreationButton: View {
    let title: String
    var primary = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 34)
                .foregroundStyle(primary ? Color.white : Color.primary)
                .background(
                    primary ? Color(red: 0.29, green: 0.34, blue: 0.70) : .primary.opacity(0.08),
                    in: .rect(cornerRadius: 8)
                )
                .opacity(enabled ? 1 : 0.45)
        }.buttonStyle(AvenButtonStyle(layout: .row))
    }
}

struct SpaceCreationPresentation: ViewModifier {
    @Binding var request: SpaceEditRequest?
    let store: AvenStore

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { request.flatMap { $0.kind.isCreation ? nil : $0 } }, set: { request = $0 })) {
                item in
                SpaceSettings(kind: item.kind, store: store, spaceID: item.spaceID)
            }
            .avenCreationSheet(
                item: Binding(get: { request.flatMap { $0.kind.isCreation ? $0 : nil } }, set: { request = $0 }),
                height: request?.kind == .space ? 620 : 540
            ) { item, dismiss in
                SpaceSettings(kind: item.kind, store: store, spaceID: item.spaceID, dismiss: dismiss)
            }
    }
}
