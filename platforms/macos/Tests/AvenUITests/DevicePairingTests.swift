#if DEBUG
    import AvenCore
    import Foundation
    import Testing
    @testable import AvenUI

    @MainActor
    struct DevicePairingTests {
        private static let link = "aven://pair/v1#ZXhhbXBsZQ." + String(repeating: "a", count: 43) + ".1900000000"
        private final class Attempt: PairingAttempt {
            var send: (@MainActor (PairingEvent, Duration) -> Void)?
            var answers: [String] = []
            var releases = 0
            func start(_ receive: @escaping @MainActor (PairingEvent, Duration) -> Void) { send = receive }
            func reply(_ answer: PairingReply) {
                switch answer {
                case .approve(let id): answers.append(id)
                case .code(let digits): answers.append(digits)
                }
            }
            func close() { releases += 1 }
        }
        private struct Provider: ManagedPairingProvider {
            let attempt: Attempt
            let rights: Int
            var availability: ManagedServiceStatus { .inactive }
            func makePairing(_ request: PairingRequest, sharing: ManagedDeviceInfo?) throws -> any PairingAttempt {
                attempt
            }
            func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
                if case .inspect = operation { return .empty }
                if case .refresh = operation { return .connected(try Self.member(rights)) }
                return .saved
            }
            static func member(_ rights: Int) throws -> ManagedMembership {
                let device = ManagedDevice(id: "local", rights: rights)
                return try ManagedMembership(
                    current: device, devices: [device, ManagedDevice(id: "admin", rights: 7)],
                    revision: 2, generation: 1, service: "fixture", active: true,
                    checkpoint: ManagedCheckpoint(identity: "fixture", head: "head"))
            }
        }
        private func flow(_ job: Attempt, guest: Bool = false) throws -> DevicePairing {
            DevicePairing(
                provider: Provider(attempt: job, rights: 7), host: guest ? nil : try Provider.member(7),
                isCurrent: { true })
        }

        @Test func oneExplicitApprovalForTheRequestedDevice() throws {
            let job = Attempt()
            let pair = try flow(job)
            pair.invite(mobile: false)
            job.send?(.invitation(Self.link), .seconds(78))
            job.send?(.displayCode("01234567"), .seconds(110))
            #expect(pair.step == .displayCode("01234567"))
            #expect(pair.seconds <= 78 && pair.seconds > 0)
            let info = try ManagedDeviceInfo(name: "Work laptop", model: "MacBook Air", platform: "macOS")
            job.send?(.approve(deviceID: "one", info: info), .seconds(30))
            #expect(pair.peerInfo == info)
            pair.approve("two")
            #expect(job.answers.isEmpty)
            pair.approve("one")
            pair.approve("one")
            #expect(job.answers == ["one"])
            job.send?(.paired, .zero)
            #expect(pair.peerInfo == nil)
            #expect(pair.step == .ended(.paired))
            #expect(job.releases == 1)
        }

        @Test func guestSendsOnlyEightASCIIDigitsOncePerPrompt() throws {
            let job = Attempt()
            let pair = try flow(job, guest: true)
            for value in ["https://example.invalid", Self.link + "?extra", "aven://pair/v1#...", ""] {
                pair.input = value
                pair.submit()
                #expect(pair.step == .join)
            }
            pair.input = Self.link
            pair.submit()
            job.send?(.enterCode, .seconds(20))
            for value in ["0102 0304", "1234567", "123456789", "１２３４５６７８", "abcdef01"] {
                pair.input = value
                pair.submit()
                #expect(!pair.canSubmit)
            }
            pair.input = "00123456"
            pair.submit()
            pair.submit()
            #expect(pair.input.isEmpty)
            #expect(job.answers == ["00123456"])
            job.send?(.awaitingApproval, .seconds(10))
            pair.interrupt()
            job.send?(.paired, .seconds(9))
            #expect(pair.step == .ended(.uncertain))
            #expect(job.releases == 1)
        }

        @Test func retryKeepsJobAndOriginalDeadline() throws {
            let job = Attempt()
            let pair = try flow(job, guest: true)
            pair.input = Self.link
            pair.submit()
            job.send?(.enterCode, .seconds(20))
            for typo in ["00123455", "00123454"] {
                pair.input = typo
                pair.submit()
                #expect(pair.step == .verifying && !pair.codeRejected)
                job.send?(.invalidCode, .seconds(120))
                #expect(pair.step == .enterCode && pair.codeRejected)
                #expect(pair.input.isEmpty && !pair.canSubmit && pair.seconds <= 20)
                #expect(job.releases == 0)
            }
            pair.input = "00123456"
            pair.submit()
            #expect(job.answers == ["00123455", "00123454", "00123456"])
            job.send?(.awaitingApproval, .seconds(10))
            #expect(pair.step == .awaitingApproval && !pair.codeRejected)
            job.send?(.paired, .seconds(9))
            #expect(pair.step == .ended(.paired) && job.releases == 1)
        }

        @Test func expiredRetryCannotReopenInput() throws {
            let job = Attempt()
            let pair = try flow(job, guest: true)
            pair.input = Self.link
            pair.submit()
            job.send?(.enterCode, .seconds(20))
            pair.input = "00123455"
            pair.submit()
            job.send?(.invalidCode, .zero)
            #expect(pair.step == .ended(.expired) && !pair.codeRejected)
            #expect(job.releases == 1)
        }

        @Test func interruptionErasesDraftAndIgnoresLateNotices() throws {
            let job = Attempt()
            let pair = try flow(job, guest: true)
            pair.input = Self.link
            pair.submit()
            job.send?(.enterCode, .seconds(20))
            pair.input = "0123"
            pair.interrupt()
            job.send?(.enterCode, .seconds(19))
            #expect(pair.input.isEmpty && pair.seconds == 0)
            #expect(pair.step == .ended(.interrupted))
            #expect(job.answers.isEmpty && job.releases == 1)
        }

        @Test func unexpectedNoticesCannotApprove() throws {
            for event in [
                PairingEvent.approve(deviceID: "one"), .displayCode("12345678"), .invalidCode, .paired, .qr(Data()),
            ] {
                let job = Attempt()
                let pair = try flow(job)
                pair.invite(mobile: true)
                job.send?(event, .seconds(20))
                pair.approve("one")
                #expect(pair.step == .ended(.failed))
                #expect(job.answers.isEmpty && job.releases == 1)
            }
        }

        @Test func mobileRequestExpiresBeforeApproval() throws {
            let job = Attempt()
            let pair = try flow(job)
            pair.invite(mobile: true)
            job.send?(.qr(Data([1, 2, 3])), .seconds(30))
            job.send?(.approve(deviceID: "one"), .zero)
            pair.approve("one")
            #expect(pair.step == .ended(.expired))
            #expect(job.answers.isEmpty && job.releases == 1)
        }

        @Test func sessionOnlyOffersPairingToFreshInstallsAndVerifiedAdmins() async throws {
            for rights in [4, 7] {
                let job = Attempt()
                let session = AccountSession(provider: Provider(attempt: job, rights: rights), isCurrent: { true })
                #expect(!session.canPair)
                session.run(.inspect)
                try await settle(session)
                session.beginPairing()
                #expect(session.pairing?.step == .join)
                session.leavePairing()
                session.run(.refresh)
                try await settle(session)
                session.beginPairing()
                if rights == 4 { #expect(session.pairing == nil); continue }
                let pair = try #require(session.pairing)
                #expect(pair.step == .choose)
                pair.invite(mobile: true)
                job.send?(.qr(Data([1])), .seconds(50))
                session.run(.refresh)
                #expect(session.activity == nil)
                session.close()
                #expect(pair.step == .ended(.interrupted) && session.pairing == nil)
                #expect(job.releases == 1)
            }
        }

        private func settle(_ session: AccountSession) async throws {
            for _ in 0..<200 where session.activity != nil { try await Task.sleep(for: .milliseconds(5)) }
            #expect(session.activity == nil)
        }
    }
#endif
