import AppKit
import AvenKit
import SwiftUI

struct ToastView: View {
    @ObservedObject var store: AvenStore
    var body: some View {
        ToastPresentation(toast: store.toast, activate: store.activateToast, dismiss: store.dismissToast)
    }
}

struct ToastPresentation: View {
    let toast: AvenToast?
    var activate: ((UUID) -> Void)?
    let dismiss: (UUID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private enum Control { case open, dismiss }
    @FocusState private var focused: Control?

    var body: some View {
        Group {
            if let toast {
                HStack(spacing: 10) {
                    if toast.tabID != nil, let activate {
                        Button {
                            activate(toast.id)
                        } label: {
                            message(toast)
                        }
                        .buttonStyle(AvenButtonStyle(layout: .row))
                        .focused($focused, equals: .open)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: focused == .open ? 2 : 0)
                        )
                        .accessibilityLabel("Show opened tab")
                        .help("Switch to opened tab")
                    } else {
                        message(toast)
                    }
                    Button {
                        dismiss(toast.id)
                    } label: {
                        Image(avenSymbol: "xmark", size: 10, weight: .semibold)
                    }.buttonStyle(AvenButtonStyle(layout: .icon(24))).focused($focused, equals: .dismiss)
                        .foregroundStyle(.secondary).accessibilityLabel(
                            "Dismiss notification")
                }.font(.system(size: 13, weight: .medium)).padding(.trailing, 6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                    .frame(maxWidth: 420)
                    .onHover { hovered = $0 }
                    .onDisappear {
                        hovered = false; focused = nil
                    }
                    .task(id: hovered || focused != nil ? nil : toast.id) {
                        guard !hovered, focused == nil else { return }
                        do { try await Task.sleep(for: AvenToast.expiry) } catch { return }
                        dismiss(toast.id)
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.18), value: toast != nil)
        .onChange(of: toast?.id, initial: true) {
            guard let toast else { return }
            NSAccessibility.post(
                element: NSApp!, notification: .announcementRequested,
                userInfo: [.announcement: toast.message, .priority: NSAccessibilityPriorityLevel.low.rawValue])
        }
    }

    private func message(_ toast: AvenToast) -> some View {
        HStack(spacing: 10) {
            Image(avenSymbol: toast.symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(toast.message).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }.frame(minHeight: 24).padding(.leading, 14).padding(.vertical, 7).contentShape(Rectangle())
    }
}
