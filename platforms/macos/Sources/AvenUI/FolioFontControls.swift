#if AVEN_FOLIO
    import AvenCore
    import AvenKit
    import CAvenFolio
    import SwiftUI

    enum FolioEmphasis: String, CaseIterable {
        case bold = "Bold"
        case italic = "Italic"
        case underline = "Underline"
        case strikethrough = "Strikethrough"

        var key: WritableKeyPath<FolioStyle, Bool> {
            switch self {
            case .bold: \.bold
            case .italic: \.italic
            case .underline: \.underline
            case .strikethrough: \.strikethrough
            }
        }

        var shortcut: ShortcutBinding {
            switch self {
            case .bold: ShortcutBinding("b")
            case .italic: ShortcutBinding("i")
            case .underline: ShortcutBinding("u")
            case .strikethrough: ShortcutBinding("x", [.command, .shift])
            }
        }

        @ViewBuilder var letter: some View {
            switch self {
            case .bold: Text("B").font(.system(size: 15, weight: .bold))
            case .italic: Text("I").font(.system(size: 16, weight: .semibold, design: .serif)).italic()
            case .underline: Text("U").font(.system(size: 14, weight: .medium)).underline()
            case .strikethrough:
                Text("S").font(.system(size: 14, weight: .medium)).overlay {
                    Rectangle().frame(width: 14, height: 1.25)
                }
            }
        }
    }

    extension FolioSession {
        func toggleEmphasis(_ option: FolioEmphasis, for target: FolioStyleTarget) {
            guard target.kind == .text || target.kind == .note, let current = style(for: target) else { return }
            changeStyle(option.key, to: !current[keyPath: option.key], for: target)
        }
    }

    struct FolioFontControls: View {
        @ObservedObject var session: FolioSession
        let target: FolioStyleTarget
        let style: FolioStyle
        @State private var showFonts = false
        @State private var showSizes = false
        @State private var preview: Int?

        var body: some View {
            disclosure("Font", value: style.font.family, open: $showFonts)
                .popover(isPresented: $showFonts, arrowEdge: .bottom) {
                    FolioFontList(selected: style.font) { font in
                        session.changeStyle(\.font, to: font, for: target)
                        showFonts = false
                    }
                }
            disclosure("Font size", value: "\(preview ?? style.size) pt", open: $showSizes)
                .popover(isPresented: $showSizes, arrowEdge: .bottom) {
                    FolioSizeList(session: session, target: target, original: style.size, preview: $preview) {
                        showSizes = false
                    }
                }
        }

        private func disclosure(_ label: String, value: String, open: Binding<Bool>) -> some View {
            Button {
                open.wrappedValue.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text(value).monospacedDigit().lineLimit(1)
                    Image(avenSymbol: "chevron.down", size: 10).foregroundStyle(.secondary)
                }.padding(.horizontal, 5).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.primary).folioTooltip(label)
            .accessibilityLabel(label).accessibilityValue(value)
        }
    }

    #if AVEN_FOLIO_EIDOS
        import EidosHost

        struct FolioChoices: View {
            let kind: UInt8
            let labels: [String]
            let selected: Int?
            var papers: [FolioNotePaper] = []
            let action: (UInt8, Int) -> Void
            @Environment(\.colorScheme) private var scheme

            var body: some View {
                let snapshot = Data([UInt8(selected ?? 255), scheme == .dark ? 1 : 0])
                EidosFolioSurface(
                    create: create, snapshot: snapshot,
                    onIntent: { event in
                        guard event.count == 2, labels.indices.contains(Int(event[1])) else { return }
                        action(event[0], Int(event[1]))
                    })
            }

            private func create() -> OpaquePointer? {
                var data = [UInt8]()
                for (index, label) in labels.enumerated() {
                    data.append(UInt8(label.utf8.count))
                    data.append(contentsOf: label.utf8)
                    if kind == 2 {
                        for color in [papers[index].fill, papers[index].fold] {
                            for shift in [16, 8, 0] { data.append(UInt8(truncatingIfNeeded: color >> shift)) }
                        }
                    }
                }
                return data.withUnsafeBufferPointer { aven_folio_choices_create(kind, $0.baseAddress, $0.count) }
            }

            func scrolling(to index: Int?) -> some View {
                let step: CGFloat = kind == 0 ? 30 : 29
                let viewport: CGFloat = kind == 0 ? 310 : 224
                let inset: CGFloat = kind == 0 ? 6 : 0
                let height = step * CGFloat(labels.count - 1) + 28
                let offset = CGFloat(index ?? 0) * step + inset + 14 - viewport / 2
                let fraction = min(1, max(0, offset / max(1, height + 2 * inset - viewport)))
                return ScrollView {
                    self.frame(width: kind == 0 ? 192 : 118, height: height).padding(inset)
                }
                .defaultScrollAnchor(UnitPoint(x: 0, y: fraction))
                .frame(width: kind == 0 ? 204 : 118, height: viewport)
            }
        }

        private final class FolioPointField: NSTextField, NSTextFieldDelegate {
            var emit: ((Data) -> Void)?

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard window != nil else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.emit != nil else { return }
                    self.window?.makeFirstResponder(self)
                }
            }

            func update(_ data: Data) {
                guard data.count == 2 else { return }
                placeholderString = data[0] == 0 ? "Custom" : String(data[0])
                if data[1] != 0 {
                    let value = String(data[1])
                    stringValue = value
                    currentEditor()?.string = value
                    (currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: value.utf16.count, length: 0))
                }
            }

            private func send(_ op: UInt8) {
                var data = Data([op])
                data.append(contentsOf: (currentEditor()?.string ?? stringValue).utf8)
                emit?(data)
            }

            func controlTextDidChange(_ obj: Notification) { send(0) }

            func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
                guard !textView.hasMarkedText() else { return false }
                switch selector {
                case #selector(NSResponder.insertNewline(_:)): send(1)
                case #selector(NSResponder.cancelOperation(_:)): send(2)
                case #selector(NSResponder.moveUp(_:)): send(3)
                case #selector(NSResponder.moveDown(_:)): send(4)
                default: return false
                }
                return true
            }

            static func register(in registry: EidosNativeRegistry) {
                registry.register("dev.aven.folio.sizeentry", version: 1) { label, initial, emit, _ in
                    let field = FolioPointField(frame: .zero)
                    field.delegate = field
                    field.emit = emit
                    field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
                    field.setAccessibilityLabel(label)
                    field.update(initial)
                    return EidosNativeComponent(
                        view: field, update: { field.update($0) }, measure: { _ in .zero },
                        keyboardState: { .textInput },
                        dispose: {
                            field.emit = nil; field.delegate = nil
                        })
                }
            }
        }
    #endif

    struct FolioFontList: View {
        let selected: FolioFont
        let choose: (FolioFont) -> Void
        #if AVEN_FOLIO_EIDOS
            var body: some View {
                let fonts = FolioFont.allCases
                let index = fonts.firstIndex(of: selected)
                FolioChoices(kind: 0, labels: fonts.map(\.family), selected: index) { op, i in
                    if op == 1 { choose(fonts[i]) }
                }.scrolling(to: index)
            }
        #else
            @State private var hovered: FolioFont?

            var body: some View {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(FolioFont.allCases, id: \.self) { font in
                                FolioChoiceRow(
                                    label: font.family, font: .custom(font.family, size: 14),
                                    selected: font == selected, hovered: font == hovered
                                ) { choose(font) }
                                .onHover { over in
                                    if over { hovered = font } else if hovered == font { hovered = nil }
                                }
                            }
                        }.padding(6)
                    }.onAppear { proxy.scrollTo(selected, anchor: .center) }
                }.frame(width: 204, height: 310)
            }
        #endif
    }

    #if !AVEN_FOLIO_EIDOS
        private struct FolioChoiceRow: View {
            let label: String
            let font: Font
            let selected: Bool
            let hovered: Bool
            let choose: () -> Void

            var body: some View {
                Button(action: choose) {
                    HStack {
                        Text(label).font(font).lineLimit(1)
                        Spacer()
                        if selected { Image(avenSymbol: "checkmark", size: 12).accessibilityHidden(true) }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(
                        Color.primary.opacity(hovered ? 0.14 : selected ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }

    #endif

    struct FolioSizeDraft {
        static let presets = [10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 72, 96]
        var custom = ""
        var hovered: Int?
        var typed: Int? {
            let digits = custom.trimmingCharacters(in: .whitespacesAndNewlines)
            guard digits.allSatisfy(\.isNumber), let size = Int(digits), (10...96).contains(size) else { return nil }
            return size
        }
        var preview: Int? { hovered ?? typed }

        mutating func step(_ delta: Int, from original: Int) {
            custom = String(min(96, max(10, (typed ?? original) + delta)))
            hovered = nil
        }
    }

    extension FolioSession {
        func previewSize(_ size: Int?, for target: FolioStyleTarget) {
            guard let id = target.id, id == status.selection, target.kind == status.inspectorKind,
                target.kind == .text || target.kind == .note, size == nil || styleTarget == target
            else {
                return
            }
            send(FolioPreviewSize, at: CGPoint(x: 0, y: CGFloat(id)), scale: Double(size ?? 0))
        }
    }

    struct FolioSizeList: View {
        let session: FolioSession
        let target: FolioStyleTarget
        @State var original: Int
        @Binding var preview: Int?
        let close: () -> Void
        @State private var finished = false
        #if AVEN_FOLIO_EIDOS
            @State private var typed: Int?
            @State private var hovered: Int?

            var body: some View {
                let presets = FolioSizeDraft.presets
                VStack(spacing: 4) {
                    EidosFolioSurface(
                        create: { aven_folio_size_entry_create(UInt8(original), presets.contains(original)) },
                        snapshot: Data(), onIntent: handleEntry, configure: FolioPointField.register
                    ).frame(width: 118, height: 49)
                    Divider()
                    FolioChoices(
                        kind: 1, labels: presets.map(String.init), selected: presets.firstIndex(of: typed ?? original)
                    ) { op, i in
                        guard !finished else { return }
                        let size = presets[i]
                        if op == 1 {
                            finish(size)
                        } else if op == 0 {
                            hovered = size
                        } else if hovered == size {
                            hovered = nil
                        }
                    }.scrolling(to: presets.firstIndex(of: original))
                }
                .padding(7).frame(width: 132)
                .onChange(of: hovered ?? typed) { _, next in
                    guard !finished else { return }
                    preview = next
                    session.previewSize(next, for: target)
                }
                .onExitCommand { finish(nil) }
                .onDisappear { if !finished { apply(typed) } }
            }

            private func handleEntry(_ event: Data) {
                guard !finished, event.count == 2 else { return }
                switch event[0] {
                case 0:
                    typed = event[1] == 0 ? nil : Int(event[1])
                    hovered = nil
                case 1: finish(Int(event[1]))
                case 2: finish(nil)
                default: break
                }
            }
        #else
            @State private var draft = FolioSizeDraft()
            @FocusState private var editing: Bool

            var body: some View {
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        TextField(
                            FolioSizeDraft.presets.contains(original) ? "Custom" : String(original), text: $draft.custom
                        )
                        .textFieldStyle(.plain).monospacedDigit().focused($editing)
                        .accessibilityLabel("Custom font size in points")
                        .onKeyPress(.upArrow) {
                            draft.step(1, from: original)
                            return .handled
                        }
                        .onKeyPress(.downArrow) {
                            draft.step(-1, from: original)
                            return .handled
                        }
                        .onSubmit {
                            if let size = draft.typed { finish(size) }
                        }
                        Text("pt").foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(editing ? 0.35 : 0)))
                    Text("10–96 pt").font(.caption).foregroundStyle(
                        !draft.custom.isEmpty && draft.typed == nil ? Color.primary : Color.secondary
                    ).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 1) {
                                ForEach(FolioSizeDraft.presets, id: \.self) { size in
                                    FolioChoiceRow(
                                        label: String(size), font: .body.monospacedDigit(),
                                        selected: (draft.typed ?? original) == size, hovered: draft.hovered == size
                                    ) { finish(size) }
                                    .accessibilityLabel("\(size) points")
                                    .onHover { over in
                                        if over {
                                            draft.hovered = size
                                        } else if draft.hovered == size {
                                            draft.hovered = nil
                                        }
                                    }.id(size)
                                }
                            }
                        }.frame(height: 224)
                            .onAppear { proxy.scrollTo(original, anchor: .center) }
                    }
                }
                .padding(7).frame(width: 132)
                .onAppear { editing = true }
                .onChange(of: draft.custom) { draft.hovered = nil }
                .onChange(of: draft.preview) {
                    if !finished {
                        preview = draft.preview
                        session.previewSize(draft.preview, for: target)
                    }
                }
                .onExitCommand { finish(nil) }
                .onDisappear { if !finished { apply(draft.typed) } }
            }

        #endif

        private func finish(_ size: Int?) {
            finished = true
            apply(size)
            close()
        }

        private func apply(_ size: Int?) {
            preview = nil
            if let size, session.styleTarget == target {
                session.changeStyle(\.size, to: size, for: target)
            } else {
                session.previewSize(nil, for: target)
            }
        }
    }
#endif
