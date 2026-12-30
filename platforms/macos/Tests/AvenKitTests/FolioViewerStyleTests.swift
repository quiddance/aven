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
            #if AVEN_FOLIO_DISTRIBUTION
                let hosts = [try XCTUnwrap(FolioEndpoints.viewer?.host)]
                let other = "unrelated.invalid"
            #else
                let hosts = ["aven.space", "127.0.0.1"]
                let other = "example.com"
            #endif
            for host in hosts {
                let css = try XCTUnwrap(engine.transparencyOverrides[host])
                XCTAssertTrue(css.contains("[data-aven-folio-viewer] #aven-folio-download"))
                XCTAssertTrue(css.contains("[data-aven-folio-viewer] { --aven-online-v1: 1"))
                XCTAssertTrue(engine.opaqueStyleHosts.contains(host))
            }
            XCTAssertFalse(engine.transparencyOverrides[other]?.contains("aven-folio-download") == true)
            XCTAssertFalse(engine.transparencyOverrides[other]?.contains("--aven-online-v1") == true)
        }
    }
#endif
