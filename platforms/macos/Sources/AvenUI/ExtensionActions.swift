import AppKit
import AvenBridge
import AvenKit
import SwiftUI

struct ExtensionActionItem: Identifiable {
    let descriptor: ExtensionActionDescriptor
    let icon: NSImage?
    var id: String { descriptor.id }
    var name: String { descriptor.name }
    var title: String { descriptor.title }
    var badge: String { descriptor.badge }
    var enabled: Bool { descriptor.enabled }

    init?(_ snapshot: [String: Any]) {
        guard let descriptor = ExtensionActionDescriptor(snapshot) else { return nil }
        self.descriptor = descriptor
        icon = snapshot["icon"] as? NSImage
    }

    @MainActor static func items(for page: AVPage?) -> [Self] {
        (page?.extensionActions ?? []).compactMap(Self.init)
    }
}

struct ExtensionActions: View {
    @ObservedObject var store: AvenStore
    let open: (ExtensionPage) -> Void
    let onAction: (AVExtensionPopup?) -> Void

    var body: some View {
        let items = ExtensionActionItem.items(for: store.selectedPage)
        let availableIDs = Set(items.map(\.id))
        let profile = store.selectedProfileID
        let pinnedIDs = Set(store.profilePreferences(profile).visibleExtensionPins(availableIDs: availableIDs))
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Extensions").font(.system(size: 12, weight: .semibold))
                    if !store.isPrivate,
                        let name = store.presentationWorkspace.profiles.first(where: { $0.id == profile })?.name
                    {
                        Text(name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if !store.isPrivate {
                    Button("Manage") { open(.manager) }
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .help("Manage extensions for this profile")
                }
            }
            HStack(spacing: 8) {
                if items.isEmpty {
                    addButton
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No extension buttons yet").font(.system(size: 11, weight: .medium))
                        if !store.isPrivate {
                            Text("Add an extension to this profile.")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(items) { item in
                                let pinned = pinnedIDs.contains(item.id)
                                let canPin = pinned || pinnedIDs.count < ProfilePreferences.extensionPinLimit
                                ExtensionActionButton(store: store, item: item, onAction: onAction)
                                    .overlay(alignment: .bottomTrailing) {
                                        pinButton(item, pinned: pinned, canPin: canPin) {
                                            store.updateProfilePreferences(profile) {
                                                $0.toggleExtensionPin(item.id, availableIDs: availableIDs)
                                            }
                                        }
                                    }
                                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                            }
                        }
                    }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
                    addButton
                }
            }
        }.padding(.horizontal, 4)
    }

    private func pinButton(
        _ item: ExtensionActionItem, pinned: Bool, canPin: Bool, action: @escaping () -> Void
    ) -> some View {
        let label = "\(pinned ? "Unpin" : "Pin") \(item.name)"
        return Button(action: action) {
            Image(avenSymbol: pinned ? "pin.fill" : "pin", size: 9, weight: .semibold)
                .foregroundStyle(pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .opacity(canPin ? 1 : 0.45)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(18), radius: 5))
        .padding(1)
        .disabled(!canPin)
        .help(canPin ? label : "Unpin an extension first. Up to three extensions can be pinned.")
        .accessibilityLabel(label)
        .accessibilityValue(pinned ? "Pinned" : "Not pinned")
    }

    @ViewBuilder private var addButton: some View {
        if !store.isPrivate {
            Button {
                open(.webStore)
            } label: {
                Image(avenSymbol: "plus", size: 16, weight: .medium)
                    .frame(width: 52, height: 36).contentShape(Rectangle())
            }
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            .buttonStyle(AvenButtonStyle(layout: .row, radius: 9))
            .help("Add Extension").accessibilityLabel("Add Extension")
        }
    }
}

private struct ExtensionActionButton: View {
    @ObservedObject var store: AvenStore
    let item: ExtensionActionItem
    var compact = false
    let onAction: (AVExtensionPopup?) -> Void
    @State private var lifetime = ExtensionActionLifetime<ObjectIdentifier>()

