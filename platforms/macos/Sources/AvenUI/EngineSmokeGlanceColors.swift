import AppKit
import AvenBridge
import AvenKit

extension EngineSmoke {
    func checkGlanceColors() async {
        guard Self.isHeadless else { finish(error: "Color fixture requires hidden windows"); return }
        let url = fixture.appendingPathComponent("glance-colors")
        shortcutStore.navigate(url.absoluteString)
        guard await waitFor({ self.shortcutStore.selectedPage?.title == "Aven color fixture" }),
            let regular = shortcutStore.selectedPage
        else { finish(error: "Regular color fixture did not load"); return }
        let coordinator = GlanceCoordinator(store: shortcutStore, registerGlobalShortcut: false)
        let session = GlanceSession(
            record: GlanceRecord(url: url, title: "Colors", profileID: shortcutStore.space.profileID),
            quickView: false, lifecycle: shortcutStore.auxiliarySessions)
        let controller = GlanceWindowController(session: session, coordinator: coordinator)
        defer {
            controller.window?.contentView = nil
            controller.window?.close()
            coordinator.shutdown()
        }
        let page: AVPage? = await withCheckedContinuation { continuation in
            engine.createPage(session.id.uuidString, profile: firstProfile) { page, _ in
                continuation.resume(returning: page)
            }
        }
        guard let page else { finish(error: "Could not create Glance color page"); return }
        second = page
        session.page = page
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        page.load(url)
        page.setVisible(true)
        regular.setVisible(true)
        guard await waitFor({ page.title == "Aven color fixture" && !page.loading && !regular.loading }) else {
            finish(error: "Glance color fixture did not load"); return
        }
        var samples = [[NSColor]]()
        for (name, source) in [("regular", regular), ("glance", page)] {
            guard await waitFor({ source.hasDisplayFrame == true }) else {
                finish(error: "No hidden display frame for \(name)"); return
            }
            let image: NSImage? = await withCheckedContinuation { continuation in
                source.captureScreenshot(in: NSRect(x: 0, y: 0, width: 1, height: 1)) {
                    continuation.resume(returning: $0)
                }
            }
            guard let data = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else {
                finish(error: "No renderer color capture for \(name)"); return
            }
            var colors = [NSColor]()
            for index in 0..<6 {
                guard
                    let color = bitmap.colorAt(
                        x: Int((Double(index) + 0.5) * Double(bitmap.pixelsWide) / 6), y: bitmap.pixelsHigh / 2
                    )?.usingColorSpace(.sRGB)
                else { finish(error: "Invalid color sample"); return }
                colors.append(color)
            }
            samples.append(colors)
            if let folder = ProcessInfo.processInfo.environment["AVEN_COLOR_RENDERS"],
                let png = bitmap.representation(using: .png, properties: [:])
            {
                try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            }
            var host: NSView? = source.nativeView
            while let current = host {
                guard current.alphaValue == 1 else { finish(error: "\(name) page host is dimmed"); return }
                host = current.superview
            }
        }
        for index in 0..<6 {
            let a = samples[0][index], b = samples[1][index]
            guard abs(a.redComponent - b.redComponent) < 0.02,
                abs(a.greenComponent - b.greenComponent) < 0.02,
                abs(a.blueComponent - b.blueComponent) < 0.02
            else { finish(error: "Regular and Glance renderer colors differ at patch \(index)"); return }
        }
        checks.append("glance-renderer-colors")
        finish(error: nil)
    }
}
