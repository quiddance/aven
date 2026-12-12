import AvenCore
import Foundation
import Security
import WebKit

package struct WebKitConnection {
    package let url: URL?
    package let security: PageSecurity
    package let certificates: [String]

    package var title: String { security.title(tabURL: url, pageURL: url) }
    package var insecure: Bool { security.isInsecure(for: url) }

    init(url: URL?, secureContent: Bool?, certificates: [String] = [], failedTLS: Bool = false) {
        self.url = url
        self.certificates = certificates
        switch url?.scheme?.lowercased() {
        case "https" where failedTLS: security = .dangerous
        case "https" where secureContent == true && !certificates.isEmpty: security = .secure
        case "https" where secureContent == false && !certificates.isEmpty: security = .warning
        default: security = .unknown
        }
    }

    @MainActor
    package func matchesOriginAndTrust(of other: Self) -> Bool {
        guard security == other.security, certificates == other.certificates else { return false }
        if url == other.url { return true }
        guard let url, let otherURL = other.url else { return false }
        return WebKitPage.matchesCommittedOrigin(url, committedURL: otherURL)
    }

    static func isTLSFailure(_ error: NSError) -> Bool {
        guard error.domain == NSURLErrorDomain else { return false }
        switch error.code {
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
            NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
            NSURLErrorClientCertificateRequired:
            return true
        default:
            return false
        }
    }
}

extension WebKitPage {
    package var pageActionURL: URL? {
        guard let committedURL, let displayedURL = view.url, !view.isLoading, failure == nil,
            Self.matchesCommittedOrigin(displayedURL, committedURL: committedURL)
        else { return nil }
        return displayedURL
    }

    package var canExportPage: Bool { pageActionURL != nil }

    static func matchesCommittedOrigin(_ url: URL, committedURL: URL) -> Bool {
        guard let scheme = committedURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = committedURL.host()?.lowercased(), !host.isEmpty
        else { return false }
        let defaultPort = scheme == "https" ? 443 : 80
        return url.scheme?.lowercased() == scheme && url.host()?.lowercased() == host
            && (url.port ?? defaultPort) == (committedURL.port ?? defaultPort)
    }

    package var connection: WebKitConnection {
        if let tlsFailureURL {
            return WebKitConnection(url: tlsFailureURL, secureContent: nil, failedTLS: true)
        }
        guard let url = pageActionURL else {
            return WebKitConnection(url: view.url ?? requestedURL, secureContent: nil)
        }
        let chain = view.serverTrust.flatMap { SecTrustCopyCertificateChain($0) as? [SecCertificate] } ?? []
        let names = chain.map { certificate in
            SecCertificateCopySubjectSummary(certificate) as String? ?? "Certificate"
        }
        return WebKitConnection(url: url, secureContent: view.hasOnlySecureContent, certificates: names)
    }
}

@MainActor
package final class WebKitMediaPermission: Identifiable {
    package let id = UUID()
    package let origin: String
    package let embeddingOrigin: String?
    package let device: String
    private var decision: ((WKPermissionDecision) -> Void)?

    init(
        origin: String, embeddingOrigin: String?, device: String,
        decision: @escaping (WKPermissionDecision) -> Void
    ) {
        self.origin = origin
        self.embeddingOrigin = embeddingOrigin
        self.device = device
        self.decision = decision
    }

    func finish(allowed: Bool) {
        let complete = decision
        decision = nil
        complete?(allowed ? .grant : .deny)
    }

    static func label(_ source: WKSecurityOrigin) -> String? {
        let scheme = source.protocol.lowercased()
        guard ["https", "http"].contains(scheme), !source.host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = source.host.contains(":") && !source.host.hasPrefix("[") ? "[\(source.host)]" : source.host
        if source.port > 0 && source.port != (scheme == "https" ? 443 : 80) { components.port = source.port }
        return components.url?.absoluteString
    }
}
