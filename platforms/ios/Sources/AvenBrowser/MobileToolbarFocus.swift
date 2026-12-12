#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import UIKit

    @MainActor
    final class MobileToolbarFocus: ObservableObject {
        struct Activation: Equatable {
            let command: BrowserCommand
            let page: ObjectIdentifier
            let revision: UUID
        }

        @Published private(set) var selection: BrowserCommand?
        @Published var activation: Activation?
        @Published var sidebarItem: TabStackItem?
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
            sidebarItem = nil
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

    struct CompactSidebarKeyReceiver: UIViewRepresentable {
        var canHandle: (UIWindow) -> Bool
        var handle: (WebKitBrowserView.ToolbarKey) -> Void
        var acquisitionFailed: () -> Void

        func makeUIView(context: Context) -> Receiver {
            let receiver = Receiver(frame: .zero)
            updateUIView(receiver, context: context)
            return receiver
        }

        func updateUIView(_ view: Receiver, context: Context) {
            view.canHandle = canHandle
            view.handle = handle
            view.acquisitionFailed = acquisitionFailed
        }

        final class Receiver: UIView {
            var canHandle: ((UIWindow) -> Bool)?
            var handle: ((WebKitBrowserView.ToolbarKey) -> Void)?
            var acquisitionFailed: (() -> Void)?

            override var canBecomeFirstResponder: Bool {
                guard let window else { return false }
                return canHandle?(window) == true
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard let window, canBecomeFirstResponder, !becomeFirstResponder() else { return }
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self, let window, self.window === window,
                        canBecomeFirstResponder, !isFirstResponder
                    else { return }
                    acquisitionFailed?()
                }
            }

            override var keyCommands: [UIKeyCommand]? {
                guard isFirstResponder, canBecomeFirstResponder else { return super.keyCommands }
                return [
                    UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow,
                    UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, "\r", " ", UIKeyCommand.inputEscape,
                ].map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(receiveKey)) }
            }

            @objc private func receiveKey(_ command: UIKeyCommand) {
                guard isFirstResponder, canBecomeFirstResponder else { return }
                switch command.input {
                case UIKeyCommand.inputUpArrow: handle?(.up)
                case UIKeyCommand.inputDownArrow: handle?(.down)
                case UIKeyCommand.inputLeftArrow: handle?(.left)
                case UIKeyCommand.inputRightArrow: handle?(.right)
                case "\r", " ": handle?(.activate)
                case UIKeyCommand.inputEscape: handle?(.cancel)
                default: break
                }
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
