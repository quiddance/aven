#if os(iOS)
    import AvenCore
    import Combine
    import UIKit
    import WebKit

    @MainActor
    package final class WebKitBrowserView: WKWebView {
        private weak var commandOwner: AnyObject?
        private var commandBindingID = UUID().uuidString
        private var shortcuts: [MobileBrowserShortcut] = []
        private var browserCommand: ((BrowserCommand) -> Void)?
        private var toolbarKeyboard: ToolbarKeyboard?

        package enum ToolbarKey {
            case left, right, up, down, activate, cancel
        }

        package struct ToolbarKeyboard {
            private let isActive: () -> Bool
            package let usesVerticalArrows: () -> Bool
            package let handle: (ToolbarKey) -> Void

            package init(
                isActive: @escaping () -> Bool, usesVerticalArrows: @escaping () -> Bool,
                handle: @escaping (ToolbarKey) -> Void
            ) {
                self.isActive = isActive
                self.usesVerticalArrows = usesVerticalArrows
                self.handle = handle
            }

            package var isEnabled: Bool { isActive() }
        }
        private var findEditor: FindEditor?
        private static let editorWorld = WKContentWorld.world(name: "Aven.PageEditor")

        private final class FindEditor {
            let token = UUID().uuidString
            weak var field: UISearchTextField?
            weak var window: UIWindow?
            var observations: AnyCancellable?
            var presented = false
            var restoring = false
        }

        package func bindBrowserCommands(
            to owner: AnyObject, shortcuts: [MobileBrowserShortcut],
            toolbarKeyboard: ToolbarKeyboard? = nil, handler: @escaping (BrowserCommand) -> Void
        ) {
            if commandOwner !== owner || !shortcuts.contains(where: { $0.command == .find }) {
                cancelFindEditor()
            }
            if commandOwner !== owner { commandBindingID = UUID().uuidString }
            commandOwner = owner
            self.shortcuts = shortcuts
            browserCommand = handler
            self.toolbarKeyboard = toolbarKeyboard
        }

        package func unbindBrowserCommands(from owner: AnyObject) {
            guard commandOwner === owner else { return }
            cancelFindEditor()
            commandOwner = nil
            shortcuts = []
            browserCommand = nil
            toolbarKeyboard = nil
        }

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            if let editor = findEditor, editor.window !== window { cancelFindEditor() }
        }

        private var hasActiveWindow: Bool {
            window?.isKeyWindow == true && window?.windowScene?.activationState == .foregroundActive
        }

        package func prepareToolbarKeyboard() -> Bool {
            guard hasActiveWindow, commandOwner != nil else { return false }
            if Self.firstResponder(in: self) != nil { return true }
            return becomeFirstResponder() && Self.firstResponder(in: self) != nil
        }

        package var canMoveToolbarKeyboard: Bool {
            hasActiveWindow && !Self.hasMarkedText(in: self) && findInteraction?.isFindNavigatorVisible != true
        }

        package typealias FinishPageEditor = @MainActor (Bool) -> Void

        package func preparePageEditorForSheet(
            _ ready: @escaping @MainActor (FinishPageEditor?) -> Void
        ) {
            guard traitCollection.userInterfaceIdiom == .pad, let window, hasActiveWindow,
                !Self.hasMarkedText(in: self)
            else {
                ready(nil)
                return
            }
            let token = UUID().uuidString
            let finish: FinishPageEditor = { [weak self, weak window] restore in
                guard let self else { return }
                let responder = window.flatMap { Self.firstResponder(in: $0) }
                let eligible =
                    restore && window != nil && self.window === window && hasActiveWindow
                    && !Self.hasMarkedText(in: self)
                    && (!(responder is UITextInput) || responder?.isDescendant(of: self) == true)
                finishPageEditor(token, restore: eligible)
            }
            capturePageEditor(token) { prepared in
                ready(prepared ? finish : nil)
            }
        }

        package func presentFindNavigator(whileCurrent stillCurrent: @escaping @MainActor () -> Bool) {
            guard let findInteraction, !findInteraction.isFindNavigatorVisible else { return }
            cancelFindEditor()
            guard traitCollection.userInterfaceIdiom == .pad, hasActiveWindow, let scene = window?.windowScene
            else {
                findInteraction.presentFindNavigator(showingReplace: false)
                return
            }

            let editor = FindEditor()
            editor.window = window
            findEditor = editor
            let center = NotificationCenter.default
            editor.observations = center.publisher(for: UITextField.textDidBeginEditingNotification)
                .merge(
                    with: center.publisher(for: UITextField.textDidEndEditingNotification),
                    center.publisher(for: UIScene.willDeactivateNotification, object: scene)
                )
                .sink { [weak self, weak findInteraction, weak editor] notification in
                    MainActor.assumeIsolated {
                        guard let self, let findInteraction, let editor, self.findEditor === editor else { return }
                        if notification.name == UIScene.willDeactivateNotification {
                            self.cancelFindEditor()
                            return
                        }
                        if notification.name == UITextField.textDidBeginEditingNotification {
                            guard editor.presented, !editor.restoring, findInteraction.isFindNavigatorVisible,
                                editor.window === self.window, stillCurrent(),
                                let field = notification.object as? UISearchTextField, field.isFirstResponder
                            else { return }
                            if editor.field == nil {
                                editor.field = field
                            } else if editor.field !== field {
                                self.cancelFindEditor()
                            }
                            return
                        }
                        guard !editor.restoring, let field = notification.object as? UISearchTextField,
                            field === editor.field
                        else { return }
                        guard !findInteraction.isFindNavigatorVisible, editor.window === self.window,
                            self.hasActiveWindow, stillCurrent()
                        else {
                            self.cancelFindEditor()
                            return
                        }
                        editor.restoring = true
                        self.restoreFindEditor(editor)
                    }
                }
            let present: @MainActor (Bool) -> Void = { [weak self, weak findInteraction, weak editor] prepared in
                guard let self, let findInteraction, let editor, findEditor === editor, !editor.presented else {
                    return
                }
                guard editor.window === window, hasActiveWindow, stillCurrent() else {
                    cancelFindEditor()
                    return
                }
                editor.presented = true
                if !prepared { cancelFindEditor() }
                findInteraction.presentFindNavigator(showingReplace: false)
            }

            capturePageEditor(editor.token, completion: present)
        }

        private func capturePageEditor(_ token: String, completion: @escaping @MainActor (Bool) -> Void) {
            var pending: (@MainActor (Bool) -> Void)? = completion
            let complete: @MainActor (Bool) -> Void = { [weak self] captured in
                guard let completion = pending else {
                    if captured { self?.finishPageEditor(token, restore: false) }
                    return
                }
                pending = nil
                completion(captured)
            }
            // Record the active editor before UIKit moves keyboard focus.
            callAsyncJavaScript(
                """
                const field = document.activeElement;
                if (!document.hasFocus() ||
                    !(field instanceof HTMLTextAreaElement ||
                      (field instanceof HTMLInputElement && ["text", "search", "tel", "url"].includes(field.type))) ||
                    field.readOnly || field.disabled)
                    return false;

                globalThis.avenPageEditor?.cleanup();
                const events = new AbortController();
                const cleanup = () => {
                    events.abort();
                    observer.disconnect();
                    if (globalThis.avenPageEditor?.token === token) delete globalThis.avenPageEditor;
                };
                const observer = new MutationObserver(cleanup);
                observer.observe(field, {attributes: true});
                if (field.parentNode) observer.observe(field.parentNode, {childList: true});
                const options = {capture: true, signal: events.signal};
                document.addEventListener("focusin", event => { if (event.target !== field) cleanup(); }, options);
                for (const name of ["pointerdown", "beforeinput", "compositionstart", "pagehide"]) {
                    document.addEventListener(name, cleanup, options);
                }
                globalThis.avenPageEditor = {token, field: new WeakRef(field), cleanup};
                return true;
                """, arguments: ["token": token], in: nil, in: Self.editorWorld
            ) { result in
                complete((try? result.get()) as? Bool == true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { complete(false) }
        }

        package func cancelFindEditor() {
            guard let editor = findEditor else { return }
            findEditor = nil
            finishPageEditor(editor.token, restore: false)
        }

        private func restoreFindEditor(_ editor: FindEditor) {
            finishPageEditor(editor.token, restore: true) { [weak self, weak editor] in
                guard let editor, self?.findEditor === editor else { return }
                self?.findEditor = nil
            }
        }

        private func finishPageEditor(
            _ token: String, restore: Bool, completion: (@MainActor () -> Void)? = nil
        ) {
            callAsyncJavaScript(
                """
                const saved = globalThis.avenPageEditor;
                if (saved?.token !== token) return;
                if (!restore) { saved.cleanup(); return; }
                const field = saved.field.deref();
                saved.cleanup();
                if (document.visibilityState === "visible" && field?.isConnected &&
                    field === document.activeElement && !field.readOnly && !field.disabled)
                    field.focus({preventScroll: true});
                """, arguments: ["token": token, "restore": restore], in: nil, in: Self.editorWorld
            ) { _ in
                completion?()
            }
        }

        private var usesSystemClose: Bool {
            if #available(iOS 26, *) { return traitCollection.userInterfaceIdiom == .pad }
            return false
        }

        private var canCloseSelectedTab: Bool {
            hasActiveWindow && commandOwner != nil && browserCommand != nil
                && shortcuts.contains { $0.command == .closeTab }
        }

        override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if let key = sender as? UIKeyCommand,
                action == #selector(performToolbarKey(_:)) || action == #selector(performBrowserCommand(_:)),
                key.propertyList as? String != commandBindingID
            {
                return false
            }
            if action == #selector(performToolbarKey(_:)) { return canUseToolbarKeyboard }
            if #available(iOS 26, *), usesSystemClose,
                action == #selector(UIResponderStandardEditActions.performClose(_:))
            {
                return canCloseSelectedTab
            }
            return super.canPerformAction(action, withSender: sender)
        }

        override public func validate(_ command: UICommand) {
            super.validate(command)
            if #available(iOS 26, *), usesSystemClose, canCloseSelectedTab,
                command.action == #selector(UIResponderStandardEditActions.performClose(_:))
            {
                command.title = "Close Tab"
            }
        }

        @available(iOS 26, *)
        override public func performClose(_ sender: Any?) {
            guard usesSystemClose else {
                super.performClose(sender)
                return
            }
            guard canCloseSelectedTab else { return }
            browserCommand?(.closeTab)
        }

        override public var keyCommands: [UIKeyCommand]? {
            guard commandOwner != nil, browserCommand != nil, window?.isKeyWindow == true else {
                return super.keyCommands
            }
            let commands = shortcuts.flatMap { shortcut in
                shortcut.bindings.map { binding in
                    let command = UIKeyCommand(
                        title: shortcut.command.title, action: #selector(performBrowserCommand),
                        input: binding.key, modifierFlags: UIKeyModifierFlags(rawValue: Int(binding.modifiers)),
                        propertyList: commandBindingID)
                    command.wantsPriorityOverSystemBehavior = !shortcut.defersToNativeKeyboard
                    return command
                }
            }
            let toolbarCommands: [UIKeyCommand]
            if canUseToolbarKeyboard {
                var inputs = [
                    UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, "\r", " ", UIKeyCommand.inputEscape,
                ]
                if toolbarKeyboard?.usesVerticalArrows() == true {
                    inputs += [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow]
                }
                toolbarCommands = inputs.map {
                    let key = UIKeyCommand(
                        title: "", action: #selector(performToolbarKey), input: $0, modifierFlags: [],
                        propertyList: commandBindingID)
                    key.wantsPriorityOverSystemBehavior = true
                    return key
                }
            } else {
                toolbarCommands = []
            }
            return toolbarCommands + commands + (super.keyCommands ?? [])
        }

        private var canUseToolbarKeyboard: Bool {
            commandOwner != nil && canMoveToolbarKeyboard && toolbarKeyboard?.isEnabled == true
        }

        private static func hasMarkedText(in view: UIView) -> Bool {
            (firstResponder(in: view) as? UITextInput)?.markedTextRange != nil
        }

        private static func firstResponder(in view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for child in view.subviews {
                if let responder = firstResponder(in: child) { return responder }
            }
            return nil
        }

        @objc private func performToolbarKey(_ command: UIKeyCommand) {
            guard command.propertyList as? String == commandBindingID, canUseToolbarKeyboard,
                let handle = toolbarKeyboard?.handle, let input = command.input
            else { return }
            switch input {
            case UIKeyCommand.inputLeftArrow: handle(.left)
            case UIKeyCommand.inputRightArrow: handle(.right)
            case UIKeyCommand.inputUpArrow where toolbarKeyboard?.usesVerticalArrows() == true: handle(.up)
            case UIKeyCommand.inputDownArrow where toolbarKeyboard?.usesVerticalArrows() == true: handle(.down)
            case "\r", " ": handle(.activate)
            case UIKeyCommand.inputEscape: handle(.cancel)
            default: break
            }
        }

        @objc private func performBrowserCommand(_ key: UIKeyCommand) {
            guard key.propertyList as? String == commandBindingID, commandOwner != nil,
                window?.isKeyWindow == true, let input = key.input
            else { return }
            let binding = ShortcutBinding(input, modifiers: UInt(key.modifierFlags.rawValue))
            guard let command = shortcuts.first(where: { $0.bindings.contains(binding) })?.command else { return }
            browserCommand?(command)
        }
    }
#endif
