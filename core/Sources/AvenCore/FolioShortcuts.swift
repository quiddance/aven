package enum FolioAction: String, CaseIterable, Sendable {
    case select = "Select", hand = "Pan", text = "Text", note = "Sticky note"
    case rectangle = "Rectangle", oval = "Ellipse", diamond = "Diamond", pen = "Freehand"
    case arrow = "Arrow", connect = "Connect objects", snap = "Snap to grid", fit = "Fit all"
    case addFile = "Choose File…", addLink = "Add Link…"
    case group = "Group", ungroup = "Ungroup"
    case undo = "Undo", redo = "Redo", delete = "Delete"
    case zoomIn = "Zoom in", zoomOut = "Zoom out", actualSize = "Actual size", recenter = "Recenter canvas"
}

/// Single keys are scoped to the focused drawing surface. Shared commands
/// inherit the active workspace's aliases, overrides and disabled bindings.
package struct FolioShortcuts: Equatable, Sendable {
    package let bindings: [FolioAction: [ShortcutBinding]]

    package init(_ controller: ShortcutController) {
        let keys: [FolioAction: String] = [
            .select: "v", .hand: "h", .text: "t", .note: "n", .rectangle: "r", .oval: "o",
            .diamond: "d", .pen: "p", .arrow: "a", .connect: "c", .addFile: "i", .addLink: "l",
            .snap: "g", .fit: "f", .recenter: ".", .delete: controller.platform == .windows ? "\u{8}" : "\u{7f}",
        ]
        var result = keys.mapValues { [ShortcutBinding($0, modifiers: 0)] }
        result[.delete]?.append(ShortcutBinding("\u{f728}", modifiers: 0))
        for (action, command) in [
            (FolioAction.undo, BrowserCommand.undo), (.redo, .redo), (.zoomIn, .zoomIn),
            (.zoomOut, .zoomOut), (.actualSize, .resetZoom),
        ] {
            result[action] = controller.bindings[command]
        }
        let primary = controller.platform == .macOS ? ShortcutBinding.command : ShortcutBinding.control
        result[.group] = [ShortcutBinding("g", modifiers: primary)]
        result[.ungroup] = [ShortcutBinding("G", modifiers: primary)]
        bindings = result
    }

    package func action(for binding: ShortcutBinding) -> FolioAction? {
        FolioAction.allCases.first { bindings[$0]?.contains(binding) == true }
    }
}
