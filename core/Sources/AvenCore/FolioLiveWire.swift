import Foundation

/// Only a signed owner lease can opt into the socket. Routing stays on the configured origin.
package enum FolioLiveWire: UInt8 {
    case cursor = 1
    case preview = 2

    package static func deadline(from captured: ContinuousClock.Instant = .now) -> ContinuousClock.Instant {
        captured.advanced(by: .seconds(1))
    }

    package struct Lease: Decodable, Sendable {
        package let revision: Int
        package let token: String
        package let socket: Int?

        package var cursorInterval: Duration {
            socket == 1 ? .milliseconds(33) : .milliseconds(65)
        }

        package func hello() throws -> String {
            String(decoding: try JSONEncoder().encode(["token": token]), as: UTF8.self)
        }
    }

    package static func endpoint(_ base: URL, loopback: Bool) -> URL? {
        guard var url = URLComponents(url: base, resolvingAgainstBaseURL: false),
            let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
            url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/"
        else { return nil }
        if url.scheme == "https" {
            url.scheme = "wss"
        } else if loopback && url.scheme == "http" && host == "127.0.0.1" {
            url.scheme = "ws"
        } else {
            return nil
        }
        url.path = "/v1/folio-publish"
        return url.url
    }

    package func frame(sealed: Data) -> Data? {
        guard (29...(self == .cursor ? 512 : 131072)).contains(sealed.count) else { return nil }
        return Data([rawValue]) + sealed
    }
}
