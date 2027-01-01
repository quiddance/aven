import Foundation

/// Only a signed owner lease can opt into the socket. Routing stays on the configured origin.
package enum FolioLiveWire: UInt8 {
    case cursor = 1
    case preview = 2

    package static func deadline(from captured: ContinuousClock.Instant = .now) -> ContinuousClock.Instant {
        captured.advanced(by: .seconds(1))
    }

    /// A claim hint only wakes a signed access check. Older relays send just the revision.
    package struct Update: Decodable, Sendable {
        package let revision: Int
        package let claimsChanged: Bool?
    }

    package struct Lease: Decodable, Sendable {
        package let revision: Int
        package let token: String
        package let socket: Int?
        package let online: Int?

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

/// An ephemeral summary of other participants. No stable identifiers reach this layer.
package struct FolioOnline: Decodable, Equatable, Sendable {
    package static let channel = "aven-online-v1"
    package let online: [UInt8]
    private let others: Int
    package var count: Int { online.count + others }

    package static func parse(_ text: String) -> Self? {
        guard text.utf8.count <= 128,
            let summary = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
            summary.online.count <= 3, (0...4096).contains(summary.others),
            summary.others == 0 || summary.online.count == 3
        else { return nil }
        return summary
    }

    package static func animal(_ code: UInt8) -> Character {
        Array("🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🐔🐧🐦🐤🦄🐝🐞🐢🐙🐳🐬🐠🦋🦉🦆🦝🦦")[Int(code % 32)]
    }

    package static func color(_ code: UInt8) -> UInt32 {
        [0xc1e6ff, 0xffd2b8, 0xb7eed8, 0xffe69c, 0xdfc9ff, 0xfac8df, 0xcaefaa, 0xc6d2ff][Int(code / 32)]
    }
}
