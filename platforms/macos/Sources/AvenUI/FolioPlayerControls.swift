#if AVEN_FOLIO
    import AppKit
    import CAvenFolio

    // AppKit players sit above the Metal scene. Repeat its selection outline
    // above them without adding a view that could take clicks from the player.
    @MainActor final class FolioPlayerControls {
        let outline = CAShapeLayer()
        let grips = CAShapeLayer()
        private var placement: [Double] = []

        init() {
            let blue = NSColor(srgbRed: 50 / 255, green: 88 / 255, blue: 215 / 255, alpha: 1).cgColor
            outline.fillColor = nil
            outline.strokeColor = blue
            outline.lineWidth = 1.2
            outline.zPosition = 1
            grips.fillColor = NSColor.white.cgColor
            grips.strokeColor = blue
            grips.lineWidth = 1.4
            outline.addSublayer(grips)
        }

        func clear() {
            outline.removeFromSuperlayer()
            placement.removeAll(keepingCapacity: true)
        }

        func sync(in canvas: FolioMetalView) {
            var values = [Double](repeating: 0, count: 5)
            guard let layer = canvas.layer, aven_folio_player_controls(canvas.session.handle, &values)
            else { clear(); return }
            let scale = canvas.window?.backingScaleFactor ?? 1
            guard placement != values || outline.superlayer !== layer || outline.contentsScale != scale else { return }
            placement = values
            let rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
            var turn = CGAffineTransform(translationX: rect.midX, y: rect.midY)
                .rotated(by: values[4]).translatedBy(x: -rect.midX, y: -rect.midY)
            let path = CGMutablePath()
            for x in [rect.minX, rect.midX, rect.maxX] {
                for y in [rect.minY, rect.midY, rect.maxY] where x != rect.midX || y != rect.midY {
                    path.addRect(CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7), transform: turn)
                }
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            outline.contentsScale = scale
            grips.contentsScale = scale
            outline.path = CGPath(rect: rect, transform: &turn)
            grips.path = path
            if outline.superlayer !== layer { layer.addSublayer(outline) }
        }
    }
#endif
