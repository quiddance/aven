import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopDeviceCaptureTests: XCTestCase {
    private final class Fixture {
        var bits: [String: Int32] = [:]
        var rows: [(String, UInt64, String, String)] = []
        var document: StaticString = "first"

        func visit(_ owner: DesktopWorkspace, child: OpaquePointer? = nil) -> Int32 {
            rows = []
            return visitDesktopDeviceCaptures(
                Unmanaged.passUnretained(owner).toOpaque(), child, Unmanaged.passUnretained(self).toOpaque(),
                { context, id, document, url in
                    guard let context else { return 0 }
                    let fixture = Unmanaged<Fixture>.fromOpaque(context).takeUnretainedValue()
                    let address: StaticString = "https://call.example.test/room"
                    document.pointee = UnsafeRawPointer(fixture.document.utf8Start).assumingMemoryBound(to: CChar.self)
                    url.pointee = UnsafeRawPointer(address.utf8Start).assumingMemoryBound(to: CChar.self)
                    return fixture.bits[String(cString: id)] ?? 0
                },
                { context, id, ticket, _, host, devices, _ in
                    guard let context else { return }
                    let fixture = Unmanaged<Fixture>.fromOpaque(context).takeUnretainedValue()
                    fixture.rows.append((String(cString: id), ticket, String(cString: host), String(cString: devices)))
                })
        }
    }

    func testLiveOrderWindowAndDocumentOwnership() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://saved.example.test"))
        let tabs = (0..<3).map { _ in AvenTab(url: url) }
        let ids = tabs.map { $0.id.uuidString }
        workspace.spaces[0].tabs = Array(tabs.prefix(2))
        workspace.spaces[0].selectedTabID = tabs[1].id
        var other = AvenSpace(name: "Other", profileID: workspace.spaces[0].profileID)
        other.tabs = [tabs[2]]
        other.selectedTabID = tabs[2].id
        workspace.spaces.append(other)
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let engine = Fixture()
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        XCTAssertTrue(engine.rows.isEmpty)
        engine.bits = [ids[2]: 2, ids[0]: 3, ids[1]: 4]
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        XCTAssertEqual(engine.rows.map(\.0), [ids[0], ids[2]])
        XCTAssertEqual(engine.rows.map(\.2), ["call.example.test", "call.example.test"])
        XCTAssertEqual(engine.rows.map(\.3), ["Camera and microphone", "Microphone"])
        let original = try XCTUnwrap(engine.rows.first?.1)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let handle = OpaquePointer(Unmanaged.passUnretained(child).toOpaque())
        XCTAssertEqual(engine.visit(owner, child: handle), WorkspaceStatus.ok.rawValue)
        XCTAssertNotEqual(engine.rows.first?.1, original)
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        XCTAssertEqual(engine.rows.first?.1, original)
        engine.document = "reload"
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        let reload = try XCTUnwrap(engine.rows.first?.1)
        XCTAssertNotEqual(reload, original)
        engine.bits[ids[0]] = 1
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        let camera = try XCTUnwrap(engine.rows.first?.1)
        XCTAssertNotEqual(camera, reload)
        engine.bits.removeAll()
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        XCTAssertTrue(engine.rows.isEmpty)
        engine.bits[ids[0]] = 1
        XCTAssertEqual(engine.visit(owner), WorkspaceStatus.ok.rawValue)
        XCTAssertNotEqual(engine.rows.first?.1, camera)
        XCTAssertEqual(owner.snapshot?.selectedSpaceID, workspace.selectedSpaceID)
        let saved = folder.appendingPathComponent("restart.json")
        try FileManager.default.copyItem(at: path, to: saved)
        let restart = try DesktopWorkspace(path: saved.path)
        XCTAssertEqual(engine.visit(restart, child: handle), WorkspaceStatus.invalid.rawValue)
        XCTAssertTrue(engine.rows.isEmpty)
        let empty = Fixture()
        XCTAssertEqual(empty.visit(restart), WorkspaceStatus.ok.rawValue)
        XCTAssertTrue(empty.rows.isEmpty)
    }
}
