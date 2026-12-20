import AvenCore
import XCTest

@testable import AvenKit

final class DiagnosticStackTests: XCTestCase {
    private let image = DiagnosticImage(build: UUID(), base: 0x100000000, text: 1024..<4096)

    func testOnlyRelativeOffsetsInsideTheLoadedAvenCodeAreRetained() throws {
        let addresses = [0, 1023, 1024, 3000, 4095, 4096, 9000].map { NSNumber(value: image.base + UInt($0)) }
        let trace = try XCTUnwrap(image.stack(addresses: [0, 1] + addresses))
        XCTAssertEqual(trace.build, image.build)
        XCTAssertEqual(trace.offsets, [1024, 3000, 4095])
        XCTAssertEqual(image.stack(addresses: Array(repeating: addresses[2], count: 100))?.offsets.count, 6)
        XCTAssertNil(image.stack(addresses: [0, 1, 1234]))
        XCTAssertNil(
            DiagnosticReport(platform: .macOS, osVersion: "15.2.0", version: "1.0.0", code: .install, stack: trace))
        XCTAssertNil(
            DiagnosticReport(
                platform: .macOS, osVersion: "15.2.0", version: "1.0.0", code: .crashTrap, repeatBand: .few))
        XCTAssertNil(DiagnosticReport.Stack(build: UUID(), offsets: [UInt32.max]))
    }

    func testMetricKitUsesOnlyTheAttributedChainAndExactBuild() throws {
        func frame(_ offset: Int, name: String = "AvenUI.dylib", id: UUID? = nil, next: [String: Any]? = nil)
            -> [String: Any]
        {
            [
                "binaryName": name, "binaryUUID": (id ?? image.build).uuidString,
                "address": 999999999, "offsetIntoBinaryTextSegment": offset, "sampleCount": 700,
                "subFrames": next.map { [$0] } ?? [],
            ]
        }
        let other = frame(1200, name: "other.dylib", next: frame(1300, id: UUID(), next: frame(1400)))
        let thread: [String: Any] = ["threadAttributed": true, "callStackRootFrames": [frame(1100, next: other)]]
        let skipped: [String: Any] = ["threadAttributed": false, "callStackRootFrames": [frame(1500)]]
        func parse(_ threads: [[String: Any]]) throws -> DiagnosticReport.Stack? {
            let data = try JSONSerialization.data(withJSONObject: ["callStackTree": ["callStacks": threads]])
            return image.crashStack(data)
        }
        XCTAssertEqual(try parse([skipped, thread])?.offsets, [1100, 1400])
        XCTAssertNil(try parse([skipped]))
        XCTAssertNil(try parse([thread, thread]))
        XCTAssertNil(try parse([["threadAttributed": true, "callStackRootFrames": [frame(5000)]]]))
        XCTAssertNil(image.crashStack(Data("invalid".utf8)))
    }

    func testRepeatBandsNeverExposePreciseCounts() {
        XCTAssertNil(DiagnosticReport.RepeatBand(failures: 1))
        XCTAssertEqual(DiagnosticReport.RepeatBand(failures: 2), .few)
        XCTAssertEqual(DiagnosticReport.RepeatBand(failures: 9), .few)
        XCTAssertEqual(DiagnosticReport.RepeatBand(failures: 10), .many)
        XCTAssertEqual(DiagnosticReport.RepeatBand(failures: 99), .many)
        XCTAssertEqual(DiagnosticReport.RepeatBand(failures: 100), .continuous)
    }
}
