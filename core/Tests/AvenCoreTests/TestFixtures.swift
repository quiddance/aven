import Foundation

func testFixtureData(_ name: String = "arc-import-sidebar.json") throws -> Data {
    // Cross-built tests execute in a VM where the compiler's source path does not exist.
    let directory =
        ProcessInfo.processInfo.environment["AVEN_TEST_FIXTURES"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../tools/fixtures")
    return try Data(contentsOf: directory.appendingPathComponent(name).standardizedFileURL)
}
