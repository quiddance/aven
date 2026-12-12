import AvenCore
import Foundation
import WebKit

package struct WebKitCookieImport: Sendable {
    private static let nameSeparators = Set("()<>@,;:\\\"/[]?={} ".utf8)

    private struct Key: Hashable {
        let name: String
        let domain: String
        let path: String

        init(_ cookie: HTTPCookie) {
            name = cookie.name
            domain = String(cookie.domain.dropFirst(cookie.domain.hasPrefix(".") ? 1 : 0))
            path = cookie.path
        }
    }

    private let cookies: [HTTPCookie]
    package let unsupported: Int
    package let duplicates: Int
    package var count: Int { cookies.count }

    package init(_ source: BrowserCookieImport, now: Date) {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.calendar = Calendar(identifier: .gregorian)
        dates.timeZone = TimeZone(secondsFromGMT: 0)
        dates.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        var cookies: [HTTPCookie] = []
        var keys = Set<Key>()
        var unsupported = source.skipped
        var duplicates = 0
        for cookie in source.cookies {
            guard let candidate = Self.makeCookie(cookie, now: now, dates: dates) else {
                unsupported += 1
                continue
            }
            if keys.insert(Key(candidate)).inserted {
                cookies.append(candidate)
            } else {
                duplicates += 1
            }
        }
        self.cookies = cookies
        self.unsupported = unsupported
        self.duplicates = duplicates
    }

    @MainActor
    package func stage(in store: WKWebsiteDataStore) async throws -> ProfileImportSummary {
        let destination = store.httpCookieStore
        guard store.identifier != nil, await destination.allCookies().isEmpty else {
            throw WorkspaceMigrationError.unavailableWorkspace
        }
        let now = Date()
        let remaining = cookies.filter { $0.expiresDate.map { $0 > now } ?? true }
        if #available(iOS 26.0, macOS 26.0, *) {
            await destination.setCookies(remaining)
        } else {
            for cookie in remaining { await destination.setCookie(cookie) }
        }
        let expected = Dictionary(uniqueKeysWithValues: remaining.map { (Key($0), $0) })
        let stored = await destination.allCookies()
        guard
            stored.allSatisfy({ actual in
                guard let prior = expected[Key(actual)] else { return false }
                return Self.sameCookie(actual, prior)
            })
        else {
            throw ProfileDataImportError.engine("WebKit couldn’t preserve the imported cookie settings.")
        }
        return ProfileImportSummary(imported: stored.count, parsed: count, rejected: unsupported + duplicates)
    }

    @MainActor
    package static func clearStagedCookies(in store: WKWebsiteDataStore) async {
        await store.removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast)
        let remaining = await store.httpCookieStore.allCookies()
        for cookie in remaining { await store.httpCookieStore.delete(cookie) }
    }

    private static func makeCookie(_ source: BrowserCookieImport.Cookie, now: Date, dates: DateFormatter) -> HTTPCookie?
    {
        guard source.name.utf8.allSatisfy({ (33...126).contains($0) && !nameSeparators.contains($0) }),
            source.value.utf8.allSatisfy({ (33...126).contains($0) && ![34, 44, 59, 92].contains($0) }),
            source.path.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 && $0 != 44 }),
            (1...2).contains(source.sameSite)
        else { return nil }
        let lowerName = source.name.lowercased()
        if lowerName.hasPrefix("__host-") && (!source.hostOnly || !source.secure || source.path != "/") { return nil }
        if lowerName.hasPrefix("__secure-") && !source.secure { return nil }
        let policy = source.sameSite == 1 ? "lax" : "strict"
        let expiry = source.expires.map { Date(timeIntervalSince1970: $0.rounded(.down)) }
        guard expiry.map({ $0 > now && $0.timeIntervalSince1970 <= 253_402_300_799 }) ?? true else { return nil }
        var origin = URLComponents()
        origin.scheme = source.sourceHTTPS ? "https" : "http"
        origin.host = source.host
        origin.path = "/"
        guard let url = origin.url, url.host == source.host else { return nil }
        var header = "\(source.name)=\(source.value); Path=\(source.path)"
        if !source.hostOnly { header += "; Domain=\(source.host)" }
        if source.secure { header += "; Secure" }
        if source.httpOnly { header += "; HttpOnly" }
        header += "; SameSite=\(policy)"
        if let expiry { header += "; Expires=\(dates.string(from: expiry))" }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url)
        guard parsed.count == 1, let cookie = parsed.first,
            cookie.name == source.name, cookie.value == source.value, cookie.path == source.path,
            cookie.domain == (source.hostOnly ? source.host : ".\(source.host)"),
            cookie.isSecure == source.secure, cookie.isHTTPOnly == source.httpOnly,
            cookie.sameSitePolicy?.rawValue == policy, cookie.expiresDate == expiry,
            cookie.isSessionOnly == (expiry == nil)
        else { return nil }
        return cookie
    }

    private static func sameCookie(_ actual: HTTPCookie, _ expected: HTTPCookie) -> Bool {
        actual.name == expected.name && actual.value == expected.value && actual.domain == expected.domain
            && actual.path == expected.path && actual.isSecure == expected.isSecure
            && actual.isHTTPOnly == expected.isHTTPOnly && actual.sameSitePolicy == expected.sameSitePolicy
            && actual.expiresDate == expected.expiresDate && actual.isSessionOnly == expected.isSessionOnly
    }
}
