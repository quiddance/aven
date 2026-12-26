import AppKit
import AvenBridge
import AvenKit

extension EngineSmoke {
    func checkFullPageCapture() async {
        let address = fixture.appendingPathComponent("full-page")
        shortcutStore.navigate(address.absoluteString)
        guard Self.isHeadless,
            await waitFor({
                guard let page = self.shortcutStore.selectedPage else { return false }
                return page.committedURL == address && !page.loading && !page.screenshotViewport.isEmpty
                    && page.title.contains("/1400/Row 0#")
            }), let page = shortcutStore.selectedPage,
            let width = Int(page.title.split(separator: "/").first ?? ""), width > 400
        else { return finish(error: "Full-page fixture or capture bridge unavailable") }
        let initial = page.title.prefix { $0 != "#" }
        let viewport = page.screenshotViewport
        let capture = DeveloperCapture()
        defer { capture.cancel() }
        capture.captureFullPage(page: page, store: shortcutStore)
        guard capture.pending else { return finish(error: "Full-page request did not start") }
        capture.cancel()

        // A cancelled readback releases its native session asynchronously.
        // A successful viewport read proves the surface is available again.
        var available = false
        for _ in 0..<40 {
            available = await withCheckedContinuation { continuation in
                page.captureScreenshot(in: CGRect(x: 0, y: 0, width: 0.1, height: 0.1)) { image in
                    continuation.resume(returning: image != nil)
                }
            }
            if available { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard available, !capture.pending, capture.result == nil else {
            return finish(error: "Cancelled capture retained the page or delivered a result")
        }
        capture.captureFullPage(page: page, store: shortcutStore)
        guard await waitFor({ !capture.pending }, iterations: 230),
            let png = capture.result?.fullPagePNG, let bitmap = NSBitmapImageRep(data: png),
            bitmap.pixelsWide == width, bitmap.pixelsHigh == 7040
        else { return finish(error: "Retry did not return the complete document at one pixel per point") }
        checks.append("full-page-retry")
        // Require a new frame from the renderer after the result, not the
        // cached title from before the readback.
        let completed = page.title
        guard await waitFor({ page.title != completed }), page.title.prefix(while: { $0 != "#" }) == initial,
            page.screenshotViewport == viewport, shortcutStore.selectedPage === page
        else {
            return finish(error: "Capture changed the viewport, selection, scroll position or owning page")
        }
        guard Self.checkFullPagePixels(bitmap) else {
            return finish(error: "Full-page rows, sticky header, image or frame were missing or repeated")
        }
        checks.append("full-page-pixels")
        checks.append("aven-local-headless-full-page-v1")
        finish(error: nil)
    }

    private static func checkFullPagePixels(_ bitmap: NSBitmapImageRep) -> Bool {
        func rgb(_ x: Int, _ y: Int) -> Int? {
            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
            let channels = [c.redComponent, c.greenComponent, c.blueComponent]
            // Chromium can embed the display profile. P3 primaries retain
            // nonzero secondary channels after AppKit's color conversion.
            guard channels.allSatisfy({ $0 < 0.60 || $0 > 0.85 }) else { return nil }
            return channels.reduce(0) { ($0 << 1) | ($1 > 0.85 ? 1 : 0) }
        }
        guard rgb(20, 4820) == 0b011, rgb(20, 5120) == 0b110 else { return false }
        for y in 0..<7040 {
            let color = rgb(300, y)
            if y < 40 {
                guard color == 0b111 else { return false }
            } else if (1400..<1440).contains(y) {
                guard color == 0b100 else { return false }
            } else if color != (((y - 40) / 100).isMultiple(of: 2) ? 0b010 : 0b001) {
                return false
            }
        }
        return true
    }
}
