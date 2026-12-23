#if AVEN_FOLIO_EIDOS
    import CAvenFolio
    import SwiftUI

    /// The surface decides which controls exist and where to anchor transient UI.
    /// Never apply an intent from a dismissed popover to the next selection.
    struct FolioEidosInspector: View {
        enum Content {
            case object(FolioStyleTarget, FolioStyle)
            case connection(UInt32, FolioConnection)
            case prompt
        }

        private enum Action: UInt8 {
            case font = 1, size, bold, italic, underline, strike, left, center, right, top, middle, bottom
            case text, paper, stroke, width, opacity, border, borderWidth, fill, radius
            case elbow, curve, path, ink, pattern, ends, label, cancel

            var channel: FolioColorChannel? {
                switch self {
                case .text: .text
                case .stroke, .ink: .stroke
                case .border: .border
                case .fill: .fill
                default: nil
                }
            }

            var measure: WritableKeyPath<FolioStyle, Int>? {
                switch self {
                case .borderWidth, .width: \.width
                case .opacity: \.opacity
                case .radius: \.radius
                default: nil
                }
            }

            var title: String {
                switch self {
                case .width: "Thickness"
                case .borderWidth: "Border width"
                case .radius: "Corners"
                case .paper: "Note background"
                case .strike: "Strikethrough"
                case .size: "Font size"
                case .top, .middle, .bottom, .left, .center, .right: "Align " + String(describing: self)
                case .elbow: "Right angles"
                case .curve: "Bézier curve"
                case .path: "Edit path"
                case .cancel: "Cancel connection"
                case .pattern: "Stroke pattern"
                default: channel.map { $0.rawValue + " color" } ?? String(describing: self).capitalized
                }
            }

            var emphasis: FolioEmphasis? {
                switch self {
                case .bold: .bold
                case .italic: .italic
                case .underline: .underline
                case .strike: .strikethrough
                default: nil
                }
            }
        }

        private struct Anchor: Equatable {
            let action: Action
            let frame: CGRect
        }

        @ObservedObject var session: FolioSession
        let content: Content
        @Environment(\.colorScheme) private var scheme
        @Environment(\.controlActiveState) private var active
        @State private var hover: Anchor?
        @State private var hint: Anchor?
        @State private var open: Anchor?
        @State private var pendingSize: Int?
        @State private var pendingMeasure: Int?
        @State private var pendingPaint: FolioPaint?

        private var kind: UInt8 {
            switch content {
            case .prompt: return 7
            case .connection: return 6
            case .object(let target, _):
                switch target.kind {
                case .text: return session.status.editingShape ? 1 : 0
                case .note: return 2
                case .pen, .arrow: return 3
                case .rectangle, .diamond: return 4
                case .ellipse: return 5
                }
            }
        }

        private var snapshot: Data {
            var style: FolioStyle?
            var line: FolioLineStyle?
            switch content {
            case .object(_, let value): style = value
            case .connection(_, let link): line = link.style
            case .prompt: break
            }
            if let channel = open?.action.channel, let pendingPaint {
                if let current = style { style = channel.applying(pendingPaint, to: current) }
                line?.color = pendingPaint.rgb
                line?.opacity = pendingPaint.opacity
            }
            if let key = open?.action.measure, let pendingMeasure {
                style?[keyPath: key] = pendingMeasure
                line?.width = pendingMeasure
            }
            var bits = 0
            if let style {
                for (index, trait) in FolioEmphasis.allCases.enumerated() where style[keyPath: trait.key] {
                    bits |= 1 << index
                }
            }
            let horizontal = FolioAlignment.allCases.firstIndex(of: style?.align ?? .left) ?? 0
            let vertical = FolioVerticalAlignment.allCases.firstIndex(of: style?.vertical ?? .top) ?? 0
            let pattern = FolioLineStyle.Pattern.allCases.firstIndex(of: line?.pattern ?? .solid) ?? 0
            let stroke = style?.color ?? line?.color ?? 0
            var values = [1, scheme == .dark ? 1 : 0, bits, horizontal, vertical]
            values.append(style?.width ?? line?.width ?? 0)
            values.append(style?.opacity ?? line?.opacity ?? 100)
            values.append(style?.radius ?? 0)
            values.append(pendingSize ?? style?.size ?? 0)
            for rgb in [stroke, style?.textColor ?? stroke, style?.fill ?? 0] {
                values.append(contentsOf: [rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255])
            }
            values.append(style?.fillOpacity ?? 100)
            values.append((line?.smooth ?? session.smoothConnections) ? 1 : 0)
            values.append(pattern)
            values.append(line?.label.isEmpty == false ? 1 : 0)
            values.append(session.status.selection == nil ? 0 : 1)
            var data = Data(values.map { UInt8(clamping: $0) })
            if let style { data.append(contentsOf: style.font.family.utf8) }
            return data
        }

        private func inspector(_ layout: UInt8) -> some View {
            let width = CGFloat(aven_folio_inspector_size(kind, layout, false))
            let height = CGFloat(aven_folio_inspector_size(kind, layout, true))
            return EidosFolioSurface(
                create: { aven_folio_inspector_create(kind, layout) },
                snapshot: snapshot, onIntent: handle
            )
            .id(Int(kind) * 3 + Int(layout))
            .frame(width: width, height: height)
        }

        var body: some View {
            let compact: UInt8 = aven_folio_inspector_size(kind, 2, false) == 0 ? 1 : 2
            ViewThatFits(in: .horizontal) {
                inspector(0)
                if compact == 2 { inspector(1) }
                inspector(compact)
                ScrollView(.horizontal) { inspector(compact) }.scrollIndicators(.hidden).fixedSize(
                    horizontal: false, vertical: true)
            }
            .popover(
                isPresented: Binding(get: { open != nil }, set: { if !$0 { dismiss() } }),
                attachmentAnchor: .rect(.rect(open?.frame ?? .zero)), arrowEdge: .bottom
            ) {
                if let action = open?.action { panel(action) }
            }
            .task(id: hover) {
                hint = nil
                guard let hover else { return }
                do { try await Task.sleep(for: FolioTooltip.delay) } catch { return }
                if open == nil { hint = hover }
            }
            .onChange(of: active) { if active == .inactive { hover = nil } }
            .folioTooltipTarget(
                hint.map { FolioTooltip(title: $0.action.title, key: $0.action.emphasis?.shortcut.display) },
                button: hint?.frame
            )
            .modifier(FolioControlPlate())
            .accessibilityElement(children: .contain)
            .accessibilityLabel(
                kind >= 6
                    ? "Connection" : session.status.selection == nil ? "New object style" : "Selected object style")
        }

        private func dismiss() {
            open = nil
            pendingMeasure = nil
            pendingPaint = nil
            pendingSize = nil
        }

        private func handle(_ data: Data) {
            guard data.count == 6, let action = Action(rawValue: data[1]) else { return }
            let rect = CGRect(x: Int(data[2]) | Int(data[3]) << 8, y: Int(data[4]), width: Int(data[5]), height: 28)
            let anchor = Anchor(action: action, frame: rect)
            switch data[0] {
            case 2: hover = anchor
            case 3: if hover == anchor { hover = nil }
            case 1:
                hover = nil
                switch content {
                case .object(let target, _):
                    guard target == session.styleTarget else { return }
                    if let option = action.emphasis {
                        session.toggleEmphasis(option, for: target)
                    } else if (Action.left.rawValue...Action.right.rawValue).contains(action.rawValue) {
                        let value = FolioAlignment.allCases[Int(action.rawValue - Action.left.rawValue)]
                        session.changeStyle(\.align, to: value, for: target)
                    } else if (Action.top.rawValue...Action.bottom.rawValue).contains(action.rawValue) {
                        let value = FolioVerticalAlignment.allCases[Int(action.rawValue - Action.top.rawValue)]
                        session.changeStyle(\.vertical, to: value, for: target)
                    } else {
                        open = anchor
                    }
                case .connection(let id, let link):
                    guard id == session.status.selection else { return }
                    if action == .elbow || action == .curve {
                        var next = link.style
                        next.smooth = action == .curve
                        session.setConnection(next, id: id)
                    } else {
                        open = anchor
                    }
                case .prompt:
                    if action == .cancel {
                        session.perform(.select)
                    } else {
                        session.smoothConnections = action == .curve
                        session.send(FolioArmConnection, scale: session.smoothConnections ? 1 : 0)
                    }
                }
            default: break
            }
        }

        @ViewBuilder private func panel(_ action: Action) -> some View {
            switch content {
            case .object(let target, let style):
                if let channel = action.channel {
                    FolioColorPicker(channel: channel, initial: channel.paint(in: style)) { next in
                        pendingPaint = next
                        session.applyStyle(
                            channel.applying(next, to: style), for: target, preview: true,
                            field: channel == .text ? .color : nil)
                    } complete: { paint in
                        if let paint, session.styleTarget == target {
                            session.applyStyle(
                                channel.applying(paint, to: style), for: target,
                                field: channel == .text ? .color : nil)
                            FolioRecentColors.record(paint.rgb)
                        } else if let id = target.id, session.status.selection == id {
                            session.send(FolioPreviewStyle, at: CGPoint(x: 0, y: CGFloat(id)))
                        }
                        dismiss()
                    }
                } else if let key = action.measure {
                    FolioSlider(
                        label: action.title, value: style[keyPath: key],
                        range: key == \.width ? 1...32 : 0...100, unit: key == \.opacity ? "%" : " pt"
                    ) {
                        pendingMeasure = $0.isPreview ? $0.value : nil
                        session.adjustStyle(key, for: target, change: $0)
                    }
                } else if action == .font {
                    FolioFontList(selected: style.font) {
                        session.changeStyle(\.font, to: $0, for: target)
                        dismiss()
                    }
                } else if action == .size {
                    FolioSizeList(
                        session: session, target: target, original: style.size, preview: $pendingSize, close: dismiss)
                } else if action == .paper,
                    let paper = session.status.notePapers.first(where: { $0.fill == style.fill })
                {
                    FolioNotePalette(papers: session.status.notePapers, selected: paper) {
                        session.adjustStyle(\.fill, for: target, change: $0)
                        if case .commit = $0 { dismiss() }
                    }
                }
            case .connection(let id, let link):
                connectionPanel(action, id: id, link: link)
            case .prompt: EmptyView()
            }
        }

        @ViewBuilder private func connectionPanel(_ action: Action, id: UInt32, link: FolioConnection) -> some View {
            switch action {
            case .ink:
                FolioColorPicker(channel: .stroke, initial: link.style.paint) { paint in
                    pendingPaint = paint
                    var next = link.style
                    next.color = paint.rgb
                    next.opacity = paint.opacity
                    session.setConnection(next, id: id, preview: true)
                } complete: { paint in
                    if let paint {
                        var next = link.style
                        next.color = paint.rgb
                        next.opacity = paint.opacity
                        session.setConnection(next, id: id)
                        FolioRecentColors.record(paint.rgb)
                    } else {
                        session.setConnection(nil, id: id, preview: true)
                    }
                    dismiss()
                }
            case .width:
                FolioSlider(label: action.title, value: link.style.width, range: 1...32, unit: " pt") {
                    pendingMeasure = $0.isPreview ? $0.value : nil
                    session.adjustConnectionWidth($0, id: id)
                }
            case .label: FolioConnectionLabel(session: session, id: id, style: link.style, close: dismiss)
            default: FolioLineOptions(session: session, id: id, link: link, page: action.rawValue, done: dismiss)
            }
        }
    }
