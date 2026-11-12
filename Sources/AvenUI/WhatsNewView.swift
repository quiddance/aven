import AvenKit
import SwiftUI

extension BrowserReleaseNotes {
    static let fixture = BrowserReleaseNotes(
        version: "1.1.0",
        markdown: """
            # Make the browser yours.

            Give each part of your day its own Space. Keep the pages you come back to close at hand, and let everything else fade into the background.

            ## A different mood for every Space

            From the Space menu, open **Edit Space** and choose **Theme**. Try a solid color or mix up to three colors for a gradient. Changes appear as you make them.

            - The largest point sets the color and the accent used around Aven.
            - Adjust opacity and grain to let a little of your desktop show through.

            ## See two things at once

            Drag a tab into the page to make a split. Keep a reference beside your work, or give four pages a corner of their own.

            > **A small detail.** Press **⌘S** to hide the sidebar. Move to its edge to bring it back.
            """)
}

struct ReleaseNotesLayout {
    enum Block: Equatable {
        case paragraph(String)
        case heading(String)
        case bullets([String])
        case callout(String)
        case code(String)
    }

    struct Section: Equatable {
        let title: String?
        var blocks: [Block]
    }

    let title: String
    let intro: String?
    let sections: [Section]

    init(markdown: String) {
        let source = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        let lines = source.map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var title = "What’s New in Aven"
        var intro: String?
        var sections = [Section]()
        var section = Section(title: nil, blocks: [])
        var index = lines.startIndex
        func takeLines(while matches: (String) -> Bool) -> [String] {
            let start = index
            while index < lines.endIndex && matches(lines[index]) { index += 1 }
            return Array(lines[start..<index])
        }
        func startsBlock(_ line: String) -> Bool {
            ["# ", "## ", "### ", "- ", "* ", "> ", "```"].contains(where: line.hasPrefix)
        }
        while index < lines.endIndex {
            let line = lines[index]
            index += 1
            if line.isEmpty { continue }
            if line.hasPrefix("# "), intro == nil, sections.isEmpty, section.blocks.isEmpty {
                title = String(line.dropFirst(2))
            } else if line.hasPrefix("## ") {
                if section.title != nil || !section.blocks.isEmpty { sections.append(section) }
                section = Section(title: String(line.dropFirst(3)), blocks: [])
            } else if line.hasPrefix("### ") || line.hasPrefix("# ") {
                section.blocks.append(.heading(String(line.drop(while: { $0 == "#" || $0 == " " }))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let items = [line] + takeLines { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
                section.blocks.append(.bullets(items.map { String($0.dropFirst(2)) }))
            } else if line.hasPrefix("> ") {
                let quote = [line] + takeLines { $0.hasPrefix("> ") }
                section.blocks.append(.callout(quote.map { String($0.dropFirst(2)) }.joined(separator: "\n")))
            } else if line.hasPrefix("```") {
                let start = index
                while index < lines.endIndex && !lines[index].hasPrefix("```") { index += 1 }
                section.blocks.append(.code(source[start..<index].joined(separator: "\n")))
                if index < lines.endIndex { index += 1 }
            } else {
                let paragraph = ([line] + takeLines { !$0.isEmpty && !startsBlock($0) }).joined(separator: " ")
                if intro == nil && section.title == nil && section.blocks.isEmpty && sections.isEmpty {
                    intro = paragraph
                } else {
                    section.blocks.append(.paragraph(paragraph))
                }
            }
        }
        if section.title != nil || !section.blocks.isEmpty { sections.append(section) }
        self.title = title
        self.intro = intro
        self.sections = sections
    }
}

struct WhatsNewView: View {
    let release: BrowserReleaseNotes
    let accent: Color
    let openLink: (URL) -> Void

    var body: some View {
        let notes = ReleaseNotesLayout(markdown: release.markdown)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(notes)
                ForEach(notes.sections.indices, id: \.self) { index in
                    section(
                        notes.sections[index],
                        color: index.isMultiple(of: 2) ? UpdatePalette.cobalt : UpdatePalette.violet)
                }
            }
            .frame(maxWidth: 750)
            .padding(.horizontal, 24)
            .padding(.top, 48)
            .padding(.bottom, 38)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollBounceBehavior(.basedOnSize)
        .textSelection(.enabled)
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard url.scheme == "https", url.host != nil else { return .discarded }
                openLink(url)
                return .handled
            }
        )
        .accessibilityIdentifier("WhatsNew")
    }

