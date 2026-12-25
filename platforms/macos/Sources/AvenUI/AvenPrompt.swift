import AppKit
import SwiftUI

enum QuitWarning {
    static let key = QuitPreference.key
    static let defaultValue = QuitPreference.defaultValue

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        QuitPreference.enabled(defaults.object(forKey: key) as? Bool)
    }

    struct Checkbox: View {
        let shortcut: String?
        @AppStorage(QuitWarning.key) private var isEnabled = QuitWarning.defaultValue

        var body: some View {
            Toggle(shortcut.map { "Ask before quitting with \($0)" } ?? "Ask before quitting", isOn: $isEnabled)
                .toggleStyle(.checkbox)
        }
    }
}

@_cdecl("AvenUIShowWebPrompt")
public func avenUIShowWebPrompt(
    _ parent: NSWindow, _ title: NSString, _ message: NSString, _ origin: NSString?, _ input: NSString?,
    _ accept: NSString, _ cancel: NSString?, _ destructive: Bool, _ permissionRequest: Bool,
    _ completion: @escaping @convention(block) (NSString?) -> Void
) -> NSWindow? {
    MainActor.assumeIsolated {
        AvenPrompt(
            title: title as String, message: message as String, accept: accept as String, cancel: cancel as String?,
            origin: origin as String?, input: input as String?, destructive: destructive,
            permissionRequest: permissionRequest
        ).present(in: parent) { completion($0 as NSString?) }
    }
}

@MainActor
private struct ExternalApplicationChoice: View {
    let application: String
    let changed: (Bool) -> Void
    @State private var remember = false

    var body: some View {
        Toggle("Always allow this site to open \(application)", isOn: $remember)
            .toggleStyle(.checkbox)
            .onChange(of: remember) { changed(remember) }
    }
}

@_cdecl("AvenUIShowExternalApplicationPrompt")
public func avenUIShowExternalApplicationPrompt(
    _ parent: NSWindow, _ application: NSString, _ origin: NSString?, _ canRemember: Bool,
    _ completion: @escaping @convention(block) (Bool, Bool) -> Void
) -> NSWindow? {
    MainActor.assumeIsolated {
        var remember = false
        return AvenPrompt(
            title: "Open \(application)?", message: "This page wants to open an application on your Mac.",
            accept: "Open \(application)", origin: origin as String?, permissionRequest: true,
            accessory: canRemember
                ? AnyView(ExternalApplicationChoice(application: application as String) { remember = $0 }) : nil
        ).present(in: parent) { completion($0 != nil, $0 != nil && canRemember && remember) }
    }
}

@MainActor
struct AvenPrompt {
    let title: String
    let message: String
    let accept: String
    var cancel: String? = "Cancel"
    var origin: String?
    var input: String?
    var destructive = false
    var permissionRequest = false
    var accessory: AnyView?
    var alternate: (title: String, action: () -> Void)?

    static func unsavedFolios(_ count: Int, restarting: Bool) -> Self {
        let action = restarting ? "restart" : "quit"
        return Self(
            title: count == 1 ? "Couldn’t save a Folio" : "Couldn’t save \(count) Folios",
            message: "If you \(action) now, you’ll lose unsaved changes. Try saving again or cancel to keep working.",
            accept: restarting ? "Restart Anyway" : "Quit Anyway", destructive: true)
    }

    static func resetSite(_ host: String) -> Self {
        Self(
            title: "Reset appearance for \(host)?",
            message: "Your custom CSS, hidden elements and cleanup choices for this site will be removed.",
            accept: "Reset Site", destructive: true)
    }

    func confirm(action: @escaping () -> Void) {
        confirm(in: NSApp.keyWindow, action: action)
    }

    func confirm(in parent: NSWindow?, action: @escaping () -> Void) {
        present(in: parent) { if $0 != nil { action() } }
    }

    @discardableResult
    func present(in parent: NSWindow?, completion: @escaping (String?) -> Void) -> NSWindow? {
        presentChoice(in: parent, alternateTitle: alternate?.title) { outcome in
            outcome.complete(completion) {
                if let alternate { DispatchQueue.main.async { alternate.action() } }
            }
        }
    }

    /// Return one decision even when the alternate button is chosen.
    @discardableResult
    func presentChoice(
        in parent: NSWindow?, alternateTitle: String?, completion: @escaping (PromptOutcome) -> Void
    ) -> NSWindow? {
        guard let parent, parent.attachedSheet == nil, let parentView = parent.contentView else {
            completion(.cancel)
            return nil
        }
        let width = min(408, max(280, parentView.bounds.width - 40))
        var response: String?
        return Self.presentSheet(in: parent, title: title, permissionRequest: permissionRequest) { panel in
            AnyView(
                AvenPromptCard(
                    prompt: self, width: width, alternateTitle: alternateTitle,
                    chooseAlternate: { [weak panel] in
                        guard let panel else { return }
                        panel.sheetParent?.endSheet(panel, returnCode: .alertThirdButtonReturn)
                    }
                ) { [weak panel] value in
                    guard let panel, let parent = panel.sheetParent else { return }
                    response = value
                    parent.endSheet(panel, returnCode: value == nil ? .cancel : .OK)
                }.frame(width: width))
        } completion: { result in
            let outcome: PromptOutcome
            switch result {
            case .OK where response != nil: outcome = .accept(response)
            case .alertThirdButtonReturn: outcome = .alternate
            default: outcome = .cancel
            }
            completion(outcome)
        }
    }