#endif

#if AVEN_FOLIO_EIDOS
    struct FolioLineOptions: View {
        @ObservedObject var session: FolioSession
        let id: UInt32
        let link: FolioConnection
        let page: UInt8
        let done: () -> Void

        var body: some View {
            let ends = FolioLineStyle.End.allCases
            let patterns = FolioLineStyle.Pattern.allCases
            let snapshot = Data([
                UInt8(ends.firstIndex(of: link.style.start) ?? 0), UInt8(ends.firstIndex(of: link.style.end) ?? 0),
                UInt8(patterns.firstIndex(of: link.style.pattern) ?? 0), UInt8(clamping: link.bends.count),
                link.corners == nil ? 0 : 1, link.style.smooth ? 1 : 0,
            ])
            EidosFolioSurface(create: { aven_folio_line_create(page) }, snapshot: snapshot) { bytes in
                guard bytes.count == 2, session.status.selection == id, var style = session.status.link?.style else {
                    return
                }
                let index = Int(bytes[1])
                switch page {
                case 24 where index < 3:
                    session.send(FolioBend, scale: [1, -1, 0][index])
                    done()
                case 26 where patterns.indices.contains(index):
                    style.pattern = patterns[index]
                    session.setConnection(style, id: id)
                    done()
                case 27 where ends.indices.contains(index):
                    if bytes[0] == 0 { style.start = ends[index] } else { style.end = ends[index] }
                    session.setConnection(style, id: id)
                default: break
                }
            }
            .frame(width: page == 27 ? 234 : 187, height: page == 27 ? 192 : page == 24 ? 163 : 104)
            .onExitCommand(perform: done)
        }
    }
#endif