    private func hero(_ notes: ReleaseNotesLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22)
        let midnight = Color(red: 0.06, green: 0.09, blue: 0.27)
        let plum = Color(red: 0.27, green: 0.13, blue: 0.54)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 22) {
                introduction(notes, compact: false).frame(width: 390, alignment: .leading)
                Spacer(minLength: 0)
                ReleaseArtwork(accent: accent).frame(width: 202, height: 172)
            }
            introduction(notes, compact: true)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(
                LinearGradient(
                    colors: [midnight.opacity(0.94), plum.opacity(0.92)],
                    startPoint: .leading, endPoint: .topTrailing)
            )
            .overlay {
                shape.fill(
                    RadialGradient(
                        colors: [UpdatePalette.cobalt.opacity(0.76), .clear],
                        center: .bottomTrailing, startRadius: 12, endRadius: 360))
            }
            .overlay {
                shape.fill(
                    RadialGradient(
                        colors: [accent.opacity(0.38), .clear],
                        center: .topTrailing, startRadius: 0, endRadius: 220))
            }
        }
        .overlay { shape.strokeBorder(.white.opacity(0.20)).allowsHitTesting(false) }
    }

    private func introduction(_ notes: ReleaseNotesLayout, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Aven \(release.version)", systemImage: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.white.opacity(0.12), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.20)).allowsHitTesting(false) }
            richText(notes.title)
                .font(.system(size: compact ? 34 : 45, weight: .bold, design: .rounded))
                .tracking(-1.4)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if let intro = notes.intro {
                richText(intro)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
    }

    private func section(_ section: ReleaseNotesLayout.Section, color: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15)
        return VStack(alignment: .leading, spacing: 11) {
            if let title = section.title {
                richText(title).font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
            }
            ForEach(section.blocks.indices, id: \.self) { index in
                block(section.blocks[index])
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(.primary.opacity(0.055))
                .overlay {
                    shape.fill(
                        LinearGradient(
                            colors: [color.opacity(0.18), .clear],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        }
        .overlay { shape.strokeBorder(color.opacity(0.36)).allowsHitTesting(false) }
    }

    @ViewBuilder private func block(_ block: ReleaseNotesLayout.Block) -> some View {
        switch block {
        case .paragraph(let text):
            richText(text).foregroundStyle(.secondary).lineSpacing(4)
        case .heading(let text):
            richText(text).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(items.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(accent).accessibilityHidden(true)
                        richText(items[index]).foregroundStyle(.secondary)
                    }
                }
            }
        case .callout(let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "sparkle").foregroundStyle(accent).accessibilityHidden(true)
                richText(text).lineSpacing(4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(UpdatePalette.gradient.opacity(0.17), in: RoundedRectangle(cornerRadius: 9))
        case .code(let text):
            ScrollView(.horizontal) {
                Text(text).font(.system(.callout, design: .monospaced))
                    .padding(10)
            }
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func richText(_ markdown: String) -> Text {
        let inline = try? AttributedString(
            markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(inline ?? AttributedString(markdown))
    }
}

private struct ReleaseArtwork: View {
    let accent: Color

    var body: some View {
        ZStack {
            Circle().fill(UpdatePalette.cobalt.opacity(0.82)).frame(width: 144, height: 144).blur(radius: 32)
            Circle().strokeBorder(.white.opacity(0.30), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                .frame(width: 162, height: 162).offset(y: 3)
            panel(colors: [accent, UpdatePalette.cobalt], symbol: "square.on.square")
                .rotationEffect(.degrees(-19)).offset(x: -26, y: 16)
            panel(
                colors: [Color(red: 0.93, green: 0.41, blue: 0.65), UpdatePalette.violet],
                symbol: "circle.lefthalf.filled"
            )
            .rotationEffect(.degrees(16)).offset(x: 26, y: 15)
            panel(colors: [UpdatePalette.cobalt, UpdatePalette.violet], symbol: "sparkle")
                .rotationEffect(.degrees(-7)).offset(y: -10)
            Image(systemName: "sparkle")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                .shadow(color: .white.opacity(0.45), radius: 8)
                .offset(x: 79, y: -60)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func panel(colors: [Color], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                ForEach(0..<3) { _ in Circle().fill(.white.opacity(0.42)).frame(width: 3, height: 3) }
            }
            Image(systemName: symbol)
                .font(.system(size: 35, weight: .light))
                .foregroundStyle(.white)
                .shadow(color: .white.opacity(0.32), radius: 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(7)
        .frame(width: 112, height: 96)
        .background(
            Color(red: 0.12, green: 0.09, blue: 0.29), in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.30)) }
        .shadow(color: .black.opacity(0.31), radius: 12, y: 6)
    }
}

struct WhatsNewSidebarTab: View {
    @ObservedObject var store: AvenStore
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Button(action: store.selectReleaseNotes) {
                Label("What’s New", systemImage: "sparkles")
                    .font(.system(size: 13, weight: store.showingReleaseNotes ? .medium : .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12)
                    .frame(height: 37)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(store.showingReleaseNotes ? .isSelected : [])
            Button(action: store.closeReleaseNotes) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(26)))
            .accessibilityLabel("Close What’s New")
            .opacity(hovering ? 1 : 0)
            .padding(.trailing, 5)
        }
        .background(
            .primary.opacity(store.showingReleaseNotes ? 0.15 : hovering ? 0.08 : 0),
            in: RoundedRectangle(cornerRadius: 9)
        )
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
    }
}
