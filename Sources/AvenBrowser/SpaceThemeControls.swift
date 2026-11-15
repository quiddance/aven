import AvenCore
import SwiftUI

package struct SpaceThemeControls<Preview: View>: View {
    @Binding var theme: SpaceTheme
    @Binding var tint: String?
    let defaultOpacity: Double
    let defaultGrain: Double
    let preview: Preview
    #if os(macOS)
        private let touchSize: CGFloat = 0
    #else
        private let touchSize: CGFloat = 44
        @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    package init(
        theme: Binding<SpaceTheme>, tint: Binding<String?>, defaultOpacity: Double, defaultGrain: Double,
        @ViewBuilder preview: () -> Preview
    ) {
        _theme = theme
        _tint = tint
        self.defaultOpacity = defaultOpacity
        self.defaultGrain = defaultGrain
        self.preview = preview()
    }
    @State private var lastGradient = SpaceGradient()
    @Environment(\.colorScheme) private var colorScheme

    private let presets = [
        (hex: "#777777", name: "Gray"), (hex: "#6276B8", name: "Blue"),
        (hex: "#8970AD", name: "Lavender"), (hex: "#577C9E", name: "Steel Blue"),
        (hex: "#678C78", name: "Sage"), (hex: "#B17388", name: "Rose"),
        (hex: "#AF906B", name: "Sand"), (hex: "#A36E58", name: "Clay"),
        (hex: "#B85D64", name: "Ruby"), (hex: "#C99151", name: "Amber"),
        (hex: "#75A1A0", name: "Teal"), (hex: "#687A54", name: "Olive"),
    ]
    private let gradients = [
        (name: "Dawn", value: SpaceGradient(hue: 0.04)),
        (name: "Coast", value: SpaceGradient(hue: 0.54)),
        (name: "Dusk", value: SpaceGradient(hue: 0.74)),
        (name: "Forest", value: SpaceGradient(hue: 0.30)),
        (name: "Aurora", value: SpaceGradient(hue: 0.45, hasThirdColor: true)),
        (name: "Prism", value: SpaceGradient(hue: 0.62, hasThirdColor: true)),
        (name: "Orchard", value: SpaceGradient(hue: 0.18, hasThirdColor: true)),
        (name: "Ember", value: SpaceGradient(hue: 0.98, hasThirdColor: true)),
    ]

    private var solidColor: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) { Color(spaceHex: tint).spaceHSB }
    private var colorCount: Int { theme.gradient.map { $0.hasThirdColor ? 3 : 2 } ?? 1 }
    private var gradient: SpaceGradient {
        if let gradient = theme.gradient { return gradient }
        var gradient = lastGradient
        gradient.hasThirdColor = false
        let hue = solidColor.saturation > 0 ? solidColor.hue : lastGradient.hue
        gradient.moveColor(at: 0, to: hue, saturation: solidColor.saturation)
        return gradient
    }
    private var opacity: Binding<Double> {
        Binding(get: { theme.opacity ?? defaultOpacity }, set: { theme.opacity = $0 })
    }
    private var grain: Binding<Double> {
        Binding(get: { theme.grain ?? defaultGrain }, set: { theme.grain = $0 })
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Appearance", selection: $theme.appearance) {
                Text("Auto").tag(SpaceTheme.Appearance.automatic)
                Text("Light").tag(SpaceTheme.Appearance.light)
                Text("Dark").tag(SpaceTheme.Appearance.dark)
            }
            .labelsHidden().pickerStyle(.segmented)

            #if os(macOS)
                wheelWithOverlayControls
            #else
                if typeSize.isAccessibilitySize {
                    wheel
                    HStack {
                        gradientButton
                        Spacer(minLength: 4)
                        colorCountButtons
                    }
                } else {
                    wheelWithOverlayControls
                }
            #endif

            VStack(alignment: .leading, spacing: 4) {
                Text("Solid Colors").font(.caption).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        preset("Default", hex: nil)
                        ForEach(presets, id: \.hex) { item in preset(item.name, hex: item.hex) }
                        ColorPicker(
                            "Custom Solid Color",
                            selection: Binding(get: { Color(spaceHex: tint) }, set: { selectTint($0.spaceHex) }),
                            supportsOpacity: false
                        ).labelsHidden()
                            #if os(macOS)
                                .controlSize(.mini).frame(width: 31)
                            #else
                                .frame(minWidth: 44, minHeight: 44)
                            #endif
                    }
                }.scrollIndicators(.hidden)
                Text("Gradients").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                #if os(macOS)
                    HStack(spacing: 5) {
                        ForEach(gradients, id: \.name) { item in gradientPreset(item.name, value: item.value) }
                    }
                #else
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            ForEach(gradients, id: \.name) { item in gradientPreset(item.name, value: item.value) }
                        }
                    }.scrollIndicators(.hidden)
                #endif
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Opacity")
                    Spacer()
                    percentage(opacity.wrappedValue)
                }
                #if os(macOS)
                    OpacitySlider(value: opacity)
                #else
                    Slider(value: opacity, in: 0...1).accessibilityLabel("Opacity")
                #endif
            }
            #if os(macOS)
                HStack(spacing: 10) {
                    Text("Grain")
                    Slider(value: grain, in: 0...1).accessibilityLabel("Grain")
                    percentage(grain.wrappedValue).frame(width: 35, alignment: .trailing)
                }
            #else
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Grain")
                            Spacer()
                            percentage(grain.wrappedValue)
                        }
                        Slider(value: grain, in: 0...1).accessibilityLabel("Grain")
                    }
                } else {
                    HStack(spacing: 10) {
                        Text("Grain")
                        Slider(value: grain, in: 0...1).accessibilityLabel("Grain")
                        percentage(1).hidden().overlay(alignment: .trailing) {
                            percentage(grain.wrappedValue)
                        }
                    }
                }
            #endif
        }
        #if os(macOS)
            .font(.system(size: 12, weight: .medium))
        #else
            .font(.body)
        #endif
    }

    private var wheel: some View {
        GeometryReader { geometry in
            GradientWheel(
                gradient: gradient, active: theme.gradient != nil, solidColor: Color(spaceHex: tint),
                size: geometry.size.width
            ) { index, hue, saturation in
                var next = gradient
                next.moveColor(at: index, to: hue, saturation: saturation)
                if theme.gradient != nil {
                    selectGradient(next)
                } else {
                    lastGradient = next
                    selectTint(
                        Color(
                            hue: next.hue, saturation: next.saturation, brightness: solidColor.brightness
                        )
                        .spaceHex)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .background { preview }
        .background(.primary.opacity(0.035), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.075)).allowsHitTesting(false)
        }
    }

    private var wheelWithOverlayControls: some View {
        wheel
            .overlay(alignment: .bottomLeading) { gradientButton.padding(6) }
            .overlay(alignment: .bottomTrailing) { colorCountButtons.padding(6) }
    }

    private var gradientButton: some View {
        Button {
            selectGradient(lastGradient)
        } label: {
            Text("Gradient").frame(minHeight: touchSize)
        }
        .buttonStyle(AvenButtonStyle())
        .background(.primary.opacity(theme.gradient == nil ? 0 : 0.09), in: .rect(cornerRadius: 8))
        .accessibilityAddTraits(theme.gradient == nil ? [] : .isSelected)
    }

    private var colorCountButtons: some View {
        HStack(spacing: 2) {
            colorCountButton("minus", label: "Remove Color", change: -1)
            colorCountButton("plus", label: "Add Color", change: 1)
        }
    }

    private func selectGradient(_ gradient: SpaceGradient) {
        lastGradient = gradient
        theme.gradient = gradient
        tint = nil
    }

    private func selectTint(_ hex: String?) {
        theme.gradient = nil
        tint = hex
    }

    private func colorCountButton(_ icon: String, label: String, change: Int) -> some View {
        let nextCount = colorCount + change
        let enabled = (1...3).contains(nextCount)
        return Button {
            if nextCount == 1 {
                selectTint(Color(hue: gradient.hue, saturation: gradient.saturation, brightness: 0.98).spaceHex)
            } else {
                selectGradient(gradient.settingColorCount(nextCount))
            }
        } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(max(26, touchSize))))
        .opacity(enabled ? 1 : 0.32)
        .disabled(!enabled)
        .accessibilityLabel(label).help(label)
    }

    private func preset(_ name: String, hex: String?) -> some View {
        let selected = theme.gradient == nil && tint?.uppercased() == hex
        return Button {
            selectTint(hex)
        } label: {
            ZStack {
                if let hex {
                    Circle().fill(Color(spaceHex: hex)).frame(width: 17, height: 17)
                } else {
                    Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
                }
                Circle().strokeBorder(.primary.opacity(selected ? 0.72 : 0)).frame(width: 24, height: 24)
            }
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(max(28, touchSize))))
        .accessibilityLabel(name).help(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func gradientPreset(_ name: String, value: SpaceGradient) -> some View {
        let count = value.hasThirdColor ? 3 : 2
        let colors = value.hues.map { Color.spaceHue($0, saturation: value.saturation, scheme: colorScheme) }
        let selected = theme.gradient == value
        return Button {
            selectGradient(value)
        } label: {
            LinearGradient(colors: Array(colors.prefix(2)), startPoint: .leading, endPoint: .trailing)
                .overlay {
                    if value.hasThirdColor {
                        LinearGradient(colors: [colors[2], colors[2].opacity(0)], startPoint: .bottom, endPoint: .top)
                    }
                }
                .frame(width: 28, height: 22).clipShape(.rect(cornerRadius: 6))
                .overlay {
                    HStack(spacing: 2) {
                        ForEach(0..<count, id: \.self) { _ in
                            Circle().fill(.white.opacity(0.9)).frame(width: 2, height: 2)
                        }
                    }.padding(3).background(.black.opacity(0.28), in: Capsule())
                }
                .padding(3)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(selected ? 0.7 : 0)) }
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(max(34, touchSize))))
        .accessibilityLabel("\(name), \(count)-color gradient").help("\(name) · \(count) colors")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func percentage(_ value: Double) -> some View {
        Text(value, format: .percent.precision(.fractionLength(0)))
            .monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
            #if os(iOS)
                .fixedSize()
            #endif
    }
}

