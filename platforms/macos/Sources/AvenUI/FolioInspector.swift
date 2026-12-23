#if AVEN_FOLIO
    import SwiftUI
    import CAvenFolio
    #if AVEN_FOLIO_EIDOS
        import EidosHost
    #endif

    enum FolioFont: String, Codable, CaseIterable {
        case sans, serif, mono, rounded
        case arial, verdana, trebuchet, gill, optima, baskerville, charter, cochin, palatino, times, rockwell, courier
        var family: String {
            switch self {
            case .sans: "Helvetica Neue"
            case .serif: "Georgia"
            case .mono: "Menlo"
            case .rounded: "Avenir Next"
            case .arial: "Arial"
            case .verdana: "Verdana"
            case .trebuchet: "Trebuchet MS"
            case .gill: "Gill Sans"
            case .optima: "Optima"
            case .baskerville: "Baskerville"
            case .charter: "Charter"
            case .cochin: "Cochin"
            case .palatino: "Palatino"
            case .times: "Times New Roman"
            case .rockwell: "Rockwell"
            case .courier: "Courier New"
            }
        }
    }

    enum FolioAlignment: String, Codable, CaseIterable {
        case left, center, right
        var native: NSTextAlignment {
            switch self {
            case .left: .left
            case .center: .center
            case .right: .right
            }
        }
    }

    enum FolioVerticalAlignment: String, Codable, CaseIterable {
        case top, middle, bottom
    }

    struct FolioStyle: Codable, Equatable {
        var color: Int
        var textColor: Int?
        var fill: Int
        var opacity: Int
        var fillOpacity: Int
        var width: Int
        var radius: Int
        var size: Int
        var font: FolioFont
        var align: FolioAlignment
        var vertical: FolioVerticalAlignment
        var bold: Bool
        var italic: Bool
        var underline: Bool
        var strikethrough: Bool
        enum CodingKeys: String, CodingKey {
            case color, fill, opacity, width, radius, size, font, align
            case vertical, bold, italic, underline, strikethrough
            case fillOpacity = "fill_opacity"
            case textColor = "text_color"
        }
    }

    extension NSColor {
        convenience init(folioRGB value: Int) {
            self.init(
                srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
        }

        var folioRGB: Int? {
            guard let c = usingColorSpace(.sRGB) else { return nil }
            func channel(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
            return (channel(c.redComponent) << 16) | (channel(c.greenComponent) << 8) | channel(c.blueComponent)
        }
    }

    enum FolioKind: String, Decodable, CaseIterable {
        case text, note, pen, arrow, rectangle, ellipse, diamond
        var action: FolioAction {
            switch self {
            case .text: .text
            case .note: .note
            case .pen: .pen
            case .arrow: .arrow
            case .rectangle: .rectangle
            case .ellipse: .oval
            case .diamond: .diamond
            }
        }
    }

    enum FolioCharacterField: String, Encodable {
        case font, size, color
    }

    private struct FolioCharacterChange: Encodable {
        let style: FolioStyle
        let field: FolioCharacterField
    }

    struct FolioStyleTarget: Hashable {
        let kind: FolioKind
        let id: UInt32?
    }

    extension FolioSession {
        var styleTarget: FolioStyleTarget? {
            if tool == .select, let kind = status.inspectorKind, let id = status.selection {
                return FolioStyleTarget(kind: kind, id: id)
            }
            if let kind = FolioKind.allCases.first(where: { $0.action == tool }) {
                return FolioStyleTarget(kind: kind, id: nil)
            }
            return nil
        }

        func style(for target: FolioStyleTarget) -> FolioStyle? {
            guard styleTarget == target else { return nil }
            return target.id == nil ? status.defaults[target.kind.rawValue] : status.style
        }

        func changeStyle<T>(_ key: WritableKeyPath<FolioStyle, T>, to value: T, for target: FolioStyleTarget) {
            guard var next = style(for: target) else { return }
            next[keyPath: key] = value
            let field: FolioCharacterField?
            switch key as PartialKeyPath<FolioStyle> {
            case \FolioStyle.font: field = .font
            case \FolioStyle.size: field = .size
            case \FolioStyle.color, \FolioStyle.textColor: field = .color
            default: field = nil
            }
            applyStyle(next, for: target, field: field)
        }

        func adjustStyle(
            _ key: WritableKeyPath<FolioStyle, Int>, for target: FolioStyleTarget, change: FolioAdjustment
        ) {
            guard var style = style(for: target) else { return }
            guard let value = change.value else {
                if let id = target.id { send(FolioPreviewStyle, at: CGPoint(x: 0, y: CGFloat(id))) }
                return
            }
            style[keyPath: key] = value
            applyStyle(style, for: target, preview: change.isPreview)
        }

        func applyStyle(
            _ next: FolioStyle, for target: FolioStyleTarget, preview: Bool = false, field: FolioCharacterField? = nil
        ) {
            guard styleTarget == target, !preview || target.id != nil else { return }
            let data: Data?
            if let field {
                data = try? JSONEncoder().encode(FolioCharacterChange(style: next, field: field))
            } else {
                data = try? JSONEncoder().encode(next)
            }
            guard let data, let event = target.kind.action.placement else { return }
            let address = CGPoint(x: target.id == nil ? CGFloat(event.rawValue) : 0, y: CGFloat(target.id ?? 0))
            send(preview ? FolioPreviewStyle : FolioFormat, at: address, text: String(decoding: data, as: UTF8.self))
        }
    }

    struct FolioControlPlate: ViewModifier {
        @Environment(\.accessibilityReduceTransparency) private var opaque
        @Environment(\.colorSchemeContrast) private var contrast

        func body(content: Content) -> some View {
            content
                .padding(6)
                .background {
                    let outline = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    Group {
                        if opaque {
                            outline.fill(Color(nsColor: .windowBackgroundColor))
                        } else {
                            outline.fill(.regularMaterial)
                        }
                    }.shadow(color: .black.opacity(0.12), radius: 7, y: 3)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
                        .primary.opacity(contrast == .increased ? 0.5 : 0.13))
                }
        }
    }

    struct FolioInspector: View {
        @ObservedObject var session: FolioSession
        let target: FolioStyleTarget
        let style: FolioStyle
        private var showsVerticalAlignment: Bool {
            target.kind == .note || session.status.editingShape
        }

        private func measure(
            _ label: String, _ key: WritableKeyPath<FolioStyle, Int>, _ range: ClosedRange<Int>, _ unit: String
        ) -> some View {
            FolioMeasure(label: label, value: style[keyPath: key], range: range, unit: unit) {
                session.adjustStyle(key, for: target, change: $0)
            }
        }

        var body: some View {
            #if AVEN_FOLIO_EIDOS
                FolioEidosInspector(session: session, content: .object(target, style))
            #else
                ViewThatFits(in: .horizontal) {
                    controls.fixedSize()
                    if target.kind == .text || target.kind == .note {
                        VStack(spacing: 4) {
                            HStack(spacing: 6) {
                                FolioFontControls(session: session, target: target, style: style)
                                textColors
                            }
                            HStack(spacing: 6) { textOptions }
                        }.font(.system(size: 12, weight: .medium)).fixedSize()
                        if showsVerticalAlignment {
                            VStack(spacing: 4) {
                                HStack(spacing: 6) {
                                    FolioFontControls(session: session, target: target, style: style)
                                    if target.kind == .note {
                                        FolioNotePaperButton(
                                            session: session, target: target, style: style, compact: true)
                                    }
                                }
                                HStack(spacing: 6) {
                                    emphasis
                                    Divider().frame(height: 18)
                                    FolioColorButton(session: session, target: target, style: style, channel: .text)
                                }
                                HStack(spacing: 6) { alignments }
                            }.font(.system(size: 12, weight: .medium)).fixedSize()
                        }
                    }
                    ScrollView(.horizontal) { controls.fixedSize() }.scrollIndicators(.hidden).fixedSize(
                        horizontal: false, vertical: true)
                }
                .modifier(FolioControlPlate())
                .accessibilityElement(children: .contain)
                .accessibilityLabel(target.id == nil ? "New object style" : "Selected object style")
            #endif
        }

        @ViewBuilder private var textColors: some View {
            FolioColorButton(session: session, target: target, style: style, channel: .text)
            if target.kind == .note {
                FolioNotePaperButton(session: session, target: target, style: style)
            }
        }

        @ViewBuilder private var textOptions: some View {
            emphasis
            Divider().frame(height: 18)
            alignments
        }

        private var emphasis: some View {
            HStack(spacing: 2) {
                ForEach(FolioEmphasis.allCases, id: \.self) { option in
                    let selected = style[keyPath: option.key]
                    Button {
                        session.toggleEmphasis(option, for: target)
                    } label: {
                        option.letter
                            .frame(width: 28, height: 28)
                            .background(
                                selected ? Color.primary.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7)
                            ).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(option.rawValue)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .folioTooltip(option.rawValue, key: option.shortcut.display)
                }
            }
        }

        @ViewBuilder private var alignments: some View {
            alignmentButtons(FolioAlignment.allCases, key: \.align) { FolioAlignmentIcon(alignment: $0) }
            if showsVerticalAlignment {
                Divider().frame(height: 18)
                alignmentButtons(FolioVerticalAlignment.allCases, key: \.vertical) { FolioVerticalIcon(alignment: $0) }
            }
        }

        private func alignmentButtons<Choice: Hashable & RawRepresentable, Icon: View>(
            _ choices: [Choice], key: WritableKeyPath<FolioStyle, Choice>, icon: @escaping (Choice) -> Icon
        ) -> some View where Choice.RawValue == String {
            HStack(spacing: 2) {
                ForEach(choices, id: \.self) { choice in
                    let selected = style[keyPath: key] == choice
                    let label = "Align " + choice.rawValue
                    Button {
                        session.changeStyle(key, to: choice, for: target)
                    } label: {
                        icon(choice).frame(width: 28, height: 28)
                            .background(
                                selected ? Color.primary.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7)
                            ).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityLabel(label).folioTooltip(label)
                }
            }
        }

        private var controls: some View {
            HStack(spacing: 6) {
                switch target.kind {
                case .text, .note:
                    FolioFontControls(session: session, target: target, style: style)
                    Divider().frame(height: 18)
                    textOptions
                    Divider().frame(height: 18)
                    textColors
                case .pen, .arrow:
                    FolioColorButton(session: session, target: target, style: style, channel: .stroke)
                    measure("Thickness", \.width, 1...32, " pt")
                    measure("Opacity", \.opacity, 0...100, "%")
                case .rectangle, .ellipse, .diamond:
                    FolioColorButton(session: session, target: target, style: style, channel: .border)
                    measure("Border width", \.width, 1...32, " pt")
                    Divider().frame(height: 18)
                    FolioColorButton(session: session, target: target, style: style, channel: .fill)
                    if target.kind != .ellipse {
                        measure("Corners", \.radius, 0...100, " pt")
                    }
                }
            }.padding(.horizontal, 4).font(.system(size: 12, weight: .medium)).frame(height: 30)
        }
    }

    private struct FolioAlignmentIcon: View {
        let alignment: FolioAlignment
        var body: some View {
            Canvas { context, _ in
                for i in 0..<4 {
                    let width: CGFloat = i.isMultiple(of: 2) ? 16 : 10
                    let x = alignment == .left ? 6 : alignment == .right ? 22 - width : (28 - width) / 2
                    context.fill(
                        Path(
                            roundedRect: CGRect(x: x, y: 7 + CGFloat(i) * 4, width: width, height: 1.65),
                            cornerRadius: 0.8), with: .foreground)
                }
            }
        }
    }

    private struct FolioVerticalIcon: View {
        let alignment: FolioVerticalAlignment
        var body: some View {
            Canvas { context, _ in
                let y: CGFloat = alignment == .top ? 7 : alignment == .bottom ? 21 : 14
                var path = Path()
                path.move(to: CGPoint(x: 6, y: y))
                path.addLine(to: CGPoint(x: 22, y: y))
                func arrow(from side: CGFloat) {
                    let tip = y + 3 * side
                    path.move(to: CGPoint(x: 14, y: side < 0 ? 6 : 22))
                    path.addLine(to: CGPoint(x: 14, y: tip))
                    path.move(to: CGPoint(x: 11, y: tip + 3 * side))
                    path.addLine(to: CGPoint(x: 14, y: tip))
                    path.addLine(to: CGPoint(x: 17, y: tip + 3 * side))
                }
                if alignment != .top { arrow(from: -1) }
                if alignment != .bottom { arrow(from: 1) }
                context.stroke(
                    path, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }

    enum FolioAdjustment: Equatable {
        case preview(Int)
        case commit(Int)
        case cancel

        var value: Int? {
            switch self {
            case .preview(let number), .commit(let number): number
            case .cancel: nil
            }
        }

        var isPreview: Bool {
            if case .preview = self { return true }
            return false
        }
    }

    struct FolioMeasure: View {
        let label: String
        let value: Int
        let range: ClosedRange<Int>
        let unit: String
        let adjust: (FolioAdjustment) -> Void
        @State private var open = false
        @State private var preview: Int?

        var body: some View {
            let current = preview ?? value
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 4) {
                    if label == "Corners" { Text("Radius").foregroundStyle(.secondary) }
                    if label == "Thickness" || label == "Border width" {
                        Capsule().frame(width: 16, height: min(10, CGFloat(current)))
                    }
                    // Keep the popover anchor fixed when the number gains a digit.
                    Text("\(range.upperBound)\(unit)").hidden().overlay {
                        Text("\(current)\(unit)")
                    }.monospacedDigit()
                    Image(avenSymbol: "chevron.down", size: 10)
                }.padding(.horizontal, 5).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).folioTooltip(label).accessibilityLabel(label).accessibilityValue("\(current)\(unit)")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                FolioSlider(label: label, value: value, range: range, unit: unit) { change in
                    preview = change.isPreview ? change.value : nil
                    adjust(change)
                }
            }
        }
    }

    /// Keep keyboard focus on the control while indicating it on the thumb.
    struct FolioSliderThumbFocus: ViewModifier {
        @Environment(\.isFocused) private var focused

        func body(content: Content) -> some View {
            content.scaleEffect(focused ? 1.2 : 1)
        }
    }

    struct FolioSlider: View {
        let label: String
        let value: Int
        let range: ClosedRange<Int>
        let unit: String
        let adjust: (FolioAdjustment) -> Void

        #if AVEN_FOLIO_EIDOS
            @State private var previewing = false

            func measure(start: CGFloat, x: CGFloat, width: CGFloat, original: Int? = nil) -> Int {
                Int(
                    aven_folio_slider_measure(
                        UInt8(range.lowerBound), UInt8(range.upperBound), UInt8(original ?? value), start, x, width))
            }

            private var snapshot: Data {
                var data = Data([
                    UInt8(range.lowerBound), UInt8(range.upperBound), UInt8(value), UInt8(label.utf8.count),
                ])
                data.append(contentsOf: label.utf8)
                data.append(contentsOf: unit.utf8)
                return data
            }

            private func receive(_ data: Data) {
                guard data.count == 2, range.contains(Int(data[1])) else { return }
                switch data[0] {
                case 0:
                    previewing = true
                    adjust(.preview(Int(data[1])))
                case 1:
                    previewing = false
                    adjust(.commit(Int(data[1])))
                case 2: cancelDrag()
                default: break
                }
            }

            private func cancelDrag() {
                guard previewing else { return }
                previewing = false
                adjust(.cancel)
            }

            var body: some View {
                EidosFolioSurface(
                    create: { aven_folio_slider_create() }, snapshot: snapshot, onIntent: receive,
                    configure: { $0.registerStepTrack() }
                )
                .frame(width: 220, height: 70)
                .onDisappear { cancelDrag() }
            }
        #else
            @GestureState private var dragging = false
            @State private var drag: Drag?

            // The engine can echo the preview back into value during the gesture.
            struct Drag {
                let original: Int
                let current: Int
            }

            @Environment(\.colorSchemeContrast) private var contrast

            private static let radius: CGFloat = 7

            private func center(_ number: Int, width: CGFloat) -> CGFloat {
                let fraction = CGFloat(number - range.lowerBound) / CGFloat(range.upperBound - range.lowerBound)
                return Self.radius + fraction * (width - 2 * Self.radius)
            }

            func measure(start: CGFloat, x: CGFloat, width: CGFloat, original: Int? = nil) -> Int {
                // Grabbing the edge of the thumb should not shift the current value.
                let offset = start - center(original ?? value, width: width)
                let position = abs(offset) <= Self.radius ? x - offset : x
                let fraction = (position - Self.radius) / max(1, width - 2 * Self.radius)
                let span = CGFloat(range.upperBound - range.lowerBound)
                return range.lowerBound + Int((min(1, max(0, fraction)) * span).rounded())
            }

            var body: some View {
                let current = drag?.current ?? value
                VStack(spacing: 5) {
                    HStack {
                        Text(label)
                        Spacer()
                        Text("\(current)\(unit)").monospacedDigit().foregroundStyle(.secondary)
                    }.font(.system(size: 12, weight: .medium)).accessibilityHidden(true)
                    GeometryReader { area in
                        let width = area.size.width
                        let x = center(current, width: width)
                        let increased = contrast == .increased
                        ZStack(alignment: .leading) {
                            Capsule().fill(.primary.opacity(increased ? 0.32 : 0.16)).frame(height: 4)
                            Capsule().fill(.primary.opacity(increased ? 1 : 0.82)).frame(width: x, height: 4)
                            Circle().fill(.white)
                                .overlay(Circle().strokeBorder(.black.opacity(increased ? 0.75 : 0.2), lineWidth: 0.75))
                                .shadow(color: .black.opacity(0.24), radius: 1.5, y: 1)
                                .frame(width: Self.radius * 2, height: Self.radius * 2)
                                .modifier(FolioSliderThumbFocus())
                                .offset(x: x - Self.radius)
                        }
                        .frame(height: 26).contentShape(Rectangle())
                        .gesture(slide(width: width))
                        .onChange(of: dragging) { if !dragging { cancelDrag() } }
                        .onDisappear { cancelDrag() }
                    }
                    .frame(height: 26).environment(\.layoutDirection, .leftToRight)
                    .focusable().focusEffectDisabled().onMoveCommand { direction in
                        switch direction {
                        case .right, .up: set(value + 1)
                        case .left, .down: set(value - 1)
                        default: break
                        }
                    }
                    .accessibilityRepresentation {
                        Slider(
                            value: Binding(get: { Double(current) }, set: { set(Int($0.rounded())) }),
                            in: Double(range.lowerBound)...Double(range.upperBound), step: 1
                        ) { Text(label) }
                        .accessibilityValue("\(current)\(unit)")
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10).frame(width: 220)
            }

            private func slide(width: CGFloat) -> some Gesture {
                DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { event in
                        let original = drag?.original ?? value
                        let next = measure(
                            start: event.startLocation.x, x: event.location.x, width: width, original: original)
                        guard next != (drag?.current ?? original) else { return }
                        drag = Drag(original: original, current: next)
                        adjust(.preview(next))
                    }
                    .onEnded { event in
                        let original = drag?.original ?? value
                        let final = measure(
                            start: event.startLocation.x, x: event.location.x, width: width, original: original)
                        if final == original {
                            cancelDrag()
                        } else {
                            drag = nil
                            adjust(.commit(final))
                        }
                    }
            }

            private func cancelDrag() {
                guard drag != nil else { return }
                drag = nil
                adjust(.cancel)
            }

            private func set(_ number: Int) {
                if drag == nil, range.contains(number), number != value { adjust(.commit(number)) }
            }
        #endif
    }
#endif
