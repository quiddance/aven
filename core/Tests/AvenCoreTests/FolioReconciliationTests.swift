import Foundation
import XCTest

@testable import AvenCore

final class FolioReconciliationTests: XCTestCase {
    func testOwnerChangesAndInterruptedHydration() {
        let base = Data([1])
        let edit = Data([2])
        func plan(_ revision: Int, _ local: Data, _ remote: Data) -> FolioReconciliation {
            .decide(baseRevision: 4, remoteRevision: revision, base: base, local: local, remote: remote)
        }
        XCTAssertEqual(plan(3, base, edit), .conflict)
        XCTAssertEqual(plan(4, edit, edit), .conflict)
        XCTAssertEqual(plan(4, edit, base), .upload)
        XCTAssertEqual(plan(5, base, edit), .install)
        XCTAssertEqual(plan(5, edit, edit), .unchanged)
        XCTAssertEqual(plan(6, edit, Data([3])), .merge)
    }

    func testInstallRecoveryRequiresEvidence() {
        let date = Date()
        let pending = FolioReconciliation.Install(
            revision: 3, head: Data([1]), original: Data([2]), modified: date, replacement: Data([3]))
        XCTAssertEqual(pending.result(local: Data([3]), modified: date), .installed)
        XCTAssertEqual(pending.result(local: Data([2]), modified: date), .original)
        XCTAssertEqual(pending.result(local: Data([2]), modified: date.addingTimeInterval(1)), .conflict)
        XCTAssertEqual(pending.result(local: Data([4]), modified: date), .conflict)
    }

    func testOnlySavedActivePublicationsCanSync() {
        for revision in [0, 1] {
            for withdrawing in [false, true] {
                for saved in [false, true] {
                    XCTAssertEqual(
                        FolioReconciliation.canSync(revision: revision, withdrawing: withdrawing, saved: saved),
                        revision == 1 && !withdrawing && saved)
                }
            }
        }
    }
}
