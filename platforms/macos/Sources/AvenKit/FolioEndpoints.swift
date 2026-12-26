#if AVEN_FOLIO_SHARING
    import Foundation
    #if AVEN_FOLIO_DISTRIBUTION
        import CAvenFolioOwner
    #elseif !DEBUG
        #error("Local Folio sharing is available only in Debug builds")
    #endif

    public enum FolioEndpoints {
        #if AVEN_FOLIO_DISTRIBUTION
            public static let viewer = URL(string: String(cString: aven_folio_viewer_origin_v1()))
            public static let live = URL(string: String(cString: aven_folio_owner_origin_v1()))
        #else
            public static let viewer = URL(string: "http://127.0.0.1:29480")
        #endif
    }
#endif
