import AvenCore
import Combine
import Foundation

public typealias VPNConnection = AvenCore.VPNConnection
typealias VPNConfiguration = AvenCore.VPNConfiguration
typealias VPNConfigurationError = AvenCore.VPNConfigurationError

@MainActor
final class VPNConfigurationFile: ObservableObject {
    @Published private(set) var configuration: VPNConfiguration
    @Published private(set) var failure: String?
    private let url: URL?

    init(url: URL?, initial: VPNConfiguration = VPNConfiguration()) {
        self.url = url
        configuration = initial
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            configuration = try VPNConfiguration.read(from: url)
        } catch {
            failure = VPNConfigurationError.unavailable.localizedDescription
        }
    }

    func save(_ next: VPNConfiguration) throws {
        guard failure == nil else { throw VPNConfigurationError.unavailable }
        try next.write(to: url)
        configuration = next
        failure = nil
    }
}
