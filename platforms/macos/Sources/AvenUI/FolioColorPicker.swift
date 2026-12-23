#if AVEN_FOLIO
    import CAvenFolio
    import SwiftUI
    #if AVEN_FOLIO_EIDOS
        import EidosHost
    #endif

    enum FolioColorChannel: String {
        case text = "Text"
        case stroke = "Stroke"
        case border = "Border"
        case fill = "Fill"

        func paint(in style: FolioStyle) -> FolioPaint {
            if self == .text { return FolioPaint(rgb: style.textColor ?? style.color, opacity: 100) }
            return FolioPaint(
                rgb: self == .fill ? style.fill : style.color,
                opacity: self == .fill ? style.fillOpacity : style.opacity)
        }

        func applying(_ paint: FolioPaint, to style: FolioStyle) -> FolioStyle {
            var result = style
            if self == .fill {
                result.fill = paint.rgb
                result.fillOpacity = paint.opacity
            } else if self == .text, style.textColor != nil {
                result.textColor = paint.rgb
            } else {
                result.color = paint.rgb
                if self != .text { result.opacity = paint.opacity }
            }
            return result
        }
    }

    struct FolioPaint: Equatable {
        var rgb: Int
        var opacity: Int
        var hex: String { String(format: "%06X", rgb) }
        var color: Color { Color(nsColor: NSColor(folioRGB: rgb)) }

        #if !AVEN_FOLIO_EIDOS
            static func parseHex(_ input: String) -> Int? {
                var digits = input.trimmingCharacters(in: .whitespacesAndNewlines)
                if digits.hasPrefix("#") { digits.removeFirst() }
                guard digits.count == 3 || digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
                if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
                return Int(digits, radix: 16)
            }
        #endif
    }

    #if !AVEN_FOLIO_EIDOS
        /// Preserve the hue on the gray axis, where recovering it from RGB is impossible.
        struct FolioColorDraft {
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            var brightness: CGFloat = 0
            var opacity: Int

            init(_ paint: FolioPaint) {
                opacity = paint.opacity
                select(paint.rgb)
            }

            mutating func select(_ rgb: Int) {
                var h: CGFloat = 0
                NSColor(folioRGB: rgb).getHue(&h, saturation: &saturation, brightness: &brightness, alpha: nil)
                if saturation > 0 { hue = h }
            }

            var paint: FolioPaint {
                let sector = hue * 6
                func channel(_ offset: CGFloat) -> Int {
                    let k = (offset + sector).truncatingRemainder(dividingBy: 6)
                    let scale = 1 - saturation * max(0, min(1, k, 4 - k))
                    return Int((brightness * scale * 255).rounded())
                }
                return FolioPaint(rgb: channel(5) << 16 | channel(3) << 8 | channel(1), opacity: opacity)
            }
        }

    #endif

    @MainActor
    enum FolioRecentColors {
        static let key = "FolioRecentColors"
        static func read(_ defaults: UserDefaults = .standard) -> [Int] {
            Array(((defaults.array(forKey: key) as? [Int]) ?? []).filter { (0...0xffffff).contains($0) }.prefix(8))
        }
        static func record(_ rgb: Int, in defaults: UserDefaults = .standard) {
            defaults.set(Array(([rgb] + read(defaults).filter { $0 != rgb }).prefix(8)), forKey: key)
        }
    }

    struct FolioColorButton: View {
        @ObservedObject var session: FolioSession
        let target: FolioStyleTarget
        let style: FolioStyle
        let channel: FolioColorChannel
        @State private var open = false
        @State private var preview: FolioPaint?

        var body: some View {
            let paint = preview ?? channel.paint(in: style)
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 5) {
                    FolioSample(paint: paint).frame(width: 18, height: 18)
                    Text(channel.rawValue)
                    Image(avenSymbol: "chevron.down", size: 10).foregroundStyle(.secondary)
                }.padding(.horizontal, 4).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).folioTooltip(channel.rawValue + " color").accessibilityLabel(
                channel.rawValue + " color"
            )
            .accessibilityValue("#\(paint.hex), \(paint.opacity)%")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                FolioColorPicker(channel: channel, initial: channel.paint(in: style)) { next in
                    preview = next
                    session.applyStyle(
                        channel.applying(next, to: style), for: target, preview: true,
                        field: channel == .text ? .color : nil)
                } complete: { choice in
                    preview = nil
                    if let choice, session.styleTarget == target {
                        session.applyStyle(
                            channel.applying(choice, to: style), for: target, field: channel == .text ? .color : nil)
                        FolioRecentColors.record(choice.rgb)
                    } else if let id = target.id, session.status.selection == id {
                        session.send(FolioPreviewStyle, at: CGPoint(x: 0, y: CGFloat(id)))
                    }
                    open = false
                }
            }
        }
    }

    private struct FolioCheckerboard: View {
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                var squares = Path()
                for row in 0...Int(size.height / 5) {
                    for col in 0...Int(size.width / 5) where (row + col).isMultiple(of: 2) {
                        squares.addRect(CGRect(x: col * 5, y: row * 5, width: 5, height: 5))
                    }
                }
                context.fill(squares, with: .color(Color(white: 0.75)))
            }
        }
    }

    struct FolioSample: View {
        let paint: FolioPaint
        var body: some View {
            ZStack {
                if paint.opacity < 100 { FolioCheckerboard() }
                paint.color.opacity(Double(paint.opacity) / 100)
            }.clipShape(Circle()).overlay(Circle().strokeBorder(.primary.opacity(0.16)))
        }
    }

    #if AVEN_FOLIO_EIDOS
        struct FolioColorPicker: View {
            let channel: FolioColorChannel
            let preview: (FolioPaint) -> Void
            let complete: (FolioPaint?) -> Void
            @State private var original: FolioPaint
            @Environment(\.colorScheme) private var appearance
            @State private var pending: FolioPaint?
            @State private var recent: [Int]
            @State private var finished = false
            @State private var sampler: NSColorSampler?

            init(
                channel: FolioColorChannel, initial: FolioPaint, recent: [Int]? = nil,
                preview: @escaping (FolioPaint) -> Void,
                complete: @escaping (FolioPaint?) -> Void
            ) {
                self.channel = channel
                self.preview = preview
                self.complete = complete
                _original = State(initialValue: initial)
                _recent = State(initialValue: recent ?? FolioRecentColors.read())
            }

            private var snapshot: Data {
                let channelID: UInt8 =
                    switch channel {
                    case .text: 0
                    case .stroke: 1
                    case .border: 2
                    case .fill: 3
                    }
                func rgb(_ color: Int) -> [UInt8] {
                    [16, 8, 0].map { UInt8(truncatingIfNeeded: color >> $0) }
                }
                var bytes = Data([appearance == .dark ? 1 : 0, channelID])
                bytes.append(contentsOf: rgb(original.rgb))
                bytes.append(UInt8(original.opacity))
                for color in recent.prefix(8) { bytes.append(contentsOf: rgb(color)) }
                return bytes
            }

            var body: some View {
                EidosFolioSurface(
                    create: { aven_folio_color_create() }, snapshot: snapshot, onIntent: receive,
                    configure: { $0.registerColorGradient() }
                )
                .frame(width: 268, height: 345 + (channel == .text ? 0 : 28) + (recent.isEmpty ? 0 : 62))
                .onExitCommand { finish(nil) }
                .onDisappear { finish(pending) }
            }

            private func finish(_ choice: FolioPaint?) {
                guard !finished else { return }
                finished = true
                complete(choice == original ? nil : choice)
            }

            private func receive(_ bytes: Data) {
                guard !finished, bytes.count == 5, bytes[4] <= 100 else { return }
                let rgb = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
                let paint = FolioPaint(rgb: rgb, opacity: Int(bytes[4]))
                switch bytes[0] {
                case 0:
                    pending = paint
                    preview(paint)
                case 1:
                    pending = nil
                case 2:
                    finish(paint)
                case 3:
                    finished = true
                    let picker = NSColorSampler()
                    sampler = picker
                    picker.show { color in
                        sampler = nil
                        guard let rgb = color?.folioRGB else { complete(nil); return }
                        let sampled = FolioPaint(rgb: rgb, opacity: paint.opacity)
                        complete(sampled == original ? nil : sampled)
                    }
                default: break
                }
            }
        }
    #else
        struct FolioColorPicker: View {
            let channel: FolioColorChannel
            let preview: (FolioPaint) -> Void
            let complete: (FolioPaint?) -> Void
            @State private var original: FolioPaint
            @State private var draft: FolioColorDraft
            @State private var hex: String
            @State private var percent: String
            @State private var finished = false
            @State private var sampler: NSColorSampler?
            @State private var hovered: Int?
            private let recent: [Int]
            @FocusState private var field: Field?
            private enum Field { case hex, opacity }
            private static let colors = [
                0x000000, 0x253149, 0xd24f53, 0xe68627, 0xf4c343, 0x188268, 0x226acf, 0x865aca,
                0xffffff, 0xd7dbe3, 0xf6b7be, 0xffd5c1, 0xffe597, 0xbfebd9, 0xcde2ff, 0xe3d2ff,
            ]

            init(
                channel: FolioColorChannel, initial: FolioPaint, recent: [Int]? = nil,
                preview: @escaping (FolioPaint) -> Void,
                complete: @escaping (FolioPaint?) -> Void
            ) {
                self.recent = recent ?? FolioRecentColors.read()
                self.channel = channel
                self.preview = preview
                self.complete = complete
                _original = State(initialValue: initial)
                _draft = State(initialValue: FolioColorDraft(initial))
                _hex = State(initialValue: initial.hex)
                _percent = State(initialValue: String(initial.opacity))
            }

            var body: some View {
                VStack(spacing: 12) {
                    header
                    FolioColorSurface(draft: $draft, opacity: channel != .text) { syncFields() }
                    inputs
                    Divider()
                    swatches
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Recent").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(
                                .leading, 4)
                            HStack(spacing: 0) {
                                ForEach(recent, id: \.self) { rgb in swatchButton(rgb) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(14).frame(width: 268)
                .onChange(of: draft.paint) { if !finished { preview(draft.paint) } }
                .onExitCommand { finish(cancel: true) }
                .onDisappear { if !finished { finish(cancel: false) } }
            }

            private var header: some View {
                HStack(spacing: 9) {
                    Button {
                        draft = FolioColorDraft(original)
                        syncFields()
                    } label: {
                        ZStack {
                            FolioSample(paint: original)
                            FolioSample(paint: draft.paint).mask(Rectangle().offset(x: 12))
                        }.frame(width: 24, height: 24)
                    }.buttonStyle(.plain).help("Restore original color").accessibilityLabel("Restore original color")
                    Text(channel.rawValue + " color").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        finished = true
                        let picker = NSColorSampler()
                        sampler = picker
                        let pending = draft.paint
                        picker.show { color in
                            sampler = nil
                            guard let rgb = color?.folioRGB else { complete(nil); return }
                            let sampled = FolioPaint(rgb: rgb, opacity: pending.opacity)
                            complete(sampled == original ? nil : sampled)
                        }
                    } label: {
                        Canvas { context, _ in
                            var tube = Path()
                            tube.move(to: CGPoint(x: 4, y: 18))
                            tube.addLine(to: CGPoint(x: 5, y: 14))
                            tube.addLine(to: CGPoint(x: 12, y: 7))
                            tube.addLine(to: CGPoint(x: 15, y: 10))
                            tube.addLine(to: CGPoint(x: 8, y: 17))
                            tube.closeSubpath()
                            tube.move(to: CGPoint(x: 10, y: 5))
                            tube.addLine(to: CGPoint(x: 17, y: 12))
                            context.stroke(
                                tube, with: .foreground,
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                            var bulb = Path()
                            bulb.move(to: CGPoint(x: 14, y: 8))
                            bulb.addLine(to: CGPoint(x: 17, y: 5))
                            context.stroke(bulb, with: .foreground, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        }.frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Pick color from screen").help("Pick color from screen")
                    Button {
                        finish(cancel: false)
                    } label: {
                        Text("Done").font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(.primary.opacity(0.09), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(!valid)
                }
            }

            private var valid: Bool {
                FolioPaint.parseHex(hex) != nil && Self.parseOpacity(percent) != nil
            }

            static func parseOpacity(_ text: String) -> Int? {
                guard text.allSatisfy(\.isNumber), let number = Int(text), (0...100).contains(number) else {
                    return nil
                }
                return number
            }

            private func syncFields() {
                hex = draft.paint.hex
                percent = String(draft.opacity)
            }

            private func finish(cancel: Bool) {
                guard !finished else { return }
                finished = true
                complete(cancel || !valid || original == draft.paint ? nil : draft.paint)
            }

            private var inputs: some View {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Text("#").foregroundStyle(.secondary)
                        TextField(
                            "Hex",
                            text: Binding(
                                get: { hex },
                                set: { new in
                                    let input = new.trimmingCharacters(in: .whitespacesAndNewlines)
                                    hex =
                                        input.hasPrefix("#") && !input.hasPrefix("##")
                                        ? String(input.dropFirst()) : input
                                    if let rgb = FolioPaint.parseHex(input) { draft.select(rgb) }
                                })
                        ).focused($field, equals: .hex).accessibilityLabel("Hex color")
                            .help("Enter three or six hex digits, such as 88C or 789ABC")
                    }.modifier(FolioValueField(focused: field == .hex, valid: FolioPaint.parseHex(hex) != nil))
                    if channel != .text {
                        HStack(spacing: 4) {
                            TextField(
                                "100",
                                text: Binding(
                                    get: { percent },
                                    set: { new in
                                        percent = new
                                        if let alpha = Self.parseOpacity(new) { draft.opacity = alpha }
                                    })
                            ).multilineTextAlignment(.trailing).focused($field, equals: .opacity)
                                .accessibilityLabel("Opacity percent").help("Enter a whole number from 0 to 100")
                            Text("%").foregroundStyle(.secondary)
                        }.modifier(
                            FolioValueField(focused: field == .opacity, valid: Self.parseOpacity(percent) != nil)
                        )
                        .frame(width: 76)
                    }
                }.onSubmit { if valid { finish(cancel: false) } }
            }

            private var swatches: some View {
                VStack(spacing: 8) {
                    ForEach(0..<2) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<8) { column in
                                swatchButton(Self.colors[8 * row + column])
                            }
                        }
                    }
                }
            }

            private func swatchButton(_ rgb: Int) -> some View {
                let active = draft.paint.rgb == rgb
                let swatch = FolioPaint(rgb: rgb, opacity: 100)
                return Button {
                    draft.select(rgb)
                    syncFields()
                } label: {
                    FolioSample(paint: swatch).frame(width: 22, height: 22)
                        .overlay(
                            Circle().stroke(
                                .primary.opacity(active ? 0.9 : 0.4),
                                lineWidth: active ? 1.5 : 1
                            ).padding(-2.5)
                                .opacity(active || hovered == rgb ? 1 : 0)
                        )
                        .frame(width: 30, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .onHover { over in
                        if over { hovered = rgb } else if hovered == rgb { hovered = nil }
                    }
                    .accessibilityLabel("#" + swatch.hex).accessibilityAddTraits(active ? .isSelected : [])
            }
        }

        private struct FolioValueField: ViewModifier {
            let focused: Bool
            let valid: Bool
            func body(content: Content) -> some View {
                let shape = RoundedRectangle(cornerRadius: 7)
                content.font(.system(size: 12, weight: .medium, design: .monospaced)).textFieldStyle(.plain)
                    .padding(.horizontal, 10).frame(height: 30).background(.primary.opacity(0.06), in: shape)
                    .overlay(shape.strokeBorder(valid ? Color.primary.opacity(focused ? 0.4 : 0.08) : .red))
            }
        }

        private struct FolioColorSurface: View {
            @Binding var draft: FolioColorDraft
            let opacity: Bool
            let changed: () -> Void
            private static let spectrum: [Color] = [.red, .yellow, .green, .cyan, .blue, .magenta, .red].map {
                Color(nsColor: $0)
            }

            var body: some View {
                VStack(spacing: 10) {
                    GeometryReader { area in
                        let hue = Color(hue: draft.hue, saturation: 1, brightness: 1)
                        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                        ZStack {
                            LinearGradient(colors: [.white, hue], startPoint: .leading, endPoint: .trailing)
                            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                        }
                        .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.12)))
                        .overlay {
                            thumb(draft.paint.color).position(
                                x: area.size.width * draft.saturation,
                                y: area.size.height * (1 - draft.brightness))
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0).onChanged { drag in
                                draft.saturation = unit(drag.location.x, area.size.width)
                                draft.brightness = 1 - unit(drag.location.y, area.size.height)
                                changed()
                            })
                    }.frame(height: 132)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Saturation and brightness")
                        .accessibilityValue("\(Int(draft.saturation * 100))%, \(Int(draft.brightness * 100))%")
                        .focusable().focusEffectDisabled().onMoveCommand { direction in
                            switch direction {
                            case .left: draft.saturation = max(0, draft.saturation - 0.01)
                            case .right: draft.saturation = min(1, draft.saturation + 0.01)
                            case .up: draft.brightness = min(1, draft.brightness + 0.01)
                            case .down: draft.brightness = max(0, draft.brightness - 0.01)
                            default: return
                            }
                            changed()
                        }
                    rail(
                        "Hue", value: draft.hue, steps: 360, colors: Self.spectrum,
                        tint: Color(hue: draft.hue, saturation: 1, brightness: 1)
                    ) {
                        draft.hue = $0
                    }
                    if opacity {
                        let color = draft.paint.color
                        rail(
                            "Opacity", value: CGFloat(draft.opacity) / 100, steps: 100,
                            colors: [color.opacity(0), color], tint: color, checker: true
                        ) {
                            draft.opacity = Int(($0 * 100).rounded())
                        }
                    }
                }.environment(\.layoutDirection, .leftToRight)
            }

            private func unit(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
                min(1, max(0, value / max(1, length)))
            }

            private func thumb(_ color: Color) -> some View {
                Circle().fill(color).frame(width: 15, height: 15)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                    .overlay(Circle().stroke(.black.opacity(0.24), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .modifier(FolioSliderThumbFocus())
                    .allowsHitTesting(false)
            }

            private func rail(
                _ label: String, value: CGFloat, steps: CGFloat, colors: [Color], tint: Color,
                checker: Bool = false, set: @escaping (CGFloat) -> Void
            ) -> some View {
                GeometryReader { area in
                    ZStack {
                        if checker { FolioCheckerboard() }
                        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                    }.frame(height: 10).clipShape(Capsule()).overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
                        .frame(height: 18).overlay {
                            thumb(tint).position(x: 5 + value * (area.size.width - 10), y: 9)
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0).onChanged { drag in
                                set(unit(drag.location.x - 5, area.size.width - 10))
                                changed()
                            })
                }.frame(height: 18)
                    .accessibilityElement(children: .ignore).accessibilityLabel(label)
                    .accessibilityValue("\(Int((value * steps).rounded()))" + (checker ? "%" : "°"))
                    .accessibilityAdjustableAction { direction in
                        set(min(1, max(0, value + (direction == .increment ? 1 : -1) / steps)))
                        changed()
                    }
                    .focusable().focusEffectDisabled().onMoveCommand { direction in
                        let increase = direction == .right || direction == .up
                        set(min(1, max(0, value + (increase ? 1 : -1) / steps)))
                        changed()
                    }
            }
        }
    #endif
#endif
