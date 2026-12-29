#if AVEN_DESKTOP_FOLIO && AVEN_FOLIO_RASTER && os(Windows)
    import CAvenFolio

    /// The raster build links the same Rust draft editor as the macOS inspector.
    @c(aven_core_folio_image_step)
    public func desktopFolioImageStep(
        _ frame: UnsafeMutablePointer<AvenFolioImage>?, _ width: UInt32, _ height: UInt32,
        _ locked: UnsafeMutablePointer<Bool>?, _ command: UInt32, _ x: Double, _ y: Double
    ) -> Bool {
        aven_folio_image_step(frame, width, height, locked, command, x, y)
    }
#endif
