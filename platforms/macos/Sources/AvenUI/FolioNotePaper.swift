#if AVEN_FOLIO
    import SwiftUI

    struct FolioNotePaper: Decodable, Identifiable, Equatable {
        let name: String
        let fill: Int
        let fold: Int
        var id: Int { fill }
    }

    struct FolioNotePaperButton: View {
        @ObservedObject var session: FolioSession
        let target: FolioStyleTarget
        let style: FolioStyle
        var compact = false
        @State private var original: FolioNotePaper?
        @State private var preview: FolioNotePaper?

        var body: some View {
            let papers = session.status.notePapers
            if let current = preview ?? papers.first(where: { $0.fill == style.fill }) ?? papers.first {
                Button {
                    original = current
                } label: {
                    HStack(spacing: 5) {
                        FolioNoteSwatch(paper: current).frame(width: 18, height: 18)
                        if !compact { Text("Paper") }
                        Image(avenSymbol: "chevron.down", size: 10).foregroundStyle(.secondary)
                    }.padding(.horizontal, 4).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).folioTooltip("Note background")
                .accessibilityLabel("Note background").accessibilityValue(current.name)
                .popover(item: $original, arrowEdge: .bottom) { selected in
                    FolioNotePalette(papers: papers, selected: selected) { change in
                        preview = change.isPreview ? papers.first(where: { $0.fill == change.value }) : nil
                        session.adjustStyle(\.fill, for: target, change: change)
                        if case .commit = change { original = nil }
                    }
                }
            }
        }
    }

    struct FolioNotePalette: View {
        let papers: [FolioNotePaper]
        let selected: FolioNotePaper
        let adjust: (FolioAdjustment) -> Void
        @State private var hovered: FolioNotePaper?
        @State private var finished = false

        #if AVEN_FOLIO_EIDOS
            var body: some View {
                FolioChoices(
                    kind: 2, labels: papers.map(\.name), selected: papers.firstIndex(of: selected), papers: papers
                ) { op, i in
                    guard !finished else { return }
                    let paper = papers[i]
                    if op == 1 {
                        finished = true
                        adjust(.commit(paper.fill))
                    } else if op == 0 {
                        hovered = paper
                        adjust(.preview(paper.fill))
                    } else if hovered == paper {
                        hovered = nil
                        adjust(.cancel)
                    }
                }
                .frame(width: 207, height: CGFloat(21 + 49 * ((papers.count + 3) / 4)))
                .padding(12)
                .onDisappear {
                    if !finished && hovered != nil { adjust(.cancel) }
                }
            }
        #else
            var body: some View {
                VStack(spacing: 10) {
                    HStack {
                        Text("Note background").fontWeight(.medium)
                        Spacer()
                        Text((hovered ?? selected).name).foregroundStyle(.secondary)
                    }.font(.system(size: 12)).padding(.horizontal, 4).accessibilityHidden(true)
                    Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                        ForEach(Array(stride(from: 0, to: papers.count, by: 4)), id: \.self) { start in
                            GridRow {
                                ForEach(papers[start...].prefix(4)) { paper in
                                    choice(paper)
                                }
                            }
                        }
                    }
                }
                .fixedSize().padding(12)
                .onDisappear {
                    if !finished && hovered != nil { adjust(.cancel) }
                }
            }

            private func choice(_ paper: FolioNotePaper) -> some View {
                let active = selected == paper
                return Button {
                    finished = true
                    adjust(.commit(paper.fill))
                } label: {
                    FolioNoteSwatch(paper: paper).frame(width: 40, height: 36)
                        .overlay {
                            if active {
                                Image(avenSymbol: "checkmark", size: 16, weight: .bold)
                                    .foregroundStyle(.black.opacity(0.78))
                            }
                        }
                        .padding(4)
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(
                                .primary.opacity(active ? 0.86 : hovered == paper ? 0.38 : 0), lineWidth: 1.5)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(paper.name)
                .accessibilityAddTraits(active ? .isSelected : [])
                .onHover { over in
                    guard !finished else { return }
                    if over {
                        hovered = paper
                        adjust(.preview(paper.fill))
                    } else if hovered == paper {
                        hovered = nil
                        adjust(.cancel)
                    }
                }
            }
        #endif
    }

    private struct FolioNoteSwatch: View {
        let paper: FolioNotePaper

        var body: some View {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let fold = h * 0.28
                var sheet = Path()
                sheet.move(to: .zero)
                sheet.addLine(to: CGPoint(x: w, y: 0))
                sheet.addLine(to: CGPoint(x: w, y: h - fold))
                sheet.addLine(to: CGPoint(x: w - fold, y: h))
                sheet.addLine(to: CGPoint(x: 0, y: h))
                sheet.closeSubpath()
                context.fill(sheet, with: .color(Color(nsColor: NSColor(folioRGB: paper.fill))))
                var corner = Path()
                corner.move(to: CGPoint(x: w - fold, y: h - fold))
                corner.addLine(to: CGPoint(x: w, y: h - fold))
                corner.addLine(to: CGPoint(x: w - fold, y: h))
                corner.closeSubpath()
                context.fill(corner, with: .color(Color(nsColor: NSColor(folioRGB: paper.fold))))
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
#endif