private struct GradientWheel: View {
    let gradient: SpaceGradient
    let active: Bool
    let solidColor: Color
    let size: CGFloat
    let move: (Int, Double?, Double?) -> Void
    @State private var dragOrigin: CGPoint?
    private var radius: CGFloat { max(1, size / 2 - 19) }
    private var innerRadius: CGFloat { radius * 25 / 59 }
    private let colors = (0...12).map { Color(hue: Double($0) / 12, saturation: 0.8, brightness: 0.9) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle().strokeBorder(.primary.opacity(0.07), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                .frame(width: innerRadius * 2, height: innerRadius * 2).position(x: size / 2, y: size / 2)
            Circle().strokeBorder(
                AngularGradient(colors: colors, center: .center, angle: .degrees(-90)), lineWidth: 2
            )
            .frame(width: radius * 2 + 2, height: radius * 2 + 2)
            .opacity(active ? 0.62 : 0.38)
            .position(x: size / 2, y: size / 2)
            ForEach(Array((active ? gradient.hues : [gradient.hue]).enumerated()), id: \.offset) { index, hue in
                handle(index, hue: hue).position(point(for: hue, saturation: gradient.saturation))
            }
        }
        .frame(width: size, height: size)
        .coordinateSpace(name: "gradientWheel")
    }

