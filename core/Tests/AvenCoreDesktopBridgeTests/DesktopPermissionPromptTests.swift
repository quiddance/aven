import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPermissionPromptTests: XCTestCase {
    private typealias Prompt = DesktopPermissionPrompt

    private final class Host {
        var request: Prompt.Request
        var available = true
        lazy var binding = Prompt(window: request.scope.page.window) { [weak self] in
            guard let self, self.available else { return nil }
            return self.request
        }

        init() {
            let page = DesktopPageNavigation.Identity(
                window: UUID(), tab: UUID(), profile: UUID(), page: UUID(), document: UUID(), epoch: UUID())
            request = Prompt.Request(
                scope: .init(page: page, generation: UUID()), quiet: false, allowsOnce: true,
                eligible: true, visible: false, canDecide: true)
        }
    }

    func testQuietOpenRequiresEligibilityAndActualPresentation() throws {
        let host = Host()
        host.request.quiet = true
        host.request.eligible = false
        let binding = host.binding
        let hidden = try XCTUnwrap(binding.refresh())
        XCTAssertFalse(hidden.present)
        XCTAssertNil(binding.open(hidden.token))
        host.request.eligible = true
        let quiet = try XCTUnwrap(binding.refresh())
        XCTAssertFalse(quiet.present)
        let open = try XCTUnwrap(binding.open(quiet.token))
        XCTAssertTrue(open.present)
        XCTAssertFalse(open.canDecide)
        XCTAssertNil(binding.resolve(.allow, token: open.token) { XCTFail() })
        host.request.visible = true
        let shown = try XCTUnwrap(binding.refresh())
        XCTAssertTrue(shown.canDecide)
        XCTAssertEqual(
            binding.resolve(.allowOnce, token: shown.token) { host.request.visible = false },
            .init(scope: host.request.scope, decision: .allowOnce))
        XCTAssertFalse(try XCTUnwrap(binding.refresh()).present)
        XCTAssertNil(binding.resolve(.dismiss, token: shown.token) { XCTFail() })
    }

    func testDelayAndOnceCapabilityDoNotBlockDismissal() throws {
        let host = Host()
        host.request.visible = true
        host.request.allowsOnce = false
        let binding = host.binding
        let first = try XCTUnwrap(binding.refresh())
        XCTAssertFalse(first.allowsOnce)
        XCTAssertNil(binding.resolve(.allowOnce, token: first.token) { XCTFail() })
        host.request.canDecide = false
        for decision in [Prompt.Decision.allow, .block] {
            let early = try XCTUnwrap(binding.refresh())
            XCTAssertFalse(early.canDecide)
            XCTAssertNil(binding.resolve(decision, token: early.token) { XCTFail() })
        }
        let dismiss = try XCTUnwrap(binding.refresh())
        XCTAssertEqual(
            binding.resolve(.dismiss, token: dismiss.token) { host.request.visible = false }?.decision, .dismiss)
    }

    func testDismissalSurvivesDelayBeforeAndDuringClose() throws {
        for beforeClose in [false, true] {
            let host = Host()
            host.request.visible = true
            host.request.canDecide = false
            let binding = host.binding
            let early = try XCTUnwrap(binding.refresh())
            host.request.canDecide = beforeClose
            let target = binding.resolve(.dismiss, token: early.token) {
                host.request.canDecide = true
                host.request.visible = false
            }
            XCTAssertEqual(target, .init(scope: host.request.scope, decision: .dismiss))
        }
    }

    func testNamedChoicesRoundTripOnlyForSameEligibleOwner() throws {
        for decision in [Prompt.Decision.allow, .allowOnce, .block, .dismiss] {
            let host = Host()
            host.request.visible = true
            let binding = host.binding
            let first = try XCTUnwrap(binding.refresh())
            XCTAssertNil(
                binding.resolve(decision, token: first.token) {
                    host.request.visible = false
                    host.request.eligible = false
                })
            host.request.visible = true
            host.request.eligible = true
            let retry = try XCTUnwrap(binding.refresh())
            let target = binding.resolve(decision, token: retry.token) { host.request.visible = false }
            XCTAssertEqual(target, .init(scope: host.request.scope, decision: decision))
        }
    }

    func testReadAndCloseMustStillMatch() throws {
        let host = Host()
        let binding = host.binding
        host.request.visible = true
        let old = try XCTUnwrap(binding.refresh())
        let latest = try XCTUnwrap(binding.refresh())
        XCTAssertNil(binding.resolve(.block, token: old.token) { XCTFail() })
        host.request.eligible = false
        XCTAssertNil(binding.resolve(.allow, token: latest.token) { XCTFail() })
        XCTAssertFalse(try XCTUnwrap(binding.refresh()).present)
        host.request.eligible = true
        let visible = try XCTUnwrap(binding.refresh())
        XCTAssertNil(binding.resolve(.allow, token: visible.token) {})
        let retry = try XCTUnwrap(binding.refresh())
        XCTAssertNil(
            binding.resolve(.block, token: retry.token) {
                XCTAssertNil(binding.refresh())
                XCTAssertNil(binding.resolve(.dismiss, token: retry.token) { XCTFail() })
                host.available = false
            })
        XCTAssertNil(binding.refresh())
    }

    func testReplacementDuringCloseCannotInheritReplyOrOpenState() throws {
        let host = Host()
        let binding = host.binding
        host.request.quiet = true
        let initial = try XCTUnwrap(binding.refresh())
        XCTAssertTrue(try XCTUnwrap(binding.open(initial.token)).present)
        host.request.visible = true
        let shown = try XCTUnwrap(binding.refresh())
        let page = host.request.scope.page
        XCTAssertNil(
            binding.resolve(.allow, token: shown.token) {
                host.request = .init(
                    scope: .init(page: page, generation: UUID()), quiet: true,
                    allowsOnce: true, eligible: true, visible: false, canDecide: true)
            })
        XCTAssertFalse(try XCTUnwrap(binding.refresh()).present)
        host.request = Host().request
        XCTAssertNil(binding.refresh())
    }

    func testRetireWinsDuringEveryReadAndClose() throws {
        for phase in 1...4 {
            let host = Host()
            host.request.visible = true
            var calls = 0
            weak var weakBinding: Prompt?
            let binding = Prompt(window: host.request.scope.page.window) {
                calls += 1
                if calls == phase { weakBinding?.retire() }
                return host.request
            }
            weakBinding = binding
            let first = binding.refresh()
            if phase == 1 {
                XCTAssertNil(first)
            } else {
                let token = try XCTUnwrap(first).token
                XCTAssertNil(
                    binding.resolve(.allow, token: token) {
                        XCTAssertNotEqual(phase, 2)
                        host.request.visible = false
                        if phase == 4 { binding.retire() }
                    })
            }
            let reads = calls
            XCTAssertNil(binding.refresh())
            XCTAssertEqual(calls, reads)
        }
    }

    func testInvalidatedGenerationsCannotReturn() throws {
        let host = Host()
        let binding = host.binding
        let first = host.request
        XCTAssertNotNil(binding.refresh())
        host.available = false
        XCTAssertNil(binding.refresh())
        host.available = true
        XCTAssertNil(binding.refresh())
        host.request = .init(
            scope: .init(page: first.scope.page, generation: UUID()), quiet: false,
            allowsOnce: true, eligible: true, visible: true, canDecide: true)
        let second = try XCTUnwrap(binding.refresh())
        XCTAssertTrue(second.present)
        host.request = first
        XCTAssertNil(binding.resolve(.allow, token: second.token) { XCTFail() })
        XCTAssertNil(binding.refresh())
    }

    func testNativeDelayCanEndWithoutReplacingTheRequest() throws {
        let host = Host()
        let binding = host.binding
        host.request.visible = true
        host.request.canDecide = false
        let early = try XCTUnwrap(binding.refresh())
        host.request.canDecide = true
        XCTAssertNil(binding.resolve(.block, token: early.token) { XCTFail() })
        let ready = try XCTUnwrap(binding.refresh())
        XCTAssertEqual(binding.resolve(.block, token: ready.token) { host.request.visible = false }?.decision, .block)
    }
}
