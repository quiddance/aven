import AvenCore
import SwiftUI

package struct BrowserNavigation: View {
    let state: MenuPageState
    let back: () -> Void
    let forward: () -> Void
    let reload: () -> Void
    let help: (String, BrowserCommand) -> String
    let engineHasPage: Bool
    let keyboardFocus: BrowserCommand?

    package init(
        state: MenuPageState, engineHasPage: Bool = true,
        help: @escaping (String, BrowserCommand) -> String = { title, _ in title },
        keyboardFocus: BrowserCommand? = nil,
        back: @escaping () -> Void, forward: @escaping () -> Void, reload: @escaping () -> Void
    ) {
        self.state = state
        self.engineHasPage = engineHasPage
        self.help = help
        self.keyboardFocus = keyboardFocus
        self.back = back
        self.forward = forward
        self.reload = reload
    }

    package var body: some View {
        icon(.back, symbol: "arrow.left", title: help("Back", .back), isDisabled: !state.canGoBack, action: back)
        icon(
            .forward, symbol: "arrow.right", title: help("Forward", .forward), isDisabled: !state.canGoForward,
            action: forward)
        icon(
            state.reloadCommand, symbol: state.loading ? "xmark" : "arrow.clockwise",
            title: help(state.loading ? "Stop Loading" : "Reload", state.reloadCommand),
            isDisabled: !engineHasPage, action: reload)
    }

    private func icon(
        _ command: BrowserCommand, symbol: String, title: String, isDisabled: Bool, action: @escaping () -> Void
    ) -> some View {
        BrowserIconButton(symbol: symbol, title: title, isDisabled: isDisabled, action: action)
            #if os(iOS)
                .browserKeyboardOutline(keyboardFocus == command)
            #endif
    }
}

package struct BrowserIconButton: View {
    let symbol: String
    let title: String
    let isDisabled: Bool
    let header: Bool
    let action: () -> Void

    package init(
        symbol: String, title: String, isDisabled: Bool = false, header: Bool = true, action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.title = title
        self.isDisabled = isDisabled
        self.header = header
        self.action = action
    }

    package var body: some View {
        Button(action: action) {
            #if os(macOS)
                Image(systemName: symbol).font(.system(size: header ? 16 : 12, weight: .medium))
            #else
                Image(systemName: symbol).font(.body.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            #endif
        }
        #if os(macOS)
            .buttonStyle(AvenButtonStyle(layout: .icon(28), hoverOpacity: header ? 0.12 : 0.08))
            .opacity(isDisabled ? 0.42 : 1)
        #else
            .buttonStyle(.plain)
            .opacity(isDisabled ? 0.42 : 1)
        #endif
        .foregroundStyle(.secondary)
        .disabled(isDisabled)
        .help(title)
        .accessibilityLabel(title)
    }
}

package struct BrowserAddress<Actions: View>: View {
    let address: String?
    let insecure: Bool
    let edit: () -> Void
    let actions: Actions

    package init(
        address: String?, insecure: Bool, edit: @escaping () -> Void, @ViewBuilder actions: () -> Actions
    ) {
        self.address = address
        self.insecure = insecure
        self.edit = edit
        self.actions = actions()
    }

    package var body: some View {
        HStack(spacing: 2) {
            Button(action: edit) {
                HStack(spacing: 7) {
                    if insecure {
                        Image(systemName: "lock.open.fill").foregroundStyle(.red).accessibilityHidden(true)
                    }
                    Text(address ?? "Search or Enter URL…")
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                #if os(macOS)
                    .padding(.leading, 13).frame(height: 36)
                #else
                    .padding(.horizontal, 12).frame(minHeight: 44)
                #endif
            }
            .buttonStyle(AvenButtonStyle(layout: .row))
            .accessibilityLabel("Address bar")
            .accessibilityHint(insecure ? "Connection is not secure" : "")
            #if os(iOS)
                .accessibilityIdentifier("browser-address")
                .accessibilityValue(address ?? "")
            #endif
            actions
        }
        #if os(macOS)
            .foregroundStyle(.secondary)
            .font(.system(size: 13, weight: .medium)).padding(.trailing, 5)
        #else
            .foregroundStyle(.primary)
            .font(.subheadline.weight(.medium))
        #endif
        .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
    }
}

package struct PageProgress: View {
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(progress: Double) { self.progress = progress }

    package var body: some View {
        let fraction = min(1, max(0.04, progress))
        Capsule().fill(.primary.opacity(0.10)).frame(width: 180, height: 2)
            .overlay(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.65)).frame(width: 180 * fraction, height: 2)
            }
            .padding(.top, 2).animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: fraction)
            .transition(.opacity).accessibilityLabel("Loading page")
            .accessibilityValue("\(Int(fraction * 100)) percent")
            .allowsHitTesting(false)
    }
}
