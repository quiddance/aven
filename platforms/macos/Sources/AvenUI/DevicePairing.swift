#if DEBUG
    import AppKit
    import AvenCore
    import Foundation
    import Observation

    @MainActor
    @Observable
    final class DevicePairing {
        enum Step: Equatable {
            case preparing, choose, join, connecting, invitation(String), qr(Data), displayCode(String), enterCode
            case verifying, awaitingApproval, approve(String), finishing, ended(Outcome)
        }

        enum Outcome: Equatable { case paired, expired, failed, interrupted, uncertain }
        private(set) var step: Step
        private(set) var seconds = 0
        private(set) var copied = false
        func copyInvitation() {
            guard case .invitation(let link) = step, checkTime() else { return }
            let item = NSPasteboardItem()
            item.setString(link, forType: .string)
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.writeObjects([item])
        }
        var input = ""
        private(set) var codeRejected = false
        var sharedName = ""
        private(set) var localInfo: ManagedDeviceInfo?
        private(set) var peerInfo: ManagedDeviceInfo?
        var canShare: Bool {
            localInfo == nil || (!sharedName.isEmpty && ManagedMembership.validDeviceName(sharedName))
        }
        private let provider: any ManagedPairingProvider
        private let host: ManagedMembership?
        private let isCurrent: () -> Bool
        private var attempt: (any PairingAttempt)?
        private var mode: Mode?
        private enum Mode { case computer, mobile, join }
        private var deadline: ContinuousClock.Instant?
        @ObservationIgnored private var timer: Task<Void, Never>?

        init(provider: any ManagedPairingProvider, host: ManagedMembership?, isCurrent: @escaping () -> Bool) {
            self.provider = provider
            self.host = host
            self.isCurrent = isCurrent
            step = provider.pairingInfoSource == nil ? (host == nil ? .join : .choose) : .preparing
        }

        func prepare() async {
            guard step == .preparing, let source = provider.pairingInfoSource else { return }
            do {
                let info = try await source()
                guard !Task.isCancelled, step == .preparing, isCurrent() else { return }
                localInfo = info
                sharedName = info.name
                step = host == nil ? .join : .choose
            } catch { end(.failed) }
        }

        func invite(mobile: Bool) {
            guard step == .choose, canShare, let host, host.canManageIdentity else { return }
            mode = mobile ? .mobile : .computer
            start(mobile ? .inviteMobile(host) : .inviteComputer(host))
        }

        var canSubmit: Bool {
            switch step {
            case .join: canShare && Self.validInvitation(input)
            case .enterCode: Self.validCode(input)
            default: false
            }
        }

        private static func validCode(_ value: String) -> Bool {
            value.utf8.count == 8 && value.utf8.allSatisfy { (48...57).contains($0) }
        }

        // Screen obvious input errors only. The pinned provider must parse and verify the entire invitation.
        private static func validInvitation(_ value: String) -> Bool {
            let prefix = "aven://pair/v1#"
            guard value.hasPrefix(prefix), value.utf8.count <= 512 else { return false }
            let parts = value.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[1].utf8.count == 43 && parts[2].utf8.allSatisfy { (48...57).contains($0) }
                && parts.allSatisfy {
                    !$0.isEmpty
                        && $0.utf8.allSatisfy {
                            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
                                || $0 == 95
                        }
                }
        }

        func submit() {
            guard canSubmit else { return }
            let value = input
            input = ""
            if step == .join {
                mode = .join
                start(.join(invitation: value))
            } else if checkTime() {
                codeRejected = false
                step = .verifying
                attempt?.reply(.code(value))
            }
        }

        func approve(_ deviceID: String) {
            guard step == .approve(deviceID), checkTime() else { return }
            step = .finishing
            attempt?.reply(.approve(deviceID: deviceID))
        }

        private func start(_ request: PairingRequest) {
            guard isCurrent() else { return end(.interrupted) }
            step = .connecting
            do {
                let details = try localInfo.map {
                    try ManagedDeviceInfo(name: sharedName, model: $0.model, platform: $0.platform)
                }
                let job = try provider.makePairing(request, sharing: details)
                localInfo = nil
                sharedName = ""
                attempt = job
                deadline = .now + .seconds(120)
                timer = Task { [weak self] in
                    while !Task.isCancelled, self?.checkTime() == true {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                job.start { [weak self] event, remaining in self?.receive(event, remaining: remaining) }
            } catch {
                end(.failed)
            }
        }

        private func receive(_ event: PairingEvent, remaining: Duration) {
            guard attempt != nil, let deadline, checkTime() else { return }
            if case .paired = event {
                return end(step == .finishing || step == .awaitingApproval ? .paired : .failed)
            }
            self.deadline = min(deadline, .now + remaining)
            guard checkTime() else { return }
            switch (mode, step, event) {
            case (.computer, .connecting, .invitation(let link)) where Self.validInvitation(link):
                step = .invitation(link)
            case (.mobile, .connecting, .qr(let bytes)) where (1...512).contains(bytes.count):
                step = .qr(bytes)
            case (.computer, .invitation, .displayCode(let digits)) where Self.validCode(digits):
                step = .displayCode(digits)
            case (.join, .connecting, .enterCode): step = .enterCode
            case (.join, .verifying, .invalidCode):
                input = ""
                codeRejected = true
                step = .enterCode
            case (.join, .verifying, .awaitingApproval): step = .awaitingApproval
            case (.computer, .displayCode, .approve(let id, let info)), (.mobile, .qr, .approve(let id, let info)):
                guard !id.isEmpty, id.utf8.count <= 128,
                    id.utf8.allSatisfy({ (33...126).contains($0) })
                else { return end(.failed) }
                peerInfo = info
                step = .approve(id)
            case (_, _, .expired): end(.expired)
            default: end(.failed)
            }
        }

        private func checkTime() -> Bool {
            guard let deadline else { return false }
            guard isCurrent() else { end(.interrupted); return false }
            let left = ContinuousClock.now.duration(to: deadline)
            guard left > .zero else { end(.expired); return false }
            let count = Int(left.components.seconds) + (left.components.attoseconds > 0 ? 1 : 0)
            if count != seconds { seconds = count }
            return true
        }

        func interrupt() { end(.interrupted) }

        private func end(_ result: Outcome) {
            if case .ended = step { return }
            let job = attempt
            attempt = nil
            timer?.cancel()
            timer = nil
            deadline = nil
            seconds = 0
            codeRejected = false
            input = ""
            peerInfo = nil
            localInfo = nil
            sharedName = ""
            let pending = step == .finishing || step == .awaitingApproval
            step = .ended(pending && result != .paired ? .uncertain : result)
            job?.close()
        }
    }
#endif
