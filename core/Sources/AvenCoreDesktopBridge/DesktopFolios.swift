#if AVEN_DESKTOP_FOLIO
    import AvenCore
    import CAvenFolio
    import Foundation

    /// One writer per local document. A second window can edit a different document.
    @MainActor
    final class DesktopFolios {
        let library: LocalFolioLibrary
        var editing = Set<UUID>()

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

        init?(_ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?) {
            guard let workspace else { return nil }
            let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
            let window = child.flatMap(owner.regularWindow(for:))?.id
            guard child == nil || window != nil, let space = Self.allowed(owner, window) else { return nil }
            self.owner = owner
            self.window = window
            self.space = space
            accessRevision = owner.protectedAccessRevision
            folios = owner.file.folios
            folios.library.load()
        }

        private static func allowed(_ owner: DesktopWorkspace, _ window: UUID?) -> UUID? {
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
        var unsaved: Bool { needsSnapshot || library.unsaved.contains(id) }
        private var surface: OpaquePointer?
        private var window: UnsafeMutableRawPointer?
        private var instance: UnsafeMutableRawPointer?
        private var fitted = false

        var library: LocalFolioLibrary { access.folios.library }

        init?(access: FolioAccess, id: UUID?, recover: Bool) throws {
            self.access = access
            let library = access.folios.library
            if let id {
                let target = try recover ? library.recover(id) : id
                guard !access.folios.editing.contains(target), let entry = library.entry(target),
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
            access.folios.editing.insert(self.id)
        }

        static func get(_ handle: UnsafeMutableRawPointer?) -> FolioPane? {
            handle.map { Unmanaged<FolioPane>.fromOpaque($0).takeUnretainedValue() }
        }

        // A failed write alone keeps the exclusive file lock. Retrying an accepted edit
        // never keeps the browser session, its windows or their access rights alive.
        private func save(_ update: () -> Void) -> Bool {
            guard let file = retryFile ?? access.owner?.file else { return false }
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

        func rename(_ title: String) -> UInt32 {
            guard let entry = library.entry(id) else { return 0 }
            guard entry.title != title else { return unsaved ? 4 : 1 }
            return save { library.update(id, title: title) } ? 2 : 4
        }

        func flush() -> Bool {
            guard unsaved else { return true }
            if needsSnapshot { return commit() }
            return save { _ = library.retry(id) }
        }

        func detach() {
            if let surface { aven_folio_detach(surface) }
            surface = nil
            window = nil
            instance = nil
        }

        func paint(
            _ instance: UnsafeMutableRawPointer, _ window: UnsafeMutableRawPointer, width: UInt16, height: UInt16,
            scale: Double
        ) -> Bool {
            guard access.current, width >= 2, height >= 2, (0.1...8).contains(scale) else {
                detach()
                return false
            }
            if self.window != window || self.instance != instance {
                detach()
                guard let surface = aven_folio_attach(2, instance, window) else { return false }
                self.window = window
                self.instance = instance
                self.surface = surface
            }
            guard let surface,
                aven_folio_event(canvas, FolioSize, Double(width) / scale, Double(height) / scale, 1, nil, 0) != 0,
                fitted || aven_folio_event(canvas, FolioFit, 0, 0, 1, nil, 0) != 0,
                aven_folio_draw(canvas, surface, width, height, scale)
            else {
                detach()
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
        }
        struct Listing: Encodable {
            let rows: [Row]
            let failure: String?
        }
        guard let access = FolioAccess(workspace, child) else { return nil }
        let library = access.folios.library
        let recovered = library.recoveries.map { Row(id: $0.id, name: $0.entry.name, recovery: true) }
        let current = library.entries.map { Row(id: $0.id, name: $0.name, recovery: false) }
        return folioJSON(Listing(rows: recovered + current, failure: library.failure))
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
        guard let pane = FolioPane.get(handle), pane.access.current, let entry = pane.library.entry(pane.id),
            let bytes = DesktopFolios.bytes(pane.canvas, status: true),
            let status = try? JSONSerialization.jsonObject(with: bytes)
        else { return nil }
        let info: [String: Any] = [
            "id": pane.id.uuidString, "title": entry.title, "status": status, "unsaved": pane.unsaved,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: info) else { return nil }
        return copyString(String(decoding: data, as: UTF8.self))
    }

    @MainActor
    @c(aven_core_folio_edit)
    public func desktopFolioEdit(
        _ handle: UnsafeMutableRawPointer?, _ event: UInt32, _ x: Double, _ y: Double, _ factor: Double,
        _ bytes: UnsafePointer<UInt8>?, _ length: Int
    ) -> UInt32 {
        guard let pane = FolioPane.get(handle), pane.access.current, length >= 0, length == 0 || bytes != nil
        else { return 0 }
        let action = FolioEvent(rawValue: event)
        // No media insertion until the host can stage referenced files in the Library.
        guard action != FolioMediaChange, action != FolioDropMedia else { return 0 }
        let result = aven_folio_event(pane.canvas, action, x, y, factor, bytes, length)
        return result == 2 && !pane.commit() ? 4 : result
    }

    @MainActor
    @c(aven_core_folio_rename)
    public func desktopFolioRename(_ handle: UnsafeMutableRawPointer?, _ title: UnsafePointer<CChar>?) -> UInt32 {
        guard let pane = FolioPane.get(handle), pane.access.current,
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
        guard let handle, let pane = FolioPane.get(handle), pane.flush() else { return 0 }
        pane.detach()
        aven_folio_close(pane.canvas)
        pane.access.folios.editing.remove(pane.id)
        Unmanaged<FolioPane>.fromOpaque(handle).release()
        return 1
    }
#endif
