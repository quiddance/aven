import AvenCore
import AvenKit
import SwiftUI

struct IconSettings: View {
    @ObservedObject var store: AvenStore
    @State private var editing = false
    @State private var draft = AppIconDesign(.ivory)
    @State private var message: String?

    private var preset: AppIconPreset { AppIconPreset(rawValue: store.preferences.icon) ?? .ivory }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                IconPickerContent(
                    preset: preset, saved: store.preferences.savedIcon, active: store.preferences.customIcon,
                    editing: $editing, draft: $draft
                ) { choice, design in
                    save(choice, design: design)
                }
                if let message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                if editing {
                    HStack {
                        Button("Cancel") {
                            editing = false; message = nil
                        }
                        .keyboardShortcut(.cancelAction)
                        Button("Save Icon") { save(preset, design: draft) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .settingsPaneInsets()
        }
    }

    private func save(_ choice: AppIconPreset, design: AppIconDesign?) {
        do {
            let image: NSImage
            if let design {
                let data = try AppIconArtwork(design: design).png()
                guard let custom = NSImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
                try store.saveAppIcon(choice, custom: (design, data))
                image = custom
            } else {
                guard let original = DockIconChoice.image(choice) else {
                    message = "This icon is missing from the application."
                    return
                }
                try store.saveAppIcon(choice)
                image = original
            }
            editing = false
            message =
                DockIconChoice.apply(design == nil ? choice : nil, image: image)
                ? nil : "Aven couldn’t save the Dock icon for when the browser is closed."
        } catch {
            message = "Aven couldn’t save the icon. \(error.localizedDescription)"
        }
    }
}

private struct IconPickerContent: View {
    let preset: AppIconPreset
    let saved: AppIconDesign?
    let active: AppIconDesign?
    @Binding var editing: Bool
    @Binding var draft: AppIconDesign
    let choose: (AppIconPreset, AppIconDesign?) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Group {
                if let design = editing ? draft : active {
                    AppIconArtwork(design: design)
                } else {
                    original(preset)
                }
            }
            .frame(width: !editing ? 232 : 154, height: !editing ? 232 : 154)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(editing ? "Icon preview" : active == nil ? preset.rawValue.capitalized : "Custom icon")

            HStack(spacing: 10) {
                ForEach(AppIconPreset.allCases, id: \.self) { item in
                    let selected = !editing && active == nil && preset == item
                    option(item.rawValue.capitalized, selected: selected) {
                        original(item)
                    } action: {
                        choose(item, nil)
                    }
                }
                if let saved {
                    option("Saved", selected: !editing && active != nil) {
                        AppIconArtwork(design: saved)
                    } action: {
                        choose(preset, saved)
                    }
                }
                option("Customize", selected: editing) {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .overlay { Image(avenSymbol: "slider.horizontal.3", size: 21) }.padding(6)
                } action: {
                    if !editing {
                        draft = active ?? AppIconDesign(preset)
                        editing = true
                    }
                }
            }
            if editing {
                IconEditor(design: $draft)
            }
        }
    }

    @ViewBuilder private func original(_ item: AppIconPreset) -> some View {
        if let image = DockIconChoice.image(item) {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            AppIconArtwork(design: AppIconDesign(item))
        }
    }

    private func option(
        _ name: String, selected: Bool, @ViewBuilder icon: () -> some View,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon().frame(width: 54, height: 54).accessibilityHidden(true)
                Text(name).font(.system(size: 11, weight: selected ? .semibold : .regular))
            }
            .frame(width: 80, height: 82)
            .background(.primary.opacity(selected ? 0.07 : 0), in: .rect(cornerRadius: 12))
            .overlay { selection(selected) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private func selection(_ selected: Bool) -> some View {
    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0)
        .opacity(selected ? 1 : 0).allowsHitTesting(false)
}