    @ViewBuilder
    private func handle(_ index: Int, hue: Double) -> some View {
        let saturation = gradient.saturation
        let primary = index == 0
        let angle = "\(Int((hue * 360).rounded()) % 360) degrees"
        let dot = Circle().fill(active ? Color(hue: hue, saturation: saturation, brightness: 0.98) : solidColor)
            .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2) }
            .frame(width: primary ? 27 : 17, height: primary ? 27 : 17)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            .frame(width: 32, height: 32)
            .contentShape(Circle())
            .accessibilityLabel(["Primary Color", "Complementary Color", "Bottom Color"][index])
        if primary || gradient.hasThirdColor {
            dot.gesture(dragHandle(index, from: point(for: hue, saturation: saturation)))
                .help(
                    primary ? "Drag toward the center for stronger color." : "Drag around to adjust the color spacing."
                )
                .accessibilityValue(primary ? "\(angle), \(Int((saturation * 100).rounded()))% saturation" : angle)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(index, hue + 1 / 72, nil)
                    case .decrement: move(index, hue - 1 / 72, nil)
                    @unknown default: break
                    }
                }
                .accessibilityActions {
                    if primary {
                        Button("Increase Saturation") { move(index, nil, saturation + 0.05) }
                        Button("Decrease Saturation") { move(index, nil, saturation - 0.05) }
                    }
                }
        } else {
            dot.help("Stays opposite the primary color.").accessibilityValue(angle)
        }
    }

    private func dragHandle(_ index: Int, from position: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("gradientWheel"))
            .onChanged { drag in
                let origin = dragOrigin ?? position
                dragOrigin = origin
                let x = origin.x + drag.translation.width - size / 2
                let y = origin.y + drag.translation.height - size / 2
                let distance = hypot(x, y)
                let angle: Double? = distance < innerRadius ? nil : (atan2(y, x) + .pi / 2) / (.pi * 2)
                let saturation: Double? = index == 0 ? (radius - distance) / (radius - innerRadius) : nil
                move(index, angle, saturation)
            }
            .onEnded { _ in dragOrigin = nil }
    }

    private func point(for hue: Double, saturation: Double) -> CGPoint {
        let angle = hue * .pi * 2 - .pi / 2
        let distance = innerRadius + (1 - saturation) * (radius - innerRadius)
        return CGPoint(x: size / 2 + cos(angle) * distance, y: size / 2 + sin(angle) * distance)
    }
}

private struct OpacitySlider: View {
    @Binding var value: Double
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Slider(value: $value, in: 0...1)
                .opacity(0.02).focused($focused).accessibilityLabel("Opacity")
            GeometryReader { geometry in
                let width = max(0, geometry.size.width - 16)
                let center = geometry.size.height / 2
                let amplitude = 6 * value
                ZStack {
                    Color.clear
                    Path { path in
                        path.move(to: CGPoint(x: 8, y: center))
                        for index in 1...72 {
                            let fraction = Double(index) / 72
                            path.addLine(
                                to: CGPoint(x: 8 + width * fraction, y: center + sin(fraction * 10 * .pi) * amplitude))
                        }
                    }
                    .stroke(.primary.opacity(0.38), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    Capsule().fill(.primary).frame(width: 8, height: 18).position(x: 8 + width * value, y: center)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        guard width > 0 else { return }
                        value = min(max((drag.location.x - 8) / width, 0), 1)
                    })
            }
            .accessibilityHidden(true)
        }
        .frame(height: 23)
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.tint.opacity(focused ? 0.7 : 0))
                .allowsHitTesting(false)
        }
    }
}
