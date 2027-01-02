#if AVEN_FIND_APPLE_TEMPLATES
    import AppKit
    import AvenKit
    import EidosHost

    @MainActor
    enum FindTemplates {
        private static let magnifier = (key: "magnifier", symbol: "magnifyingglass")
        static let actions = [
            (key: "previous", symbol: "chevron.up", label: "Find Previous"),
            (key: "next", symbol: "chevron.down", label: "Find Next"),
            (key: "close", symbol: "xmark", label: "Close Find"),
        ]

        static func isDecorativeMagnifier(_ view: NSView) -> Bool {
            func reject(_ reason: String) -> Bool {
                FileHandle.standardError.write(Data("Magnifier: \(reason)\n".utf8))
                return false
            }
            guard let icon = view as? NSImageView, let cell = icon.cell, let window = icon.window else {
                return reject("missing attached image view or cell")
            }
            guard !icon.isHiddenOrHasHiddenAncestor, !icon.visibleRect.isEmpty else {
                return reject("hidden or clipped, frame \(icon.frame), visible \(icon.visibleRect)")
            }
            guard !icon.isAccessibilityElement() else { return reject("view is accessible") }
            guard !icon.acceptsFirstResponder, !icon.canBecomeKeyView else { return reject("keyboard focus") }
            guard abs(icon.alphaValue - 0.8) < 0.001 else { return reject("opacity \(icon.alphaValue)") }
            guard let image = icon.image, image.isTemplate else { return reject("missing template image") }
            guard image.size == CGSize(width: 16, height: 16) else { return reject("size \(image.size)") }
            guard let expected = AvenIcon.image(magnifier.symbol, size: 16).tiffRepresentation,
                image.tiffRepresentation == expected
            else { return reject("template artwork differs") }

            // AppKit can flatten an ignored view and expose its cell directly.
            var seen = Set<ObjectIdentifier>()
            func walk(_ node: AnyObject) {
                guard seen.insert(ObjectIdentifier(node)).inserted, let ax = node as? NSAccessibilityProtocol else {
                    return
                }
                for child in NSAccessibility.unignoredChildren(from: ax.accessibilityChildren() ?? []) {
                    walk(child as AnyObject)
                }
            }
            walk(window)
            guard !seen.contains(ObjectIdentifier(icon)) else { return reject("exposed AX view") }
            guard !seen.contains(ObjectIdentifier(cell)) else { return reject("exposed AX cell") }
            return true
        }

        static func registry() throws -> EidosNativeRegistry {
            let registry = EidosNativeRegistry()
            for (key, symbol) in [magnifier] + actions.map({ ($0.key, $0.symbol) }) {
                // Reject missing artwork before AvenIcon can substitute its question mark.
                guard AvenIconCatalog.commands(for: symbol)?.isEmpty == false else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                registry.registerTemplateImage(key, image: AvenIcon.image(symbol, size: 16))
            }
            return registry
        }
    }
#endif
