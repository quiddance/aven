import Foundation
import XCTest

@testable import AvenCore

final class DiagnosticReportTests: XCTestCase {
    func testEveryPlatformRequiresOSAndReleaseWithClosedCodes() throws {
        for platform in [DiagnosticReport.Platform.macOS, .windows, .linux] {
            for code in DiagnosticReport.Code.allCases {
                let report = try XCTUnwrap(
                    DiagnosticReport(platform: platform, osVersion: "15.2.0", version: "1.2.34", code: code))
                let body = try report.body()
                XCTAssertEqual(
                    String(decoding: body, as: UTF8.self),
                    #"{"code":"\#(code.rawValue)","osVersion":"15.2.0","platform":"\#(platform.rawValue)","version":"1.2.34"}"#
                )
            }
        }
    }

    func testVersionCannotCarryPathsOrFreeText() {
        for invalid in ["", "1.0", "1.0.0.0", "1..2", "1.0.0\n", "1.2.3-private", "123456.2.3", "١.٢.٣", "/Users/a"] {
            XCTAssertNil(DiagnosticReport(platform: .macOS, osVersion: invalid, version: "1.0.0", code: .install))
            XCTAssertNil(DiagnosticReport(platform: .macOS, osVersion: "15.2.0", version: invalid, code: .install))
        }
    }
}
