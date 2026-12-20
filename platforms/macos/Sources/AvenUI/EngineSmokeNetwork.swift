import AvenBridge
import AvenKit
import Foundation

extension EngineSmoke {
    func checkNetworkRequestCleanup() async -> Bool {
        guard let baseline = engine.pageCountForTesting else {
            finish(error: "Missing native page count for the network regression")
            return false
        }
        let profile = shortcutStore.space.profileID
        let space = shortcutStore.space.id
        let directory = resultURL.deletingLastPathComponent()
        for index in 0..<12 {
            let name = "network-pending-\(index)"
            let request = URLRequest(url: fixture.appendingPathComponent(name))
            // Alternate command bar (Space) and Live Folder (profile) routing.
            let route = index.isMultiple(of: 2) ? space : nil
            let task = Task { @MainActor in
                try await self.shortcutStore.fetchNetwork(request, profile: profile, space: route)
            }
            let marker = directory.appendingPathComponent(name)
            let arrived = await waitFor { FileManager.default.fileExists(atPath: marker.path) }
            let pending = engine.pageCountForTesting
            task.cancel()
            let response = try? await task.value
            let closed = marker.appendingPathExtension("closed")
            guard arrived, response == nil, await waitFor({ FileManager.default.fileExists(atPath: closed.path) })
            else {
                finish(error: "Could not cancel an in-flight network request")
                return false
            }
            guard pending == baseline, engine.pageCountForTesting == baseline else {
                finish(error: "A network-only request created a browser page")
                return false
            }
        }

        let request = URLRequest(url: fixture.appendingPathComponent("command-history"))
        for route in [space, nil] {
            guard let (_, response) = try? await shortcutStore.fetchNetwork(request, profile: profile, space: route),
                response.statusCode == 200, engine.pageCountForTesting == baseline
            else {
                finish(error: "Network request failed after cancellation")
                return false
            }
        }
        guard (try? await shortcutStore.fetchNetwork(request, profile: profile, space: UUID())) == nil,
            engine.pageCountForTesting == baseline
        else {
            finish(error: "Unknown Space unexpectedly reached the network")
            return false
        }
        checks.append("network-request-cleanup")
        return true
    }
}