private struct IconEditor: View {
    @Binding var design: AppIconDesign
    @State private var target = AppIconDesign.Target.background
    @State private var tintWheel: SpaceGradient?
    @State private var tileWheel: SpaceGradient?
    @State private var hex: String?
    @FocusState private var typing: Bool
    private var invalidHex: Bool { hex.map { AppIconDesign.parseHex($0) == nil } ?? false }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 9) {
                group("A style") {
                    ForEach(AppIconDesign.Style.allCases, id: \.self) { style in
                        styleButton(style)
                    }
                }
                group("Tint") {
                    ForEach(AppIconPreset.allCases, id: \.self) { item in
                        tintButton(
                            item.rawValue.capitalized + " ribbon", color: item.ink, palette: item,
                            selected: design.tint == nil && item == design.ribbon
                        ) {
                            design.ribbon = item
                            design.tint = nil
                        }
                    }
                    ForEach([UInt32(0), 0xFFFFFF], id: \.self) { ink in
                        tintButton(ink == 0 ? "Black" : "White", color: ink, selected: design.tint == ink) {
                            design.tint = ink
                        }
                    }
                    if let tint = design.tint, tint != 0 && tint != 0xFFFFFF {
                        tintButton("Custom tint", color: tint, selected: true) { typing = true }
                    }
                }
                group("Background") {
                    ForEach(AppIconPreset.allCases, id: \.self) { item in
                        let selected = design.background == .preset(item)
                        Button {
                            hex = nil
                            target = .background
                            tileWheel = nil
                            design.setBackground(.preset(item))
                        } label: {
                            AppIconArtwork(design: AppIconDesign(item), showRibbon: false)
                                .frame(width: 37, height: 37).overlay { selection(selected) }
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityLabel(item.rawValue.capitalized + " background").help(item.rawValue.capitalized)
                    }
                    Button {
                        target = .background
                        typing = true
                    } label: {
                        Image(avenSymbol: "paintpalette", size: 19)
                            .frame(width: 37, height: 37).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Custom background color").help("Enter a hex color")
                }
                Picker("Background colors", selection: Binding(get: { background.count }, set: setCount)) {
                    Text("Solid").tag(1)
                    Text("2 points").tag(2)
                    Text("3 points").tag(3)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 240)
            }
            Divider().frame(height: 205)
            VStack(spacing: 4) {
                Picker("Edit color", selection: $target) {
                    Text("A tint").tag(AppIconDesign.Target.tint)
                    Text("Background").tag(AppIconDesign.Target.background)
                }.labelsHidden().pickerStyle(.segmented)
                GradientWheel(
                    gradient: palette.wheel, active: palette.count > 1,
                    solidColor: Color(iconRGB: rgb), size: 154
                ) { index, hue, saturation in
                    var next = palette
                    if next.wheel.moveColor(at: index, to: hue, saturation: saturation) { update(next) }
                }
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Circle().fill(Color(iconRGB: rgb)).frame(width: 14, height: 14)
                            .overlay { Circle().stroke(.primary.opacity(0.15)) }
                        TextField("Hex", text: Binding(get: { hex ?? String(format: "#%06X", rgb) }, set: enterHex))
                            .font(.system(size: 11, design: .monospaced))
                            .textFieldStyle(.plain).frame(width: 56).focused($typing)
                            .accessibilityLabel(target == .tint ? "Tint hex color" : "Primary background hex color")
                            .accessibilityHint(
                                invalidHex ? "Invalid hex. Keeping the previous color." : "Enter six hex digits."
                            )
                            .onSubmit { typing = false }
                    }
                    .padding(5).background(.primary.opacity(0.05), in: .rect(cornerRadius: 6))
                    .overlay {
                        if invalidHex {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(.red)
                        }
                    }.help("Enter six hex digits")
                    Image(avenSymbol: "sun.max.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                    Slider(
                        value: Binding(
                            get: { palette.brightness },
                            set: { value in
                                var next = palette
                                next.brightness = value
                                update(next)
                            }), in: 0...1
                    ).accessibilityLabel("Brightness")
                }
                if invalidHex {
                    Text("Use six hex digits. Previous color kept.").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(width: 212)
        }
        .onChange(of: typing) { _, focused in if !focused { hex = nil } }
        .onChange(of: target) { _, _ in hex = nil }
        .onChange(of: design.ink) { _, _ in
            if target == .background { tintWheel = nil }
        }
        .padding(.horizontal, 22).padding(.vertical, 12).settingsSurface()
    }

    private func group(_ name: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 6) { content() }
        }
    }

    private func styleButton(_ style: AppIconDesign.Style) -> some View {
        let selected = style == design.style
        var sample = AppIconDesign(.midnight)
        sample.style = style
        if style != .fold { sample.tint = 0xFFFFFF }
        return Button {
            design.style = style
        } label: {
            VStack(spacing: 1) {
                AppIconArtwork(design: sample).frame(width: 30, height: 30)
                Text(style.rawValue.capitalized).font(.caption).lineLimit(1).fixedSize()
            }.frame(width: 76, height: 56).overlay { selection(selected) }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tintButton(
        _ label: String, color: UInt32, palette: AppIconPreset? = nil, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button {
            hex = nil
            target = .tint
            tintWheel = nil
            action()
        } label: {
            Circle().fill(palette.map { AppIconArtwork.swatch($0) } ?? AnyShapeStyle(Color(iconRGB: color)))
                .overlay { Circle().strokeBorder(.primary.opacity(0.15)) }
                .padding(4).frame(width: 28, height: 28)
                .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2).opacity(selected ? 1 : 0) }
        }.buttonStyle(.plain).accessibilityLabel(label).help(label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rgb: UInt32 { target == .tint ? design.ink : design.background.colors[0] }
    private var background: AppIconDesign.Palette { .init(design.background, previous: tileWheel) }
    private var palette: AppIconDesign.Palette {
        target == .tint ? .init(rgb: design.ink, previous: tintWheel) : background
    }

    private func enterHex(_ text: String) {
        hex = text
        guard let value = AppIconDesign.parseHex(text) else { return }
        var next = AppIconDesign.Palette(rgb: value, previous: value == 0 ? nil : palette.wheel)
        if palette.count > 1 {
            next.count = palette.count
            next.wheel.hasThirdColor = palette.wheel.hasThirdColor
        }
        if target == .tint { tintWheel = next.wheel } else { tileWheel = next.wheel }
        design.apply(next, to: target)
    }

    private func setCount(_ next: Int) {
        hex = nil
        target = .background
        var colors = background
        colors.setCount(next)
        tileWheel = colors.wheel
        design.apply(colors, to: .background)
    }

    private func update(_ next: AppIconDesign.Palette) {
        hex = nil
        if target == .tint { tintWheel = next.wheel } else { tileWheel = next.wheel }
        design.apply(next, to: target)
    }
}
