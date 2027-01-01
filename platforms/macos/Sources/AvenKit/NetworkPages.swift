import AvenBridge
import Foundation

extension AvenStore {
    public func createNetworkPage(
        _ id: String, profile: UUID, space: UUID?, completion: @escaping (AVPage?, String?) -> Void
    ) {
        guard let engine else { completion(nil, "The browser engine is unavailable."); return }
        if let space, engine.responds(to: #selector(AVEngine.createPage(_:profile:space:completion:))) {
            engine.createPage?(id, profile: profile.uuidString, space: space.uuidString) { [weak self] page, failure in
                MainActor.assumeIsolated {
                    guard let page else { completion(nil, failure); return }
                    guard let self else {
                        engine.closePage(id)
                        completion(nil, "The browser window is closed.")
                        return
                    }
                    self.spaceVPN.preparePageRoutes { [weak self] ready, error in
                        guard ready, self?.isProfileAccessible(profile) == true else {
                            engine.closePage(id)
                            completion(nil, error ?? "The page's profile is no longer accessible.")
                            return
                        }
                        completion(page, nil)
                    }
                }
            }
        } else {
            engine.createPage(id, profile: profile.uuidString, completion: completion)
        }
    }
    func reconcileNetworkPageOwners() {
        for space in workspace.spaces {
            for tab in space.tabs where pages[tab.id] != nil {
                if let page = pages[tab.id] { engine?.setNetworkSpace?(space.id.uuidString, forPage: page.identifier) }
            }
        }
    }
    public func openNetworkFlow(
        space: String, generation: UInt64, operation: String, endpoint: String,
        completion: @escaping (FileHandle?) -> Void
    ) {
        guard let id = UUID(uuidString: space) else { completion(nil); return }
        Task {
            completion(
                await spaceVPN.openFlow(space: id, generation: generation, operation: operation, endpoint: endpoint))
        }
    }
    public func resolveNetworkHost(
        space: String, generation: UInt64, host: String, completion: @escaping ([String]) -> Void
    ) {
        resolveNetworkHost(space: space, generation: generation, host: host, includingAliases: false) { ips, _ in
            completion(ips)
        }
    }
    public func resolveNetworkHost(
        space: String, generation: UInt64, host: String, includingAliases: Bool,
        completion: @escaping ([String], [String]) -> Void
    ) {
        guard let id = UUID(uuidString: space) else { completion([], []); return }
        Task {
            let (ips, names) = await spaceVPN.resolve(
                space: id, generation: generation, host: host, includingAliases: includingAliases)
            completion(ips, names)
        }
    }
}

extension AvenStore {
    public func fetchNetwork(
        _ request: URLRequest, profile: UUID, space: UUID? = nil, allowRedirects: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard isProfileAccessible(profile), let engine,
            engine.responds(to: #selector(AVEngine.fetchNetworkRequest(_:request:profile:space:completion:)))
        else {
            throw URLError(.notConnectedToInternet)
        }
        if !allowRedirects,
            !engine.responds(
                to: #selector(AVEngine.fetchNetworkRequest(_:request:profile:space:allowRedirects:completion:)))
        {
            // A legacy engine cannot restrict the request before following a redirect.
            throw URLError(.unsupportedURL)
        }
        let id = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let reply: (Data?, Int, [String: String], URL?, String?) -> Void = {
                    data, status, headers, url, error in
                    MainActor.assumeIsolated {
                        guard self.isProfileAccessible(profile), error == nil, let data, let url,
                            let response = HTTPURLResponse(
                                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
                        else {
                            continuation.resume(throwing: URLError(.cannotLoadFromNetwork)); return
                        }
                        continuation.resume(returning: (data, response))
                    }
                }
                if allowRedirects {
                    engine.fetchNetworkRequest?(
                        id, request: request, profile: profile.uuidString, space: space?.uuidString,
                        completion: reply)
                } else {
                    engine.fetchNetworkRequest?(
                        id, request: request, profile: profile.uuidString, space: space?.uuidString,
                        allowRedirects: false, completion: reply)
                }
            }
        } onCancel: {
            Task { @MainActor in engine.cancelNetworkRequest?(id) }
        }
    }
}
