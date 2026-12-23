#if AVEN_FOLIO
    import SwiftUI

    // Offline poster for hidden players and occluded cards.
    struct FolioMediaCard: View {
        let item: FolioMedia
        var frame: CGImage?
        var missing = false

        private var tint: Color {
            let rgb: Int =
                switch item.kind {
                case .youtube: 0x673632
                case .music: 0x633449
                case .spotify: 0x174c44
                case .apple: 0x5b365c
                default: 0x314569
                }
            return Color(nsColor: NSColor(folioRGB: rgb))
        }

        var body: some View {
            let tall = item.height > 175
            let compact = item.width < 175 || item.height < 90
            let diameter = min(50, CGFloat(min(item.width, item.height)) * 0.75)
            ZStack(alignment: .bottomLeading) {
                if let frame {
                    Image(decorative: frame, scale: 1).resizable().scaledToFill()
                        .frame(width: CGFloat(item.width), height: CGFloat(item.height)).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                } else {
                    tint
                    if !missing { grooves }
                }
                if !missing {
                    ZStack {
                        Circle().fill(.white)
                        Image(avenSymbol: "play.fill", size: diameter * 0.44).foregroundStyle(tint).offset(x: 1)
                    }
                    .frame(width: diameter, height: diameter)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    .position(item.playCenter)
                }
                if !compact || missing {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(missing ? "File unavailable" : item.displayName)
                            .font(.system(size: 18, weight: .semibold))
                            .truncationMode(item.kind.local ? .middle : .tail)
                        Text(missing ? item.displayName : item.kind.title)
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.84))
                    }.foregroundStyle(.white).lineLimit(1)
                        .padding(.leading, tall || missing ? 20 : 91).padding(.trailing, 18)
                        .frame(maxHeight: .infinity, alignment: tall ? .bottomLeading : .leading)
                        .padding(.bottom, tall ? 18 : 0)
                }
            }
            .frame(width: CGFloat(item.width), height: CGFloat(item.height))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }

        private var grooves: some View {
            Canvas { context, size in
                let video = item.kind == .youtube || item.kind == .video
                let center = CGPoint(x: size.width * 0.93, y: size.height * 0.22)
                for index in 0..<22 {
                    let radius = CGFloat(22 + index * (video ? 11 : 7))
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    let line = video ? Path(roundedRect: rect, cornerRadius: radius * 0.28) : Path(ellipseIn: rect)
                    context.stroke(line, with: .color(.white.opacity(0.15 - Double(index) * 0.006)), lineWidth: 1.3)
                }
            }
        }
    }
#endif
