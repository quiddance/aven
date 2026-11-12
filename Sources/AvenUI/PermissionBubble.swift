import AppKit
import AvenBridge
import Combine
import SwiftUI

struct PermissionSiteButton: View {
    var request: AVPermissionRequest?
    var actionsPresented = false
    var openActions: (() -> Void)?
    @State private var openedRequest: ObjectIdentifier?
    @State private var answeredRequest: ObjectIdentifier?
    @State private var keyWindow = false

    var body: some View {
        let id = request.map(ObjectIdentifier.init)
        let presented = Binding(
            get: {
                guard let id, id != answeredRequest else { return false }
                return keyWindow && (request?.quiet == false || id == openedRequest)
            },
            set: { if !$0, let request { answer(.dismiss, request: request) } })
        Button {
            if let id { openedRequest = id } else { openActions?() }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(request == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(28)))
        .help(request == nil ? "Page Actions" : "Site Permission Request")
        .accessibilityLabel(request == nil ? "Page Actions" : "Site Permission Request")
        .background { PermissionWindowActivity(isKey: $keyWindow) }
        .avenPopover(isPresented: presented, priority: 1) {
            if let request, let id {
                permissionPanel(request).id(id).onAppear { request.markShown() }
            }
        }
        .onChange(of: id) {
            openedRequest = nil
            answeredRequest = nil
        }
        .modifier(SidebarSecondaryControl(presented: actionsPresented || request != nil))
    }

    private func permissionPanel(_ request: AVPermissionRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: request.origin).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            if let embeddingOrigin = request.embeddingOrigin {
                Text("Embedded in \(embeddingOrigin)").foregroundStyle(.secondary)
            }
            Text("This site wants to \(request.message).")
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                choice(request.blockTitle, .block, for: request)
                if request.allowsOnce { choice("Allow This Time", .allowOnce, for: request) }
                choice(request.allowTitle, .allow, for: request)
            }
            .padding(.top, 4)
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(width: 336, alignment: .leading)
    }

    private func choice(_ title: String, _ decision: AVPermissionDecision, for request: AVPermissionRequest)
        -> some View
    {
        PermissionChoice(title: title) { answer(decision, request: request) }
            .fixedSize()
            .frame(minHeight: 28)
            .background(.primary.opacity(decision == .allow ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private func answer(_ decision: AVPermissionDecision, request: AVPermissionRequest) {
        let id = ObjectIdentifier(request)
        guard id != answeredRequest else { return }
        answeredRequest = id
        request.respond(decision)
    }
}

private struct PermissionChoice: NSViewRepresentable {
    let title: String
    let action: () -> Void

    func makeNSView(context: Context) -> ChoiceButton {
        let button = ChoiceButton()
        button.isBordered = false
        button.setButtonType(.momentaryPushIn)
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.target = button
        button.action = #selector(ChoiceButton.choose)
        return button
    }

    func updateNSView(_ button: ChoiceButton, context: Context) {
        button.title = title
        button.chooseAction = action
    }

    final class ChoiceButton: NSButton {
        var chooseAction: (() -> Void)?

        override var intrinsicContentSize: NSSize {
            let label = super.intrinsicContentSize
            return NSSize(width: label.width + 14, height: label.height + 8)
        }

        @objc func choose() { chooseAction?() }
    }
}

private struct PermissionWindowActivity: NSViewRepresentable {
    @Binding var isKey: Bool

    func makeNSView(context: Context) -> ActivityView { ActivityView() }

    func updateNSView(_ view: ActivityView, context: Context) {
        view.changed = { value in if isKey != value { isKey = value } }
        view.report()
    }

    static func dismantleNSView(_ view: ActivityView, coordinator: ()) { view.changed = nil }

    final class ActivityView: NSView {
        var changed: ((Bool) -> Void)?
        private var windowActivity: AnyCancellable?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowActivity = window.map { window in
                let center = NotificationCenter.default
                return center.publisher(for: NSWindow.didBecomeKeyNotification, object: window)
                    .merge(with: center.publisher(for: NSWindow.didResignKeyNotification, object: window))
                    .sink { [weak self] _ in self?.report() }
            }
            report()
        }

        func report() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                changed?(window?.isKeyWindow == true && window?.attachedSheet == nil)
            }
        }
    }
}
