import SwiftUI

extension OnboardingFeature {
    var title: String {
        switch self {
        case .spaces: "Spaces and profiles"
        case .pins: "Essentials and pins"
        case .commandBar: "Command bar"
        case .splits: "Split view"
        case .glance: "Glance"
        }
    }

    var description: String {
        switch self {
        case .spaces:
            "A place for every part of your life. Separate profiles keep sign-ins apart."
        case .pins:
            "Keep everyday sites close. Organize the rest into pinned folders."
        case .commandBar:
            "Tabs, history and the web. One place to find them."
        case .splits:
            "Two pages, side by side."
        case .glance:
            "A small window for a quick detour."
        }
    }

    var symbol: String {
        switch self {
        case .spaces: "rectangle.on.rectangle"
        case .pins: "pin"
        case .commandBar: "magnifyingglass"
        case .splits: "rectangle.split.2x1"
        case .glance: "macwindow"
        }
    }

    func instruction(newTabShortcut: String?) -> String {
        switch self {
        case .spaces: "Switch Spaces at the bottom of the sidebar."
        case .pins: "Drag a tab to Essentials or into a pinned folder."
        case .commandBar:
            if let newTabShortcut {
                "Press \(newTabShortcut) to open the command bar."
            } else {
                "Choose New Tab to open the command bar."
            }
        case .splits: "Drag a tab beside an open page."
        case .glance: "Choose New Glance… from the File menu."
        }
    }
}

struct OnboardingTourPreview: View {
    let feature: OnboardingFeature
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var demonstrated = false

    private var showingResult: Bool { reduceMotion || demonstrated }
    private let accent = Color(red: 0.52, green: 0.64, blue: 1)

    var body: some View {
        ZStack {
            preview
                .frame(maxWidth: 410)
                .padding(22)
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(520))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.52)) { demonstrated = true }
        }
    }

    @ViewBuilder private var preview: some View {
        switch feature {
        case .spaces:
            browserWindow(showingResult ? "studio.example" : "fieldnotes.example") {
                HStack(spacing: 7) {
                    VStack(alignment: .leading, spacing: 7) {
                        sidebarRow(
                            showingResult ? "Work" : "Personal", showingResult ? "briefcase.fill" : "house.fill",
                            selected: true)
                        sidebarRow(
                            showingResult ? "Project brief" : "Field Notes",
                            showingResult ? "doc.text" : "leaf")
                        Spacer(minLength: 0)
                        HStack(spacing: 6) {
                            spaceIcon("house.fill", selected: !showingResult)
                            spaceIcon("briefcase.fill", selected: showingResult)
                        }
                    }
                    .frame(width: 100)
                    page(
                        showingResult ? "Studio" : "Field Notes", showingResult ? "square.grid.2x2" : "leaf",
                        color: accent)
                }
            }
        case .pins:
            browserWindow("fieldnotes.example") {
                HStack(spacing: 7) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 4) {
                            essential("leaf.fill")
                            if showingResult {
                                essential("map.fill")
                                    .transition(.opacity.combined(with: .scale(scale: 0.87)))
                            }
                        }
                        sidebarRow("Weekend", "folder")
                        if !showingResult {
                            sidebarRow("Trail map", "map", selected: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: 100)
                    page("Trail map", "map", color: accent)
                }
            }
        case .commandBar:
            browserWindow("fieldnotes.example") {
                page("Field Notes", "leaf", color: accent)
                    .overlay { Color.black.opacity(showingResult ? 0.33 : 0) }
                    .overlay {
                        if showingResult {
                            VStack(alignment: .leading, spacing: 7) {
                                Label("trail", avenSymbol: "magnifyingglass")
                                    .font(.system(size: 15, weight: .medium))
                                    .padding(.bottom, 5)
                                Divider()
                                commandResult("Trail map", "map", "Open tab")
                                commandResult("Search for trail", "magnifyingglass", "Web")
                            }
                            .padding(12)
                            .frame(maxWidth: 252)
                            .background(Color(red: 0.13, green: 0.14, blue: 0.21), in: .rect(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.14)) }
                            .shadow(color: .black.opacity(0.4), radius: 15, y: 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        }
                    }
            }
        case .splits:
            browserWindow("studio.example") {
                HStack(spacing: 6) {
                    page("Project brief", "doc.text", color: accent)
                    if showingResult {
                        page("References", "books.vertical", color: accent)
                            .transition(.opacity)
                    }
                }
            }
        case .glance:
            browserWindow("studio.example") {
                page("Studio", "square.grid.2x2", color: accent)
            }
            .scaleEffect(0.91, anchor: .topLeading)
            .overlay(alignment: .bottomTrailing) {
                if showingResult {
                    browserWindow("fieldnotes.example", height: 118) {
                        page("Field Notes", "leaf", color: accent)
                    }
                    .frame(width: 214)
                    .offset(y: 18)
                    .transition(.opacity.combined(with: .offset(x: 8, y: 14)))
                }
            }
        }
    }

    private func browserWindow<Content: View>(
        _ address: String, height: CGFloat = 242, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                HStack(spacing: 3) {
                    ForEach(0..<3) { _ in
                        Circle().fill(.white.opacity(0.24)).frame(width: 5, height: 5)
                    }
                }
                Text(address)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.07), in: .rect(cornerRadius: 4))
            }
            content()
                .frame(maxHeight: .infinity)
        }
        .padding(8)
        .frame(height: height)
        .background(Color(red: 0.085, green: 0.098, blue: 0.13), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.16)) }
        .shadow(color: .black.opacity(0.38), radius: 18, y: 12)
    }

    private func page(_ title: String, _ symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.55), color.opacity(0.16)],
                        startPoint: .topTrailing, endPoint: .bottomLeading)
                )
                .overlay(alignment: .trailing) {
                    Image(avenSymbol: symbol, size: 32, weight: .light)
                        .foregroundStyle(.white.opacity(0.66))
                        .padding(12)
                }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .contentTransition(.opacity)
            Capsule().fill(.white.opacity(0.17)).frame(width: 72, height: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(.white.opacity(0.055), in: .rect(cornerRadius: 7))
    }

    private func sidebarRow(_ title: String, _ symbol: String, selected: Bool = false) -> some View {
        Label(title, avenSymbol: symbol)
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(selected ? 0.20 : 0), in: .rect(cornerRadius: 5))
    }

    private func spaceIcon(_ symbol: String, selected: Bool) -> some View {
        Image(avenSymbol: symbol, size: 10)
            .foregroundStyle(selected ? accent : .secondary)
            .frame(width: 23, height: 23)
            .background(accent.opacity(selected ? 0.19 : 0), in: .rect(cornerRadius: 5))
    }

    private func essential(_ symbol: String) -> some View {
        Image(avenSymbol: symbol, size: 12)
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity)
            .frame(height: 27)
            .background(accent.opacity(0.16), in: .rect(cornerRadius: 6))
    }

    private func commandResult(_ title: String, _ symbol: String, _ kind: String) -> some View {
        HStack {
            Label(title, avenSymbol: symbol)
            Spacer(minLength: 6)
            Text(kind).foregroundStyle(.secondary)
        }
        .font(.system(size: 10))
        .padding(6)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 5))
    }
}
