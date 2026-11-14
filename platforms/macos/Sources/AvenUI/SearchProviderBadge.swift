import AppKit
import AvenKit
import SwiftUI

struct SearchProviderBadge: View {
    let provider: SearchProvider
    @ObservedObject var store: AvenStore
    let remove: () -> Void
    @State private var image: NSImage?

    private var color: NSColor? { image.flatMap(Self.averageColor) }
    private var foreground: Color {
        guard let color else { return .primary }
        let channels = [color.redComponent, color.greenComponent, color.blueComponent].map {
            $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
        }
        return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722 > 0.179 ? .black : .white
    }

    var body: some View {
        HStack(spacing: 6) {
            if let image { Image(nsImage: image).resizable().frame(width: 16, height: 16) }
            Text(provider.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(AvenButtonStyle(layout: .icon(24))).accessibilityLabel(
                    "Stop searching with \(provider.name)"
                )
                .help("Remove provider (Backspace when the search is empty)")
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(
            color.map { Color(nsColor: $0) } ?? Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8)
        )
        .task(id: provider.id) { await loadFavicon() }
    }

    @MainActor private func loadFavicon() async {
        image = nil
        guard let url = provider.faviconURL else { return }
        if let tab = store.space.tabs.first(where: { $0.url.host == url.host }),
            let cached = store.pages[tab.id]?.favicon ?? tab.faviconData.flatMap(NSImage.init(data:))
        {
            image = cached
            return
        }
    }

    static func averageColor(_ image: NSImage) -> NSColor? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { return false }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        }
        guard drawn else { return nil }
        var red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            red += Double(pixels[index])
            green += Double(pixels[index + 1])
            blue += Double(pixels[index + 2])
            alpha += Double(pixels[index + 3])
        }
        guard alpha > 0 else { return nil }
        return NSColor(srgbRed: red / alpha, green: green / alpha, blue: blue / alpha, alpha: 1)
    }
}
