import AvenCore
import Foundation
import MetricKit

enum DiagnosticOS {
    static var current: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }

    // Delayed MetricKit delivery can follow an OS upgrade. Discard build labels and other text.
    static func crashVersion(_ raw: String) -> String? {
        let pattern =
            #/(?:(?:macOS|Mac OS X|Version) )?([1-9][0-9]{0,2})[.]([0-9]{1,3})(?:[.]([0-9]{1,3}))?(?: [(](?:Build )?[A-Za-z0-9]+[)])?/#
        guard let match = raw.wholeMatch(of: pattern), let minor = Int(match.2),
            let patch = Int(match.3 ?? "0")
        else { return nil }
        return "\(match.1).\(minor).\(patch)"
    }
}

/// No shared browser cookies, authentication, response cache or redirects.
final class DiagnosticTransport: NSObject, URLSessionTaskDelegate {
    static func request(to url: URL, body: Data) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("AvenDiagnostics", forHTTPHeaderField: "User-Agent")
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        request.httpBody = body
        return request
    }

    static func send(_ url: URL, body: Data) async -> Bool {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration, delegate: DiagnosticTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            try Task.checkCancellation()
            let (_, response) = try await session.data(for: request(to: url, body: body))
            return (response as? HTTPURLResponse)?.statusCode == 204
        } catch {
            return false
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class DiagnosticCrashes: NSObject, MXMetricManagerSubscriber {
    typealias Code = DiagnosticReport.Code
    private let receive: @MainActor (Date, String, String, Code, () -> DiagnosticReport.Stack?) -> Void

    init(receive: @escaping @MainActor (Date, String, String, Code, () -> DiagnosticReport.Stack?) -> Void) {
        self.receive = receive
    }

    static func code(signal: Int32?) -> Code? {
        switch signal {
        case SIGABRT: .crashAbort
        case SIGSEGV: .crashMemory
        case SIGBUS: .crashBus
        case SIGFPE: .crashArithmetic
        case SIGKILL, SIGTERM, SIGHUP, SIGINT, SIGQUIT: nil
        case SIGILL: .crashInstruction
        case SIGTRAP: .crashTrap
        default: .crashOther
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                let start = payload.timeStampBegin
                let version = crash.applicationVersion
                guard let code = Self.code(signal: crash.signal?.int32Value),
                    let osVersion = DiagnosticOS.crashVersion(crash.metaData.osVersion)
                else { continue }
                Task { @MainActor [receive] in
                    receive(start, version, osVersion, code) {
                        DiagnosticImage.current?.crashStack(crash.callStackTree.jsonRepresentation())
                    }
                }
            }
        }
    }
}
