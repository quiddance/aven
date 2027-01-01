import AvenBridge
import AvenCore
import AvenKit
import Foundation

extension EngineSmoke {
    func checkSpaceVPN() async {
        let arguments = ProcessInfo.processInfo.arguments
        if let raw = arguments.first(where: { $0.hasPrefix("--aven-smoke-vpn-direct-url=") }),
            let target = URL(string: String(raw.dropFirst("--aven-smoke-vpn-direct-url=".count)))
        {
            await checkVPNDirectConnection(target)
            return
        }
        guard let raw = arguments.first(where: { $0.hasPrefix("--aven-smoke-vpn-gateway=") }),
            let gateway = URL(string: String(raw.dropFirst("--aven-smoke-vpn-gateway=".count))),
            gateway.scheme == "https", gateway.host == "127.0.0.1", gateway.port != nil,
            shortcutStore.spaceVPN.available
        else { finish(error: "The loopback VPN fixture is unavailable"); return }
        let store = shortcutStore, space = shortcutStore.space.id
        let profile = store.space.profileID
        let connection = VPNConnection(name: "VPN regression fixture", gateway: gateway.absoluteString, keepAlive: true)
        store.spaceVPN.saveConnection(connection)
        let publicHTTP = URL(string: "http://public.aven.test:\(fixture.port!)/probe")!
        let publicHTTPS = URL(string: "https://public.aven.test:\(badTLS.port!)/probe")!
        let privateHTTP = URL(string: "http://private.aven.test/probe")!
        let privateHTTPS = URL(string: "https://private.aven.test/probe")!
        func request(_ url: URL, expected: String?) async -> Bool {
            do {
                var request = URLRequest(url: url); request.timeoutInterval = 8
                let (data, response) = try await store.fetchNetwork(request, profile: profile, space: space)
                return expected != nil && response.statusCode == 200 && String(data: data, encoding: .utf8) == expected
            } catch { return expected == nil }
        }
        func counts() async throws -> [String: Int] {
            let (data, _) = try await URLSession.shared.data(from: fixture.appendingPathComponent("counts"))
            return try JSONDecoder().decode([String: Int].self, from: data)
        }
        func settleRoutes() async -> Bool {
            await withCheckedContinuation { continuation in
                let id = UUID().uuidString
                store.createNetworkPage(id, profile: profile, space: space) { page, _ in
                    if page != nil { self.engine.closePage(id) }
                    continuation.resume(returning: page != nil)
                }
            }
        }
        func matrix(_ label: String, publicAllowed: Bool, privateAllowed: Bool) async -> Bool {
            guard await settleRoutes(), let before = try? await counts() else {
                finish(error: "VPN matrix route or counter setup failed"); return false
            }
            for (url, expected) in [
                (publicHTTP, publicAllowed ? "public-ok" : nil),
                (publicHTTPS, publicAllowed ? "public-ok" : nil),
                (privateHTTP, privateAllowed ? "private-ok" : nil),
                (privateHTTPS, privateAllowed ? "private-ok" : nil),
            ] {
                guard await request(url, expected: expected) else {
                    finish(error: "VPN matrix failed: \(label), \(url.scheme!)://\(url.host!)"); return false
                }
            }
            guard let after = try? await counts(),
                after["public:/probe", default: 0] - before["public:/probe", default: 0] == (publicAllowed ? 2 : 0),
                after["private:/probe", default: 0] - before["private:/probe", default: 0] == (privateAllowed ? 2 : 0)
            else { finish(error: "VPN matrix leaked or lost a request: \(label)"); return false }
            checks.append(label); return true
        }
        guard await matrix("vpn-off-public-only", publicAllowed: true, privateAllowed: false) else { return }
        for fallback in [SpaceVPNSettings.DisconnectedTraffic.block, .allowDirect] {
            store.spaceVPN.setSettings(
                .init(enabled: true, connectionID: connection.id, disconnectedTraffic: fallback), for: space)
            guard await waitFor({ store.spaceVPN.status(for: space) == .connected }, iterations: 180) else {
                finish(error: "Fixture VPN failed to connect: \(store.spaceVPN.status(for: space).title)"); return
            }
            guard await matrix("vpn-connected-\(fallback)-both-origins", publicAllowed: true, privateAllowed: true)
            else { return }
            if let mode = ProcessInfo.processInfo.environment["AVEN_SMOKE_LORICA_VPN"],
                ["control", "both"].contains(mode)
            {
                engine.setContentBlockingAds(true, trackers: true, exceptions: [:])
                store.navigate("https://private.aven.test/advanced?" + mode)
                guard await waitFor({ store.selectedPage?.title == "advanced-ready" }, iterations: 180),
                    store.selectedPage?.blockedRequests == (mode == "both" ? 2 : 0)
                else {
                    finish(
                        error:
                            "VPN protection: \(store.selectedPage?.title ?? "missing"), \(store.selectedPage?.blockedRequests ?? 0) blocked"
                    )
                    return
                }
                checks.append("vpn-lorica-" + mode)
            }
            store.navigate("https://private.aven.test/page")
            guard await waitFor({ store.selectedPage?.title == "private-ready" }, iterations: 180) else {
                finish(error: "Connected private HTTPS page did not load"); return
            }
            checks.append("vpn-private-https-page")
            // Auxiliary pages must share the connected Space without retiring its transport.
            let pageIDs = (0..<16).map { _ in UUID().uuidString }
            var opened = 0
            var loaded: [AVPage] = []
            for (index, id) in pageIDs.enumerated() {
                store.createNetworkPage(id, profile: profile, space: space) { page, _ in
                    opened += 1
                    guard let page else { return }
                    page.load(URL(string: "https://private.aven.test/page")!)
                    if index.isMultiple(of: 2) {
                        self.engine.closePage(id)
                    } else {
                        loaded.append(page)
                    }
                }
            }
            guard await waitFor({ opened == pageIDs.count }, iterations: 180), loaded.count == pageIDs.count / 2,
                await waitFor({ loaded.allSatisfy { $0.title == "private-ready" } }, iterations: 180),
                store.spaceVPN.status(for: space) == .connected,
                await request(privateHTTPS, expected: "private-ok")
            else {
                pageIDs.forEach { self.engine.closePage($0) }
                finish(
                    error:
                        "Opening auxiliary pages retired the connected VPN: \(store.spaceVPN.error ?? store.spaceVPN.status(for: space).title)"
                )
                return
            }
            pageIDs.forEach { self.engine.closePage($0) }
            checks.append("vpn-connected-auxiliary-pages-\(fallback)")
            let beforeWait = (try? await counts())?["private:/wait", default: 0] ?? 0
            let pending = Task { await request(URL(string: "https://private.aven.test/wait")!, expected: nil) }
            var began = false
            for _ in 0..<50 {
                if (try? await counts())?["private:/wait", default: 0] ?? 0 > beforeWait { began = true; break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard began else {
                pending.cancel(); finish(error: "Pending tunnel request did not reach the private server"); return
            }
            if fallback == .allowDirect {
                _ = try? await URLSession.shared.data(from: fixture.appendingPathComponent("disconnect"))
            } else {
                store.spaceVPN.disconnect(space)
            }
            guard await pending.value else { finish(error: "A retired tunnel request completed successfully"); return }
            checks.append("vpn-retired-inflight-\(fallback)")
            guard
                await waitFor({
                    store.spaceVPN.status(for: space)
                        == (fallback == .allowDirect ? .directFallback : .blocked("VPN disconnected · Traffic blocked"))
                })
            else {
                finish(error: "Fixture disconnect did not retire its route"); return
            }
            guard
                await matrix(
                    "vpn-disconnected-\(fallback)", publicAllowed: fallback == .allowDirect, privateAllowed: false)
            else { return }
            store.spaceVPN.setSettings(
                .init(enabled: false, connectionID: connection.id, disconnectedTraffic: fallback), for: space)
            guard await matrix("vpn-disabled-\(fallback)-public-only", publicAllowed: true, privateAllowed: false)
            else { return }
        }
        finish(error: nil)
    }
}

extension EngineSmoke {
    private func checkVPNDirectConnection(_ target: URL) async {
        guard target.scheme == "https", target.user == nil, target.password == nil else {
            finish(error: "Direct diagnostic requires an HTTPS URL without credentials"); return
        }
        let store = shortcutStore, space = shortcutStore.space.id
        // Record only status and errors from the disposable profile, never response content.
        for fallback in [false, true] {
            if fallback {
                let connection = VPNConnection(name: "Disconnected diagnostic", gateway: "https://127.0.0.1:1")
                store.spaceVPN.saveConnection(connection)
                store.spaceVPN.disconnect(space)
                store.spaceVPN.setSettings(
                    .init(enabled: true, connectionID: connection.id, disconnectedTraffic: .allowDirect), for: space)
                store.spaceVPN.disconnect(space)
            }
            let ready = await withCheckedContinuation { continuation in
                let id = UUID().uuidString
                store.createNetworkPage(id, profile: store.space.profileID, space: space) { page, _ in
                    if page != nil { self.engine.closePage(id) }
                    continuation.resume(returning: page != nil)
                }
            }
            guard ready else { finish(error: "Direct diagnostic route was not ready"); return }
            do {
                let (_, response) = try await store.fetchNetwork(
                    URLRequest(url: target), profile: store.space.profileID, space: space)
                checks.append("vpn-direct-\(fallback ? "fallback" : "off")-http-\(response.statusCode)")
            } catch {
                finish(error: "Direct diagnostic \(fallback ? "fallback" : "off"): \(error.localizedDescription)");
                return
            }
        }
        finish(error: nil)
    }
}
