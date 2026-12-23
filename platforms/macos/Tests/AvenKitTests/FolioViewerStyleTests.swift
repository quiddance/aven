#if AVEN_FOLIO_SHARING && DEBUG
    import XCTest
    @testable import AvenKit

    @MainActor
    final class FolioViewerStyleTests: XCTestCase {
        func testViewerSuppressesOnlyTheFolioDownloadLink() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let engine = TestEngine()
            let store = AvenStore(
                engine: engine, stateURL: root.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
            defer { store.shutdown() }
            for host in ["aven.space", "127.0.0.1"] {
                let css = try XCTUnwrap(engine.transparencyOverrides[host])
                XCTAssertTrue(css.contains("[data-aven-folio-viewer] #aven-folio-download"))
                XCTAssertTrue(engine.opaqueStyleHosts.contains(host))
            }
            XCTAssertFalse(engine.transparencyOverrides["example.com"]?.contains("aven-folio-download") == true)
        }
    }
#endif