    var body: some View {
        Button {
            guard let page = store.selectedPage, item.descriptor.available(hasPage: true) else { return }
            let request = lifetime.begin(page: ObjectIdentifier(page), profile: store.selectedProfileID)
            page.performExtensionAction(item.id) { result, failure in
                MainActor.assumeIsolated {
                    switch lifetime.finish(
                        request, page: store.selectedPage.map(ObjectIdentifier.init), profile: store.selectedProfileID,
                        popup: result.map(ObjectIdentifier.init))
                    {
                    case .accept:
                        if let failure { store.error = failure } else { onAction(result) }
                    case .discard: result?.close()
                    case .ignore: break
                    }
                }
            }
        } label: {
            Group {
                if let icon = item.icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(avenSymbol: "puzzlepiece.extension").resizable().scaledToFit()
                }
            }
            .frame(width: compact ? 16 : 20, height: compact ? 16 : 20)
            .frame(width: compact ? 26 : 54, height: compact ? 28 : 38)
            .contentShape(Rectangle())
            .overlay(alignment: compact ? .bottomTrailing : .bottomLeading) {
                if !item.badge.isEmpty {
                    Text(item.descriptor.compactBadge).font(.system(size: 8, weight: .semibold))
                        .lineLimit(1).padding(.horizontal, 3).padding(.vertical, 1)
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 3))
                        .padding(compact ? 1 : 4)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(AvenButtonStyle(layout: .row, radius: 9))
        .help(item.title).accessibilityLabel(item.name).accessibilityValue(item.badge)
        .disabled(!item.descriptor.available(hasPage: store.selectedPage != nil))
        .onDisappear { lifetime.cancel() }
    }
}

struct PinnedExtensionActions: View {
    @ObservedObject var store: AvenStore

    var body: some View {
        let preferences = store.profilePreferences(store.selectedProfileID)
        if !preferences.pinnedExtensionIDs.isEmpty {
            let items = ExtensionActionItem.items(for: store.selectedPage)
            let pins = preferences.visibleExtensionPins(availableIDs: Set(items.map(\.id)))
            ForEach(pins.compactMap { id in items.first { $0.id == id } }) { item in
                PinnedExtensionButton(store: store, item: item)
            }
        }
    }
}

private struct PinnedExtensionButton: View {
    let store: AvenStore
    let item: ExtensionActionItem
    @State private var popup: AVExtensionPopup?

    var body: some View {
        ExtensionActionButton(store: store, item: item, compact: true) { popup = $0 }
            .modifier(SidebarSecondaryControl(presented: popup != nil))
            .avenPopover(
                isPresented: Binding(get: { popup != nil }, set: { if !$0 { dismiss() } }), edge: .bottom
            ) {
                if let popup {
                    ExtensionPopupContent(popup: popup) { dismiss(popup) }.id(ObjectIdentifier(popup))
                }
            }
            .onDisappear { dismiss() }
    }

    private func dismiss(_ expected: AVExtensionPopup? = nil) {
        if let expected, popup !== expected { return }
        let dismissed = popup
        popup = nil
        dismissed?.close()
    }
}

struct ExtensionPopupContent: View {
    let popup: AVExtensionPopup
    let dismiss: () -> Void
    @State private var size: NSSize
    @Environment(\.avenPopoverSizeLimit) private var limit

    init(popup: AVExtensionPopup, dismiss: @escaping () -> Void) {
        self.popup = popup
        self.dismiss = dismiss
        _size = State(initialValue: popup.preferredSize)
    }

    var body: some View {
        ExtensionPopupHost(popup: popup)
            .frame(width: min(size.width, limit.width), height: min(size.height, limit.height))
            .onAppear {
                let size = $size
                let dismiss = dismiss
                popup.stateChanged = { [weak popup] in
                    guard let popup else { return }
                    size.wrappedValue = popup.preferredSize
                    if popup.closed { dismiss() }
                }
            }
            .onDisappear {
                popup.stateChanged = nil; popup.close()
            }
    }
}

private struct ExtensionPopupHost: NSViewRepresentable {
    let popup: AVExtensionPopup

    func makeNSView(context: Context) -> HostView { HostView(popup: popup) }
    func updateNSView(_ view: HostView, context: Context) { view.needsLayout = true }

    final class HostView: NSView {
        let popup: AVExtensionPopup

        init(popup: AVExtensionPopup) {
            self.popup = popup
            super.init(frame: NSRect(origin: .zero, size: popup.preferredSize))
            popup.nativeView.frame = bounds
            popup.nativeView.autoresizingMask = []
            wantsLayer = true
            layer?.masksToBounds = true
            addSubview(popup.nativeView)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            popup.nativeView.frame = bounds
        }

        override func setBoundsSize(_ size: NSSize) {
            super.setBoundsSize(size)
            popup.nativeView.frame = bounds
        }

        override func layout() {
            super.layout()
            popup.nativeView.frame = bounds
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // SwiftUI can swap the popover's content before AppKit finishes attaching the renderer.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, !popup.closed else { return }
                if !window.isKeyWindow { window.makeKey() }
                popup.setVisible(true)
            }
        }
    }
}
