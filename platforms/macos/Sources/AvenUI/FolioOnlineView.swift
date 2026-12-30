#if AVEN_FOLIO_SHARING
    import AvenCore
    import SwiftUI

    @MainActor
    final class FolioParticipants: ObservableObject {
        @Published var summary: FolioOnline?
    }

    struct FolioOnlineView: View {
        @ObservedObject var people: FolioParticipants

        var body: some View {
            if let summary = people.summary, summary.count > 0 {
                let label = summary.count == 1 ? "1 other person online" : "\(summary.count) others online"
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        HStack(spacing: -4) {
                            ForEach(summary.online.indices, id: \.self) { index in
                                avatar(summary.online[index])
                            }
                        }
                        if summary.count > summary.online.count {
                            Text("+\(summary.count - summary.online.count)").font(.caption.weight(.medium))
                        }
                    }.fixedSize()
                    Label("\(summary.count)", systemImage: "person.2.fill").font(.caption).fixedSize()
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(label).help(label)
            }
        }

        private func avatar(_ code: UInt8) -> some View {
            let rgb = FolioOnline.color(code)
            let tint = Color(
                red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
            return Text(String(FolioOnline.animal(code))).font(.system(size: 15))
                .frame(width: 24, height: 24).background(tint, in: Circle())
                .overlay(Circle().strokeBorder(.background, lineWidth: 1))
        }
    }
#endif
