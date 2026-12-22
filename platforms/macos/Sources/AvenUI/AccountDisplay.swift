#if AVEN_MODULES
    import AppKit
    import AvenCore

    /// Private display projection for the trusted Eidos identity root only.
    /// No provider checkpoints, recovery files, invitation links or hosted URLs.
    struct AccountDisplay: Encodable {
        enum Screen: String, Encodable {
            case mark, header, devices, checkout, working, empty, saved, pending, pendingRecovery
            case recoveryRequired, closed, checked, review, connected, failure
            case preparing, choose, join, connecting, invitation, qr, displayCode, enterCode
            case verifying, waiting, approve, finishing, paired, expired, failed, interrupted, uncertain
        }

        struct Device: Encodable {
            var id: String
            var name: String
            var model: String
            var platform: String
            var rights: Int
            init(_ info: ManagedDeviceInfo?, id: String = "", rights: Int = 0) {
                self.id = id
                name = info?.name ?? ""
                model = info?.model ?? ""
                platform = info?.platform ?? ""
                self.rights = rights
            }
        }

        let version = 1
        let device = "This Mac"
        var screen: Screen
        var activity: AccountSession.Activity?
        var notice: AccountSession.Notice?
        var name = ""
        var devices: [Device] = []
        var peer = Device(nil)
        var canPair = false
        var recovery = false
        var administer = false
        var rename = false
        var retryLocal = false
        var generation = 0
        var revision = 0
        var count = 0
        var seconds = 0
        var code = ""
        var codeRejected = false
        var qr: [UInt8] = []
        var copied = false

        init(_ screen: Screen) { self.screen = screen }

        @MainActor init(_ session: AccountSession, devices: Bool) {
            screen = .failure
            if let activity = session.activity {
                screen = .working
                self.activity = activity
                return
            }
            notice = session.notice
            retryLocal = session.retryLocalCheck
            recovery = session.provider.supportsRecoveryReview
            canPair = session.canPair
            switch session.snapshot {
            case .empty: screen = .empty
            case .saved: screen = .saved
            case .pending: screen = .pending
            case .pendingRecovery: screen = .pendingRecovery
            case .recoveryRequired: screen = .recoveryRequired
            case .closed: screen = .closed
            case .checkedKit(let generation, let revision):
                screen = .checked
                self.generation = generation
                self.revision = revision
            case .recoveryReview(let review):
                screen = .review
                generation = review.generation
                revision = review.revision
                count = review.deviceCount
            case .connected(let member):
                screen = .connected
                generation = member.generation
                revision = member.revision
                administer = member.canManageIdentity
                if devices && session.deviceAccess {
                    screen = .devices
                    rename = session.provider.supportsDeviceRenaming
                    name = member.currentDeviceName
                    self.devices = member.devices.map { Device($0.info, id: $0.id, rights: $0.rights) }
                }
            case nil:
                if session.notice == nil { screen = .working; activity = .inspect }
            }
        }

        @MainActor init(_ flow: DevicePairing) {
            seconds = flow.seconds
            if let info = flow.localInfo { peer = Device(info); name = flow.sharedName }
            switch flow.step {
            case .preparing: screen = .preparing
            case .choose: screen = .choose
            case .join: screen = .join
            case .connecting: screen = .connecting
            case .invitation: screen = .invitation; copied = flow.copied
            case .qr(let bytes): screen = .qr; qr = Array(bytes)
            case .displayCode(let value): screen = .displayCode; code = value
            case .enterCode: screen = .enterCode; codeRejected = flow.codeRejected
            case .verifying: screen = .verifying
            case .awaitingApproval: screen = .waiting
            case .approve(let id): screen = .approve; peer = Device(flow.peerInfo, id: id)
            case .finishing: screen = .finishing
            case .ended(let outcome):
                switch outcome {
                case .expired: screen = .expired
                case .failed: screen = .failed
                case .uncertain: screen = .uncertain
                case .paired: screen = .paired
                case .interrupted: screen = .interrupted
                }
            }
        }
    }

    struct AccountIntent: Decodable {
        let action: String
        let args: [String]
        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            guard try list.decode(Int.self) == 1 else { throw ManagedError.invalid }
            let parts = try list.decode([String].self)
            guard list.isAtEnd, let first = parts.first, parts.count <= 3 else { throw ManagedError.invalid }
            action = first
            args = Array(parts.dropFirst())
        }
    }

    extension AccountSession {
        func handle(_ event: AccountIntent, from screen: AccountDisplay.Screen, epoch: UUID) {
            guard canAccept(epoch) else { return }
            let action = event.action
            let args = event.args
            if let flow = pairing {
                guard AccountDisplay(flow).screen == screen else { return }
                switch action {
                case "leave": leavePairing()
                case "interrupt": flow.interrupt()
                case "copyInvitation": flow.copyInvitation()
                case "approve":
                    if args.count == 1 { flow.approve(args[0]) }
                case "computer", "mobile":
                    guard flow.step == .choose, args.count == 1 else { return }
                    flow.sharedName = args[0]
                    flow.invite(mobile: action == "mobile")
                case "submit":
                    guard args.count == 2, flow.step == .join || flow.step == .enterCode else { return }
                    flow.input = args[0]
                    flow.sharedName = args[1]
                    flow.submit()
                default: break
                }
                return
            }
            if checkout != nil {
                guard screen == .checkout, action == "finish" || action == "external" else { return }
                finishCheckout(inBrowser: action == "external")
                return
            }
            if activity != nil {
                if screen == .working && action == "cancel" { cancel() }
                return
            }
            if managingDevices {
                guard screen == .devices, deviceAccess, case .connected(let member) = snapshot else { return }
                switch action {
                case "done": dismissDevices()
                case "pair": beginPairing()
                case "refresh": run(.refresh)
                case "rename":
                    guard args.count == 1, provider.supportsDeviceRenaming, ManagedMembership.validDeviceName(args[0]),
                        args[0] != member.currentDeviceName
                    else { return }
                    run(.renameCurrentDevice(member, name: args[0]))
                case "permissions", "remove":
                    guard let id = args.first, let device = member.devices.first(where: { $0.id == id }) else { return }
                    let change: ManagedChange
                    if action == "permissions", args.count == 2, let rights = Int(args[1]) {
                        change = .permissions(device, rights: rights)
                    } else if action == "remove", args.count == 1 {
                        change = .remove(device)
                    } else {
                        return
                    }
                    if member.permits(change) { run(.manage(member, change)) }
                default: break
                }
                return
            }
            guard screen == .header || screen == AccountDisplay(self, devices: false).screen else { return }
            switch (action, snapshot) {
            case ("devices", .connected) where screen == .header: showDevices()
            case ("pair", .empty): beginPairing()
            case ("inspect", _): run(.inspect)
            case ("refresh", _): run(.refresh)
            case ("takeover", .recoveryReview(let review)): run(.confirmRecovery(review))
            case ("close", .connected(let member)) where member.permits(.close): run(.manage(member, .close))
            case ("create", .empty), ("preview", .empty), ("preview", .recoveryRequired), ("resume", .pendingRecovery),
                ("check", .connected), ("rotate", .connected):
                chooseKit(action)
            default: break
            }
        }

        func chooseKit(_ action: String, preferredInterval: BillingInterval? = nil) {
            let epoch = presentationID
            guard canAccept(epoch), pairing == nil, !managingDevices, checkout == nil, activity == nil else { return }
            let save = action == "create" || action == "rotate"
            let panel: NSSavePanel = save ? NSSavePanel() : NSOpenPanel()
            if save { panel.nameFieldStringValue = "Aven recovery kit.tessera" }
            guard panel.runModal() == .OK, let url = panel.url, canAccept(epoch) else { return }
            switch (action, snapshot) {
            case ("create", .empty): createAccount(savingTo: url, preferredInterval: preferredInterval)
            case ("preview", .empty), ("preview", .recoveryRequired): run(.previewRecovery(url))
            case ("resume", .pendingRecovery): run(.resumeRecovery(url))
            case ("check", .connected): run(.checkKit(url))
            case ("rotate", .connected(let member)) where member.canManageIdentity: run(.replaceKit(url))
            default: break
            }
        }
    }
#endif
