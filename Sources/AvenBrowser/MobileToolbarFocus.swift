#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI

    @MainActor
    final class MobileToolbarFocus: ObservableObject {
        struct Activation: Equatable {
            let command: BrowserCommand
            let page: ObjectIdentifier
            let revision: UUID
        }

        @Published private(set) var selection: BrowserCommand?
        @Published var activation: Activation?
        @Published var sidebarTab: UUID?
        private var commands: [BrowserCommand] = []
        private weak var page: WebKitPage?
        private var revision: UUID?
        private var isCurrent: (() -> Bool)?

        func begin(page: WebKitPage, commands: [BrowserCommand], whileCurrent isCurrent: @escaping () -> Bool) {
            guard selection == nil, let first = commands.first, page.view.window?.isKeyWindow == true else { return }
            self.commands = commands
            self.page = page
            self.isCurrent = isCurrent
            revision = page.pageActionRevision
            selection = first
        }

        func update(_ commands: [BrowserCommand]) {
            guard let selection else { return }
            self.commands = commands
            if !commands.contains(selection) {
                if let first = commands.first { self.selection = first } else { finish() }
            }
        }

        func finish() {
            selection = nil
            sidebarTab = nil
            page = nil
            revision = nil
            isCurrent = nil
            commands = []
        }

        var isCurrentPage: Bool {
            selection != nil && page?.pageActionRevision == revision && isCurrent?() == true
        }

        func handle(_ key: WebKitBrowserView.ToolbarKey, rightToLeft: Bool) {
            guard let selection, let index = commands.firstIndex(of: selection), let page, let revision,
                page.pageActionRevision == revision, isCurrent?() == true
            else {
                finish()
                return
            }
            let forward = rightToLeft ? -1 : 1
            switch key {
            case .left: self.selection = commands[(index - forward + commands.count) % commands.count]
            case .right: self.selection = commands[(index + forward + commands.count) % commands.count]
            case .activate:
                finish()
                if selection != .focusBrowserToolbar {
                    activation = Activation(command: selection, page: ObjectIdentifier(page), revision: revision)
                }
            case .cancel: finish()
            case .up, .down: break
            }
        }
    }

    extension View {
        func browserKeyboardOutline(_ focused: Bool) -> some View {
            overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color.primary, lineWidth: 2)
                        .padding(2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }
#endif
