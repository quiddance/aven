import AvenBrowser
import AppKit
import AvenKit
import SwiftUI

struct SpaceEditor: View {
    private enum Section: String, CaseIterable { case identity = "Identity", theme = "Theme" }

    @Binding var draft: SpaceEditorDraft
    let defaultOpacity: Double
    let defaultGrain: Double
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var section = Section.identity

    private var emoji: Binding<String> {
        Binding(
            get: { draft.symbol.count == 1 ? draft.symbol : "" },
            set: { value in
                guard !value.isEmpty || draft.symbol.count == 1 else { return }
                draft.symbol = value.isEmpty ? "circle.fill" : value
            })
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SpaceIcon(symbol: draft.symbol).frame(width: 21, height: 22)
                    .foregroundStyle(.secondary)
                Text("Edit Space").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Picker(
                    "Section",
                    selection: $section.animation(
                        reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24))
                ) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 136)
            }
            ViewThatFits(in: .vertical) {
                sectionContent
                ScrollView {
                    sectionContent
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(14)
        .modifier(SpaceEditorSurface(dismiss: dismiss))
        .accessibilityAddTraits(.isModal)
        .onExitCommand(perform: dismiss)
    }

    @ViewBuilder private var sectionContent: some View {
        if section == .theme {
            SpaceThemeControls(
                theme: $draft.theme, tint: $draft.tint, defaultOpacity: defaultOpacity,
                defaultGrain: defaultGrain
            ) {
                BrowserBackground(
                    opacity: 1, themeColor: draft.tint, gradient: draft.theme.gradient, previewingTheme: true
                ).opacity(0.55).clipShape(.rect(cornerRadius: 12))
            }
        } else {
            identity
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                SpaceIcon(symbol: draft.symbol)
                    .font(.system(size: 24, weight: .medium))
                    .frame(width: 52, height: 52)
                    .background(.primary.opacity(0.10), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text("Name").font(.caption.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Name", text: $draft.name)
                        .textFieldStyle(.plain).font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 6))
                }
            }
            .padding(12)
            .settingsSurface()

            SettingsGroup("Icon") {
                SpaceIcons(selection: $draft.symbol)
                Divider()
                EmojiField(value: emoji)
            }
        }
    }
}

private struct SpaceEditorSurface: ViewModifier {
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        AvenPopoverSurface { content }
            .background(AvenPopoverRegion(dismiss: dismiss))
    }
}