    static func presentSheet(
        in parent: NSWindow, title: String, size: NSSize? = nil, permissionRequest: Bool = false,
        content: (NSWindow) -> AnyView, completion: @escaping (NSApplication.ModalResponse) -> Void
    ) -> NSWindow? {
        guard parent.attachedSheet == nil, let parentView = parent.contentView else { return nil }
        let panel = AvenPromptPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        panel.title = title
        if permissionRequest { panel.level = .modalPanel }
        panel.appearance = parent.effectiveAppearance
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        let card = content(panel)
        let host: NSHostingView<AnyView>
        if let size {
            host = NSHostingView(
                rootView: AnyView(
                    card.frame(
                        width: min(size.width, max(300, parentView.bounds.width - 40)),
                        height: min(size.height, max(280, parentView.bounds.height - 40)))))
        } else {
            host = NSHostingView(rootView: card)
        }
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        let scrim = NSView(frame: parentView.bounds)
        scrim.autoresizingMask = [.width, .height]
        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        parentView.addSubview(scrim, positioned: .above, relativeTo: nil)
        parent.beginSheet(panel) { result in
            scrim.removeFromSuperview()
            panel.orderOut(nil)
            panel.contentView = nil
            completion(result)
        }
        return panel
    }

    static func position(_ sheet: NSWindow, in parent: NSWindow, using rect: NSRect) -> NSRect {
        guard sheet is AvenPromptPanel, let content = parent.contentView else { return rect }
        var position = rect
        position.origin.y = min(content.bounds.height, (content.bounds.height + sheet.frame.height) / 2)
        return position
    }
}

private final class AvenPromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.charactersIgnoringModifiers == "\u{1B}",
            event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
            (firstResponder as? NSTextView)?.hasMarkedText() != true,
            let parent = sheetParent
        {
            parent.endSheet(self, returnCode: .cancel)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct AvenPromptCard: View {
    let prompt: AvenPrompt
    let width: CGFloat
    let alternateTitle: String?
    let chooseAlternate: () -> Void
    let respond: (String?) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var text: String
    @State private var acceptReady: Bool
    @FocusState private var editing: Bool

    init(
        prompt: AvenPrompt, width: CGFloat, alternateTitle: String?,
        chooseAlternate: @escaping () -> Void, respond: @escaping (String?) -> Void
    ) {
        self.prompt = prompt
        self.width = width
        self.alternateTitle = alternateTitle
        self.chooseAlternate = chooseAlternate
        self.respond = respond
        _text = State(initialValue: prompt.input ?? "")
        _acceptReady = State(initialValue: !prompt.permissionRequest)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
                    .frame(width: 34, height: 34).accessibilityHidden(true)
                if let origin = prompt.origin {
                    Text(verbatim: origin).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Text(verbatim: prompt.title).font(.system(size: 18, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)
            if messageHeight > 132 {
                ScrollView { message }.frame(height: 132)
            } else {
                message.fixedSize(horizontal: false, vertical: true)
            }
            if prompt.input != nil {
                TextField("Response", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onSubmit { respond(text) }
            }
            if let accessory = prompt.accessory { accessory }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if let cancel = prompt.cancel {
                    let cancelButton = button(cancel, hint: "esc", primary: false) { respond(nil) }
                    if prompt.destructive || prompt.permissionRequest {
                        cancelButton.keyboardShortcut(.defaultAction)
                    } else {
                        cancelButton.keyboardShortcut(.cancelAction)
                    }
                }
                if let alternateTitle {
                    button(alternateTitle, hint: nil, primary: false, action: chooseAlternate)
                }
                let acceptButton = button(
                    prompt.accept, hint: prompt.destructive || prompt.permissionRequest ? nil : "↵", primary: true
                ) {
                    respond(text)
                }.disabled(!acceptReady)
                if prompt.destructive || prompt.permissionRequest {
                    acceptButton
                } else {
                    acceptButton.keyboardShortcut(.defaultAction)
                }
            }.padding(.top, 7)
        }
        .padding(24)
        .background(
            colorScheme == .dark ? Color(red: 0.09, green: 0.11, blue: 0.15) : Color(nsColor: .windowBackgroundColor),
            in: RoundedRectangle(cornerRadius: 19)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 19).strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false)
        }
        .onAppear { editing = prompt.input != nil }
        .task {
            if prompt.permissionRequest {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                acceptReady = true
            }
        }
        .onExitCommand { respond(prompt.cancel == nil ? text : nil) }
        .accessibilityAddTraits(.isModal)
    }

    private var message: some View {
        Text(verbatim: prompt.message)
            .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.75))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var messageHeight: CGFloat {
        (prompt.message as NSString).boundingRect(
            with: NSSize(width: width - 48, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 13)]
        ).height
    }

    private func button(_ title: String, hint: String?, primary: Bool, action: @escaping () -> Void) -> some View {
        let tint =
            prompt.destructive ? Color(red: 0.77, green: 0.19, blue: 0.18) : Color(red: 0.29, green: 0.34, blue: 0.70)
        return Button(action: action) {
            HStack(spacing: 8) {
                Text(verbatim: title).fontWeight(.semibold).lineLimit(1)
                if let hint {
                    Text(verbatim: hint).font(.system(size: 10, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(.primary.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityHidden(true)
                }
            }.font(.system(size: 12)).padding(.horizontal, 11).frame(height: 32)
                .foregroundStyle(primary ? Color.white : Color.primary)
                .background(primary ? tint : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(AvenButtonStyle(layout: .row)).accessibilityLabel(title)
    }
}
