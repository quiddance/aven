#if AVEN_DESKTOP_FOLIO
    import AvenCore
    import CAvenFolio
    import Foundation

    private struct FolioShortcut: Encodable {
        let action: String
        let key: String
        let modifiers: UInt
        let display: String

        init(_ action: String, _ binding: ShortcutBinding) {
            self.action = action
            key = binding.key
            modifiers = binding.modifiers
            display = desktopShortcutDisplay(binding)
        }

        static func resolve(_ overrides: [String: ShortcutOverride]?) -> [Self] {
            let controller = desktopWindowsShortcutController(overrides, scope: .regular)
            let shortcuts = FolioShortcuts(controller)
            // Stable native action IDs, independent of the displayed tool names.
            // Link drops don't enable the separate Add Link dialog shortcut.
            let tools: [(FolioAction, String)] = [
                (.select, "select"), (.hand, "hand"), (.text, "text"), (.note, "note"),
                (.rectangle, "rectangle"), (.oval, "oval"), (.diamond, "diamond"), (.pen, "pen"),
                (.arrow, "arrow"), (.connect, "connect"), (.snap, "snap"), (.fit, "fit"),
                (.addFile, "addFile"), (.group, "group"), (.ungroup, "ungroup"), (.undo, "undo"), (.redo, "redo"),
                (.delete, "delete"), (.zoomIn, "zoomIn"), (.zoomOut, "zoomOut"),
                (.actualSize, "actualSize"), (.recenter, "recenter"),
            ]
            // As on macOS, workspace Paste has first refusal on a focused drawing.
            let paste = controller.bindings[.paste] ?? []
            var rows = paste.map { Self("paste", $0) }
            for (action, id) in tools {
                for binding in shortcuts.bindings[action] ?? [] {
                    if !paste.contains(binding), shortcuts.action(for: binding) == action {
                        rows.append(Self(id, binding))
                    }
                }
            }
            return rows
        }
    }

    /// One writer per local document. A second window can edit a different document.
    @MainActor
    final class DesktopFolios {
        let library: LocalFolioLibrary
        fileprivate struct Writer {
            weak var pane: FolioPane?
        }

        fileprivate var editing = [UUID: Writer]()

        // Info is also read for caret and pointer updates. Resolve and encode
        // shortcuts once per workspace, invalidating only for changed overrides.
        private static var nextShortcutVersion: UInt32 = 0
        private var shortcutRevision: UInt64?
        private var shortcutOverrides: [String: ShortcutOverride]?
        private var shortcuts: (version: UInt32, json: Data)?

        fileprivate func shortcuts(for owner: DesktopWorkspace) -> (version: UInt32, json: Data)? {
            if let shortcuts, shortcutRevision == owner.revision { return shortcuts }
            guard let workspace = owner.rawSnapshot else { return nil }
            let overrides = workspace.shortcutOverrides(for: .windows)
            if shortcuts == nil || shortcutOverrides != overrides {
                guard let data = try? JSONEncoder().encode(FolioShortcut.resolve(overrides)) else { return nil }
                Self.nextShortcutVersion &+= 1
                shortcuts = (Self.nextShortcutVersion, data)
                shortcutOverrides = overrides
            }
            shortcutRevision = owner.revision
            return shortcuts
        }

        // Scope confirmations to the window and its current Space without
        // disclosing workspace metadata in the listing. Switching away and
        // back, locking, or reopening the workspace invalidates the nonce.
        private struct Context {
            let space: UUID
            let revision: UInt64
            let nonce = UUID()
        }

        private var contexts = [UUID?: Context]()

        fileprivate func context(_ owner: DesktopWorkspace, window: UUID?, space: UUID) -> UUID? {
            guard let revision = owner.commandRevisions(in: window)?.context else { return nil }
            if let current = contexts[window], current.space == space, current.revision == revision {
                return current.nonce
            }
            contexts = contexts.filter { owner.commandRevisions(in: $0.key) != nil }
            let next = Context(space: space, revision: revision)
            contexts[window] = next
            return next.nonce
        }

        init(workspace: URL) {
            library = LocalFolioLibrary(workspace: workspace) { data in
                guard let canvas = Self.open(data) else { return false }
                aven_folio_close(canvas)
                return true
            }
        }

        static func open(_ data: Data) -> OpaquePointer? {
            guard !data.isEmpty else { return nil }
            return data.withUnsafeBytes { aven_folio_open($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        }

        static func bytes(_ canvas: OpaquePointer, status: Bool = false) -> Data? {
            var size = 0
            guard let data = aven_folio_bytes(canvas, status, &size), size > 0 else { return nil }
            return Data(bytes: data, count: size)
        }
    }

    @MainActor
    private struct FolioAccess {
        weak var owner: DesktopWorkspace?
        let window: UUID?
        let space: UUID
        let accessRevision: UInt64
        let folios: DesktopFolios
        private let context: UUID

        func generation(_ id: UUID) -> String {
            context.uuidString + "." + folios.library.generation(id).uuidString
        }

        init?(_ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?) {
            guard let workspace else { return nil }
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
            let window = child.flatMap(owner.regularWindow(for:))?.id
            guard child == nil || window != nil, let space = Self.allowed(owner, window),
                let context = owner.file.folios.context(owner, window: window, space: space)
            else { return nil }
            self.context = context
            self.owner = owner
            self.window = window
            self.space = space
            accessRevision = owner.protectedAccessRevision
            folios = owner.file.folios
            folios.library.load()
        }

        static func allowed(_ owner: DesktopWorkspace, _ window: UUID?) -> UUID? {
            guard !owner.visiting, owner.onboarding.page == .closed,
                let state = owner.rawCommandSnapshot(in: window), !DesktopOnboarding.pending(state),
                let space = state.spaces.first(where: { $0.id == state.selectedSpaceID }),
                owner.spaceIsAccessible(space.id), owner.profileIsAccessible(space.profileID)
            else { return nil }
            return space.id
        }

        var current: Bool {
            guard let owner else { return false }
            return owner.protectedAccessRevision == accessRevision && Self.allowed(owner, window) == space
        }
    }

    @MainActor
    private final class FolioPane {
        let access: FolioAccess
        let id: UUID
        let canvas: OpaquePointer
        private var retryFile: WorkspaceFile?
        private var needsSnapshot = false
        // Only the registered writer may act on this ID. A restored Folio can
        // already have a new writer when the old window finally releases ours.
        var registered: Bool { access.folios.editing[id]?.pane === self }
        var current: Bool { registered && access.current }
        var unsaved: Bool { registered && (needsSnapshot || library.unsaved.contains(id)) }
        private var surface: OpaquePointer?
        private var window: UnsafeMutableRawPointer?
        private var instance: UnsafeMutableRawPointer?
        private var fitted = false
        let images = DesktopFolioImages()

        var library: LocalFolioLibrary { access.folios.library }

        var editableMediaDirectory: URL? {
            guard current, let entry = library.entry(id), (try? library.needsSharingClient(entry)) == false
            else { return nil }
            return library.mediaDirectory(id)
        }

        init?(access: FolioAccess, id: UUID?, recover: Bool) throws {
            self.access = access
            let library = access.folios.library
            if let id {
                let target = try recover ? library.recover(id) : id
                guard access.folios.editing[target]?.pane == nil, let entry = library.entry(target),
                    try !library.needsSharingClient(entry), let canvas = DesktopFolios.open(entry.drawing)
                else { return nil }
                self.id = target
                self.canvas = canvas
            } else {
                guard !recover, let canvas = aven_folio_open(nil, 0) else { return nil }
                do {
                    guard let data = DesktopFolios.bytes(canvas) else { throw WorkspaceStatus.invalid }
                    self.id = try library.create(drawing: data)
                    self.canvas = canvas
                } catch {
                    aven_folio_close(canvas)
                    throw error
                }
            }
            access.folios.editing[self.id] = .init(pane: self)
        }

        static func get(_ handle: UnsafeMutableRawPointer?) -> FolioPane? {
            handle.map { Unmanaged<FolioPane>.fromOpaque($0).takeUnretainedValue() }
        }

        // A failed write alone keeps the exclusive file lock. Retrying an accepted edit
        // never keeps the browser session, its windows or their access rights alive.
        private func save(_ update: () -> Void) -> Bool {
            guard registered, let file = retryFile ?? access.owner?.file else { return false }
            update()
            retryFile = unsaved ? file : nil
            return !unsaved
        }

        func commit() -> Bool {
            save {
                needsSnapshot = true
                guard let bytes = DesktopFolios.bytes(canvas) else { return }
                library.update(id, drawing: bytes)
                needsSnapshot = false
            }
        }

        func acceptMedia(_ record: Data, drop: Bool, x: Double, y: Double) -> Bool {
            let action = drop ? FolioDropMedia : FolioMediaChange
            let result = record.withUnsafeBytes {
                aven_folio_event(
                    canvas, action, drop ? x : 0, drop ? y : 0, 1, $0.bindMemory(to: UInt8.self).baseAddress,
                    $0.count)
            }
            guard result == 2 else { return false }
            images.edit(action, result: result)
            return true
        }

        func rename(_ title: String) -> UInt32 {
            guard let entry = library.entry(id) else { return 0 }
            guard entry.title != title else { return unsaved ? 4 : 1 }
            images.invalidateDraft()
            let saved = save { library.update(id, title: title) }
            if let owner = access.owner, let name = library.entry(id)?.name,
                owner.rawSnapshot?.tabsForFolio(id).isEmpty == false
            {
                try? owner.mutate(in: access.window ?? owner.primaryWindowID) { $0.renameFolioTabs(id, title: name) }
            }
            return saved ? 2 : 4
        }

        func flush() -> Bool {
            guard unsaved else { return true }
            if needsSnapshot { return commit() }
            return save { _ = library.retry(id) }
        }

        func detach(clearDecoder: Bool = true) {
            if clearDecoder {
                images.decoder = nil
                images.poster = nil
            }
            images.reset()
            if let surface { aven_folio_detach(surface) }
            surface = nil
            window = nil
            instance = nil
        }

        func paint(
            _ instance: UnsafeMutableRawPointer, _ window: UnsafeMutableRawPointer, width: UInt16, height: UInt16,
            scale: Double
        ) -> Bool {
            guard current, width >= 2, height >= 2, (0.1...8).contains(scale) else {
                detach()
                return false
            }
            if self.window != window || self.instance != instance {
                detach(clearDecoder: false)
                guard let surface = aven_folio_attach(2, instance, window) else { return false }
                self.window = window
                self.instance = instance
                self.surface = surface
            }
            guard let surface,
                aven_folio_event(canvas, FolioSize, Double(width) / scale, Double(height) / scale, 1, nil, 0) != 0,
                fitted || aven_folio_event(canvas, FolioFit, 0, 0, 1, nil, 0) != 0
            else {
                detach(clearDecoder: false)
                return false
            }
            images.prepare(
                canvas: canvas, surface: surface, library: library, id: id,
                width: Double(width) / scale, height: Double(height) / scale)
            guard aven_folio_draw(canvas, surface, width, height, scale) else {
                detach(clearDecoder: false)
                return false
            }
            fitted = true
            return true
        }
    }

    private func folioJSON<T: Encodable>(_ value: T) -> UnsafeMutablePointer<CChar>? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return copyString(String(decoding: data, as: UTF8.self))
    }

    @MainActor
    @c(aven_core_folio_list)
    public func desktopFolioList(_ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?)
        -> UnsafeMutablePointer<CChar>?
    {
        struct Row: Encodable {
            let id: UUID
            let name: String
            let recovery: Bool
            var generation: String?
            var recoveryDate: TimeInterval?
            var recoveryReason: String?
        }
        struct Trashed: Encodable {
            let id: UUID
            let name: String
            let generation: String
        }
        struct Listing: Encodable {
            let rows: [Row]
            let trash: [Trashed]
            let failure: String?
        }
        guard let access = FolioAccess(workspace, child) else { return nil }
        let library = access.folios.library
        let recovered = library.recoveries.map { item in
            Row(
                id: item.id, name: item.entry.name, recovery: true,
                recoveryDate: item.entry.modified.timeIntervalSince1970,
                recoveryReason: library.entry(item.id) != nil
                    ? "missingMedia" : item.incompatible ? "incompatible" : "unreadable"
            )
        }
        let current = library.entries.map {
            Row(id: $0.id, name: $0.name, recovery: false, generation: access.generation($0.id))
        }
        let trash = library.trash.map { Trashed(id: $0.id, name: $0.name, generation: access.generation($0.id)) }
        return folioJSON(Listing(rows: recovered + current, trash: trash, failure: library.failure))
    }

    private enum FolioManagement: Int32 {
        case duplicate = 1
        case trash
        case restore
        case delete

        @MainActor
        func perform(_ id: UUID, in access: FolioAccess) -> [String: String] {
            let folios = access.folios
            let library = folios.library
            let active = self == .duplicate || self == .trash
            let item = active ? library.entry(id) : library.trash.first { $0.id == id }
            guard let item else { return ["error": "stale"] }
            // This local-only client cannot inspect a sealed ownership journal.
            // Unknown status must never authorize a file operation.
            guard (try? library.needsSharingClient(item)) == false else { return ["error": "shared"] }
            let writer = folios.editing[id]?.pane
            if active, writer?.flush() == false { return ["error": "busy"] }
            do {
                switch self {
                case .duplicate:
                    return ["id": try library.duplicate(id).uuidString]
                case .trash:
                    guard let owner = access.owner else { return ["error": "stale"] }
                    if owner.rawSnapshot?.tabsForFolio(id).isEmpty == false {
                        try owner.mutate(
                            in: access.window ?? owner.primaryWindowID,
                            closingFolio: id, beforePublish: { try library.moveToTrash(id) }
                        ) { workspace in
                            for tab in workspace.tabsForFolio(id) {
                                guard workspace.finishClosing(tab, selectNext: true) != nil else {
                                    throw WorkspaceStatus.invalid
                                }
                            }
                        }
                    } else {
                        try library.moveToTrash(id)
                    }
                    folios.editing[id] = nil
                    writer?.detach()
                case .restore:
                    try library.restore(id)
                case .delete:
                    try library.deletePermanently(id, generation: library.generation(id)) {
                        try library.needsSharingClient(item)
                    }
                }
                return ["id": id.uuidString]
            } catch {
                return ["error": "storage"]
            }
        }
    }

    @MainActor
    @c(aven_core_folio_manage)
    public func desktopFolioManage(
        _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ action: Int32,
        _ document: UnsafePointer<CChar>?, _ generation: UnsafePointer<CChar>?
    ) -> UnsafeMutablePointer<CChar>? {
        guard let access = FolioAccess(workspace, child) else { return nil }
        guard let operation = FolioManagement(rawValue: action),
            let document, let text = String(validatingCString: document), let id = UUID(uuidString: text),
            let generation, String(validatingCString: generation) == access.generation(id)
        else { return folioJSON(["error": "stale"]) }
        return folioJSON(operation.perform(id, in: access))
    }

    extension DesktopWorkspace {
        @MainActor
        func folioTabLibrary(in child: UUID?) -> LocalFolioLibrary? {
            guard FolioAccess.allowed(self, child) != nil else { return nil }
            file.folios.library.load()
            return file.folios.library
        }

        @MainActor
        func permitsFolioTab(_ entry: FolioFile, in child: UUID?) -> Bool {
            if let writer = file.folios.editing[entry.id]?.pane,
                writer.access.window != child || !writer.current
            {
                return false
            }
            return (try? file.folios.library.needsSharingClient(entry)) == false
        }

        @MainActor
        fileprivate func prepareFolio(
            _ id: UUID, split: Bool, in child: UUID?, workspace: inout Workspace
        ) throws -> UUID {
            guard !hasPresentedQuickView(in: child), let index = workspace.spaceIndex(workspace.selectedSpaceID),
                let library = folioTabLibrary(in: child), let entry = library.entry(id),
                permitsFolioTab(entry, in: child)
            else { throw WorkspaceStatus.unsupported }
            let space = workspace.spaces[index]
            if split {
                guard !space.tabs.contains(where: { $0.folioID == id && space.visibleTabIDs.contains($0.id) })
                else { throw WorkspaceStatus.invalid }
                try validateSplitMembers(space.visibleTabIDs, in: workspace, space: index)
            }
            guard let target = workspace.spaces[index].prepareFolioTab(entry, split: split),
                workspace.selectTab(target, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
            return target
        }

        @MainActor
        func openFolioTab(_ id: UUID, split: Bool, in child: UUID?) throws -> UUID {
            try mutate(in: child ?? primaryWindowID) {
                try prepareFolio(id, split: split, in: child, workspace: &$0)
            }
        }
    }

    private enum FolioTabAction: Int32 {
        case select, close, closeSelected, open, split, visible, selected, canOpen, canSplit, detach, layout, rotate,
            member, canChangeLayout
    }

    @MainActor
    @c(aven_core_folio_tab)
    public func desktopFolioTab(
        _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ action: Int32,
        _ identifier: UnsafePointer<CChar>?, _ expected: UnsafePointer<CChar>?
    ) -> Bool {
        guard let request = FolioTabAction(rawValue: action),
            let identifier, let text = String(validatingCString: identifier),
            let access = FolioAccess(workspace, child), let owner = access.owner,
            var snapshot = owner.commandSnapshot(in: access.window), let index = snapshot.spaceIndex(access.space)
        else { return false }
        let identifiers = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = identifiers.first, let id = UUID(uuidString: String(first)) else { return false }
        if identifiers.count != 1 {
            guard identifiers.count == 2, request == .open || request == .split,
                identifiers[1] == access.folios.library.generation(id).uuidString
            else { return false }
        }
        let window = access.window ?? owner.primaryWindowID
        do {
            switch request {
            case .open, .split, .canOpen, .canSplit:
                if let expected, String(validatingCString: expected) != access.generation(id) { return false }
                if request == .canOpen || request == .canSplit {
                    _ = try owner.prepareFolio(id, split: request == .canSplit, in: access.window, workspace: &snapshot)
                } else {
                    _ = try owner.openFolioTab(id, split: request == .split, in: access.window)
                }
                return true
            default: break
            }
            let space = snapshot.spaces[index]
            guard let document = space.tabs.first(where: { $0.id == id })?.folioID else { return false }
            switch request {
            case .visible, .selected, .member:
                guard let expected, String(validatingCString: expected) == document.uuidString,
                    request == .member || space.visibleTabIDs.contains(id), access.folios.library.entry(document) != nil
                else { return false }
                if request == .member {
                    guard let writer = access.folios.editing[document]?.pane else { return false }
                    return writer.access.window == access.window && writer.current
                }
                return request != .selected || space.selectedTabID == id
            case .canChangeLayout:
                guard let group = space.activeSplit, group.tabIDs.contains(id) else { return false }
                return SplitLayout.allCases.contains { $0.tileCount == group.tabIDs.count && $0 != group.layout }
            case .close, .closeSelected:
                guard request == .close || space.selectedTabID == id else { return false }
                if let writer = access.folios.editing[document]?.pane {
                    guard writer.access.window == access.window, writer.current, writer.flush() else { return false }
                }
                try owner.closeRegularTab(in: window, tab: id, removePin: false, closingFolio: document)
            case .select:
                if let writer = access.folios.editing[document]?.pane, writer.access.window != access.window {
                    return false
                }
                try owner.mutate(in: window) {
                    guard $0.selectTab(id, visitedAt: Date()) else { throw WorkspaceStatus.invalid }
                }
            case .detach, .layout, .rotate:
                guard let group = space.activeSplit, group.tabIDs.contains(id) else { return false }
                try owner.validateSplitMembers(group.tabIDs, in: snapshot, space: index)
                try owner.mutate(in: window) { current in
                    if request == .detach {
                        _ = try current.applyScopedDesktopSplit(.detach, target: id, layout: "", in: index)
                    } else if request == .rotate {
                        _ = try current.applyScopedDesktopSplit(.rotate, target: group.id, layout: "", in: index)
                    } else {
                        let choices = SplitLayout.allCases.filter { $0.tileCount == group.tabIDs.count }
                        guard let position = choices.firstIndex(of: group.layout), choices.count > 1 else {
                            throw WorkspaceStatus.unsupported
                        }
                        let next = choices[(position + 1) % choices.count]
                        _ = try current.applyScopedDesktopSplit(
                            .layout, target: group.id, layout: next.rawValue, in: index)
                    }
                }
            default: return false
            }
            return true
        } catch {
            return false
        }
    }

    @MainActor
    @c(aven_core_folio_open)
    public func desktopFolioOpen(
        _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ document: UnsafePointer<CChar>?,
        _ recovery: Int32
    ) -> UnsafeMutableRawPointer? {
        let id = document.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
        guard document == nil || id != nil, recovery == 0 || recovery == 1,
            let access = FolioAccess(workspace, child),
            let pane = try? FolioPane(access: access, id: id, recover: recovery == 1)
        else { return nil }
        return Unmanaged.passRetained(pane).toOpaque()
    }

    @MainActor
    @c(aven_core_folio_info)
    public func desktopFolioInfo(_ handle: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>? {
        guard let pane = FolioPane.get(handle), pane.current, let entry = pane.library.entry(pane.id),
            let owner = pane.access.owner, let shortcuts = pane.access.folios.shortcuts(for: owner),
            let bytes = DesktopFolios.bytes(pane.canvas, status: true),
            let status = try? JSONSerialization.jsonObject(with: bytes)
        else { return nil }
        var info: [String: Any] = [
            "id": pane.id.uuidString, "title": entry.title, "name": entry.name,
            "status": status, "unsaved": pane.unsaved, "shortcutsVersion": shortcuts.version,
        ]
        var navigation = [Double](repeating: 0, count: 3)
        if aven_folio_navigation(pane.canvas, &navigation), navigation[0].isFinite, navigation[0] > 0 {
            info["zoom"] = navigation[0]
        }
        var frame = [Double](repeating: 0, count: 5)
        if aven_folio_text_frame(pane.canvas, &frame), frame.allSatisfy(\.isFinite) {
            info["textFrame"] = frame
        }
        // Both fragments are encoder output. Append the cached array without
        // serializing every binding on each status read.
        guard var data = try? JSONSerialization.data(withJSONObject: info), data.last == 0x7D else { return nil }
        data.removeLast()
        data.append(contentsOf: ",\"shortcuts\":".utf8)
        data.append(shortcuts.json)
        data.append(0x7D)
        return copyString(String(decoding: data, as: UTF8.self))
    }

    @MainActor
    @c(aven_core_folio_colors)
    public func desktopFolioColors(
        _ handle: UnsafeMutableRawPointer?, _ rgb: Int32, _ output: UnsafeMutablePointer<UInt32>?, _ capacity: Int
    ) -> Int {
        guard let pane = FolioPane.get(handle), pane.current, let output, capacity >= 8,
            (-1...0xFFFFFF).contains(rgb)
        else { return 0 }
        let colors = pane.library.recentColors(recording: rgb == -1 ? nil : Int(rgb))
        for (index, value) in colors.enumerated() { output[index] = UInt32(value) }
        return colors.count
    }

    @MainActor
    @c(aven_core_folio_edit)
    public func desktopFolioEdit(
        _ handle: UnsafeMutableRawPointer?, _ event: UInt32, _ x: Double, _ y: Double, _ factor: Double,
        _ bytes: UnsafePointer<UInt8>?, _ length: Int
    ) -> UInt32 {
        guard let pane = FolioPane.get(handle), pane.current, length >= 0, length == 0 || bytes != nil
        else { return 0 }
        let action = FolioEvent(rawValue: event)
        // Only validated insertions can stage media and issue local references.
        guard action != FolioMediaChange, action != FolioDropMedia else { return 0 }
        let result = aven_folio_event(pane.canvas, action, x, y, factor, bytes, length)
        pane.images.edit(action, result: result)
        return result == 2 && !pane.commit() ? 4 : result
    }

    @MainActor
    @c(aven_core_folio_set_image_decoder)
    public func desktopFolioSetImageDecoder(
        _ handle: UnsafeMutableRawPointer?, _ decoder: DesktopFolioImageDecoder?
    ) -> Bool {
        guard let pane = FolioPane.get(handle), decoder == nil || pane.current else { return false }
        pane.images.decoder = decoder
        return true
    }

    @MainActor
    @c(aven_core_folio_set_link_poster)
    public func desktopFolioSetLinkPoster(
        _ handle: UnsafeMutableRawPointer?, _ poster: DesktopFolioLinkPoster?
    ) -> Bool {
        guard let pane = FolioPane.get(handle), poster == nil || pane.current else { return false }
        pane.images.poster = poster
        return true
    }

    private func droppedLink(_ raw: UnsafePointer<CChar>?) -> URL? {
        guard let raw, let value = String(validatingCString: raw) else { return nil }
        return FolioLinkCache.droppedURL(value)
    }

    @c(aven_core_folio_link_allowed)
    public func desktopFolioLinkAllowed(_ raw: UnsafePointer<CChar>?) -> Bool {
        droppedLink(raw) != nil
    }

    @c(aven_core_folio_link_is_provider)
    public func desktopFolioLinkIsProvider(_ raw: UnsafePointer<CChar>?) -> Bool {
        guard let url = droppedLink(raw) else { return false }
        return FolioMediaItem.link(url.absoluteString, using: aven_folio_provider) != nil
    }

    @MainActor
    @c(aven_core_folio_insert_link)
    public func desktopFolioInsertLink(
        _ handle: UnsafeMutableRawPointer?, _ raw: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
        _ bytes: UnsafePointer<UInt8>?, _ length: Int, _ x: Double, _ y: Double
    ) -> UInt32 {
        guard let pane = FolioPane.get(handle), pane.current, x.isFinite, y.isFinite,
            let url = droppedLink(raw), (0...FolioLinkCache.byteLimit).contains(length),
            length == 0 || bytes != nil
        else { return 0 }
        if let provider = FolioMediaItem.link(url.absoluteString, using: aven_folio_provider) {
            guard pane.editableMediaDirectory != nil, let record = try? JSONEncoder().encode(provider),
                pane.acceptMedia(record, drop: true, x: x, y: y)
            else { return 0 }
            return pane.commit() ? 2 : 4
        }
        var preview: Data?
        if let bytes, length > 0 {
            let data = Data(bytes: bytes, count: length)
            guard DesktopFolioImages.imageExtension(data) != nil else { return 0 }
            preview = data
        }
        let name = title.flatMap { String(validatingCString: $0) } ?? ""
        let link = FolioLinkCache(url: url, preview: preview, response: nil, mime: nil)
        let accepted = try? pane.library.insertLocalLink(pane.id, link: link, title: name) {
            pane.acceptMedia($0, drop: true, x: x, y: y)
        }
        guard accepted == true else { return 0 }
        return pane.commit() ? 2 : 4
    }

    @MainActor
    @c(aven_core_folio_selected_link)
    public func desktopFolioSelectedLink(_ handle: UnsafeMutableRawPointer?, _ id: UInt32)
        -> UnsafeMutablePointer<CChar>?
    {
        guard let pane = FolioPane.get(handle), let directory = pane.editableMediaDirectory,
            let page = pane.images.selectedLink(id, on: pane.canvas, directory: directory)
        else { return nil }
        return copyString(page.url.absoluteString)
    }

    @MainActor
    @c(aven_core_folio_images_pending)
    public func desktopFolioImagesPending(_ handle: UnsafeMutableRawPointer?) -> Bool {
        guard let pane = FolioPane.get(handle), pane.images.pending else { return false }
        return pane.current
    }

    // Snapshot the destination before the host opens the file or decodes its bytes.
    @MainActor
    @c(aven_core_folio_drop_point)
    public func desktopFolioDropPoint(_ handle: UnsafeMutableRawPointer?, _ point: UnsafeMutablePointer<Double>?)
        -> Bool
    {
        guard let pane = FolioPane.get(handle), pane.current, let point, point[0].isFinite, point[1].isFinite
        else { return false }
        return aven_folio_world(pane.canvas, point)
    }

    @MainActor
    @c(aven_core_folio_insert_image)
    public func desktopFolioInsertImage(
        _ handle: UnsafeMutableRawPointer?, _ bytes: UnsafePointer<UInt8>?, _ length: Int, _ width: UInt32,
        _ height: UInt32, _ drop: Bool, _ x: Double, _ y: Double
    ) -> UInt32 {
        guard let pane = FolioPane.get(handle), pane.current, let bytes, x.isFinite, y.isFinite,
            (1...DesktopFolioImages.byteLimit).contains(length), (1...65535).contains(width),
            (1...65535).contains(height), UInt64(width) * UInt64(height) <= 40_000_000
        else { return 0 }
        let data = Data(bytes: bytes, count: length)
        guard let ext = DesktopFolioImages.imageExtension(data) else { return 0 }
        let accepted = try? pane.library.insertLocalImage(
            pane.id, bytes: data, ext: ext, width: Int(width), height: Int(height)
        ) {
            pane.acceptMedia($0, drop: drop, x: x, y: y)
        }
        guard accepted == true else { return 0 }
        return pane.commit() ? 2 : 4
    }

    @MainActor
    @c(aven_core_folio_begin_image)
    public func desktopFolioBeginImage(
        _ handle: UnsafeMutableRawPointer?, _ id: UInt32, _ context: UnsafeMutableRawPointer?,
        _ receive: DesktopFolioOriginal?, _ frame: UnsafeMutablePointer<AvenFolioImage>?
    ) -> Bool {
        guard let pane = FolioPane.get(handle), let directory = pane.editableMediaDirectory, let receive, let frame,
            let original = pane.images.begin(
                id, on: pane.canvas, directory: directory, context: context, receive: receive)
        else { return false }
        frame.pointee = original
        return true
    }

    @MainActor
    @c(aven_core_folio_finish_image)
    public func desktopFolioFinishImage(
        _ handle: UnsafeMutableRawPointer?, _ id: UInt32, _ frame: UnsafePointer<AvenFolioImage>?
    ) -> UInt32 {
        guard let pane = FolioPane.get(handle) else { return 0 }
        guard let directory = pane.editableMediaDirectory else {
            pane.images.invalidateDraft()
            return 0
        }
        let result = pane.images.finish(id, on: pane.canvas, directory: directory, frame: frame?.pointee)
        return result == 2 && !pane.commit() ? 4 : result
    }

    // Mirror the platform text client into Canvas without storing preedit text.
    // A FolioPane is never passed directly to a raw Canvas ABI.
    @MainActor
    @c(aven_core_folio_input)
    public func desktopFolioInput(
        _ handle: UnsafeMutableRawPointer?, _ ranges: UnsafePointer<Int>?, _ bytes: UnsafePointer<UInt8>?,
        _ length: Int, _ reveal: Bool, _ upstream: Bool
    ) -> Bool {
        guard let pane = FolioPane.get(handle), pane.current, let ranges,
            ranges[0] >= 0, ranges[0] <= ranges[1], ranges[2] >= 0, ranges[2] <= ranges[3],
            length >= 0, length == 0 || bytes != nil
        else { return false }
        return aven_folio_input(pane.canvas, ranges, bytes, length, reveal, upstream)
    }

    @MainActor
    @c(aven_core_folio_caret)
    public func desktopFolioCaret(_ handle: UnsafeMutableRawPointer?, _ rect: UnsafeMutablePointer<Double>?) -> Bool {
        guard let pane = FolioPane.get(handle), pane.current, let rect else { return false }
        return aven_folio_caret(pane.canvas, rect)
    }

    @MainActor
    @c(aven_core_folio_text_hit)
    public func desktopFolioTextHit(
        _ handle: UnsafeMutableRawPointer?, _ x: Double, _ y: Double, _ clicks: Int,
        _ result: UnsafeMutablePointer<Int>?
    ) -> Bool {
        guard let pane = FolioPane.get(handle), pane.current, let result,
            x.isFinite, y.isFinite, (1...3).contains(clicks)
        else { return false }
        return aven_folio_text_hit(pane.canvas, x, y, clicks, result)
    }

    @MainActor
    @c(aven_core_folio_rename)
    public func desktopFolioRename(_ handle: UnsafeMutableRawPointer?, _ title: UnsafePointer<CChar>?) -> UInt32 {
        guard let pane = FolioPane.get(handle), pane.current,
            let title = title.flatMap({ String(validatingCString: $0) })
        else { return 0 }
        return pane.rename(title)
    }

    @MainActor
    @c(aven_core_folio_paint_windows)
    public func desktopFolioPaintWindows(
        _ handle: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ window: UnsafeMutableRawPointer?,
        _ width: UInt16, _ height: UInt16, _ scale: Double
    ) -> Int32 {
        guard let pane = FolioPane.get(handle) else { return 0 }
        guard let instance, let window else {
            pane.detach()
            return 0
        }
        return pane.paint(instance, window, width: width, height: height, scale: scale) ? 1 : 0
    }

    @MainActor
    @c(aven_core_folio_detach)
    public func desktopFolioDetach(_ handle: UnsafeMutableRawPointer?) {
        FolioPane.get(handle)?.detach()
    }

    @MainActor
    @c(aven_core_folio_flush)
    public func desktopFolioFlush(_ handle: UnsafeMutableRawPointer?) -> Int32 {
        FolioPane.get(handle)?.flush() == true ? 1 : 0
    }

    @MainActor
    @c(aven_core_folio_close)
    public func desktopFolioClose(_ handle: UnsafeMutableRawPointer?) -> Int32 {
        guard let handle, let pane = FolioPane.get(handle) else { return 0 }
        pane.images.invalidateDraft()
        pane.images.decoder = nil
        pane.images.poster = nil
        guard pane.flush() else { return 0 }
        pane.detach()
        aven_folio_close(pane.canvas)
        if pane.registered { pane.access.folios.editing[pane.id] = nil }
        Unmanaged<FolioPane>.fromOpaque(handle).release()
        return 1
    }
#endif
