#if os(iOS)
    import AvenCore
    import GameController
    import SwiftUI

    struct TouchSpaceBackdrop: View {
        let theme: SpaceTheme
        let tint: String?
        let isPrivate: Bool
        let preview: Bool
        @Environment(\.colorScheme) private var systemScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            let scheme = isPrivate ? .dark : theme.appearance.colorScheme ?? systemScheme
            let opacity = reduceTransparency ? 1 : theme.opacity ?? Workspace.defaultBackgroundOpacity
            let strength = 0.30 + 0.70 * opacity
            let tintOpacity = 0.12 * strength / Workspace.defaultBackgroundOpacity
            let colors =
                theme.gradient.map { gradient in
                    gradient.hues.map {
                        Color.spaceHue($0, saturation: gradient.saturation, scheme: scheme).opacity(strength * 0.52)
                    }
                } ?? []
            ZStack {
                if isPrivate {
                    Color(red: 0.018, green: 0.024, blue: 0.033)
                } else {
                    (scheme == .dark ? Color(red: 0.025, green: 0.045, blue: 0.065) : .white)
                        .opacity(0.28 + 0.72 * opacity)
                    if colors.count >= 2 {
                        LinearGradient(
                            colors: Array(colors.prefix(2)),
                            startPoint: UnitPoint(x: 0, y: 0.60), endPoint: UnitPoint(x: 1, y: 0.40))
                        if colors.count == 3 {
                            LinearGradient(
                                colors: [colors[2], colors[2].opacity(0)],
                                startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.28))
                        }
                    } else if let tint {
                        Color(spaceHex: tint).opacity(tintOpacity)
                    }
                    if !reduceTransparency, let grain = theme.grain, grain > 0 {
                        GrainSurface().opacity(grain * 0.18)
                    }
                }
            }
            .animation(reduceMotion || preview ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.24), value: colors)
            .animation(reduceMotion || preview ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.24), value: theme)
            .animation(reduceMotion || preview ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.24), value: tint)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private struct GrainSurface: View {
        private static let tile: CGImage? = {
            var seed: UInt64 = 417
            let bytes = (0..<(128 * 128)).map { _ in
                seed = 2_862_933_555_777_941_757 &* seed &+ 3_037_000_493
                return UInt8(truncatingIfNeeded: seed >> 32)
            }
            guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(
                width: 128, height: 128, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 128,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }()

        var body: some View {
            if let tile = Self.tile {
                Image(decorative: tile, scale: 1).resizable(resizingMode: .tile).blendMode(.softLight)
            }
        }
    }

    struct TouchSpaceEditor: View {
        private enum Section: String, CaseIterable { case identity = "Identity", theme = "Theme" }

        @Binding var draft: SpaceEditorDraft
        let automaticScheme: ColorScheme?
        let defaultOpacity: Double
        let defaultGrain: Double
        let save: () -> Void
        let cancel: () -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.horizontalSizeClass) private var sizeClass
        @Environment(\.dynamicTypeSize) private var typeSize
        @State private var section: Section = .identity
        @FocusState private var nameFocused: Bool

        private var scrollBottomClearance: CGFloat {
            guard section == .theme else { return 0 }
            if #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad, sizeClass == .compact {
                // The window resize grip overlaps the lower trailing corner of a compact sheet.
                return 40
            }
            if #unavailable(iOS 18), UIDevice.current.userInterfaceIdiom == .phone, typeSize.isAccessibilitySize {
                return 16
            }
            return 0
        }

        private var emoji: Binding<String> {
            Binding(
                get: { draft.symbol.count == 1 ? draft.symbol : "" },
                set: { value in
                    if value.isEmpty {
                        if draft.symbol.count == 1 { draft.symbol = "circle.fill" }
                    } else if value.count == 1 {
                        draft.symbol = value
                    }
                })
        }

        var body: some View {
            let draftScheme = draft.theme.appearance.colorScheme ?? automaticScheme
            NavigationStack {
                VStack(spacing: 12) {
                    Picker(
                        "Section",
                        selection: $section.animation(
                            reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24))
                    ) {
                        ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).padding(.horizontal)
                    ScrollView {
                        switch section {
                        case .identity: identity
                        case .theme:
                            SpaceThemeControls(
                                theme: $draft.theme, tint: $draft.tint, defaultOpacity: defaultOpacity,
                                defaultGrain: defaultGrain
                            ) {
                                TouchSpaceBackdrop(
                                    theme: draft.theme, tint: draft.tint, isPrivate: false, preview: true
                                )
                                .clipShape(.rect(cornerRadius: 12))
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .accessibilityIdentifier("space-editor-content")
                    .padding(.horizontal)
                    .padding(.bottom, scrollBottomClearance)
                }
                .navigationTitle("Edit Space").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: cancel).tint(.primary)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save).tint(.primary)
                    }
                }
            }
            .task {
                if UIDevice.current.userInterfaceIdiom == .pad, GCKeyboard.coalesced != nil {
                    nameFocused = true
                }
            }
            .preferredColorScheme(draftScheme)
            .tint(
                .spaceAccent(
                    gradient: draft.theme.gradient, tint: draft.tint,
                    scheme: draftScheme ?? colorScheme))
        }

        private var identity: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    SpaceIcon(symbol: draft.symbol).font(.title)
                        .frame(width: 52, height: 52)
                        .background(.primary.opacity(0.10), in: .rect(cornerRadius: 12))
                    TextField("Name", text: $draft.name).font(.headline)
                        .textFieldStyle(.roundedBorder).accessibilityIdentifier("space-editor-name")
                        .focused($nameFocused)
                        .submitLabel(UIDevice.current.userInterfaceIdiom == .pad ? .done : .return)
                        .onSubmit {
                            if UIDevice.current.userInterfaceIdiom == .pad { save() }
                        }
                }
                Text("Icon").font(.headline).accessibilityAddTraits(.isHeader)
                SpaceIcons(selection: $draft.symbol)
                TextField("Custom Emoji", text: emoji)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
            }
        }
    }
#endif
