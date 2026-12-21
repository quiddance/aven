import Foundation
import XCTest

@testable import AvenCore

final class MobileSearchSuggestionsTests: XCTestCase {
    func testKnownSuggestionProvidersUseHTTPSAndEncodeQuerySeparately() throws {
        let hosts: [SearchEngine: String] = [
            .duckDuckGo: "duckduckgo.com", .google: "www.google.com", .bing: "www.bing.com",
            .brave: "search.brave.com", .ecosia: "ac.ecosia.org",
        ]
        XCTAssertEqual(
            SearchEngine.allCases.map(\.displayName),
            ["DuckDuckGo", "Google", "Microsoft Bing", "Brave", "Ecosia"])
        for engine in SearchEngine.allCases {
            var preferences = ProfilePreferences()
            preferences.searchEngine = engine
            let query = "winter & summer=2026?"
            let address = try XCTUnwrap(SearchSuggestions.address(query, preferences: preferences))
            let components = try XCTUnwrap(URLComponents(url: address, resolvingAgainstBaseURL: false))
            XCTAssertEqual(components.scheme, "https")
            XCTAssertEqual(components.host, hosts[engine])
            XCTAssertEqual(components.queryItems?.last?.value, query)
        }
    }

    func testOptOutAndAddressOrCredentialLikeInputNeverProduceSuggestionEndpoint() {
        var preferences = ProfilePreferences()
        XCTAssertNotNil(SearchSuggestions.address("", preferences: preferences))
        for query in ["https://example.test", "alice:p@example.test", "token=sample", "Authorization: Bearer sample"] {
            XCTAssertNil(SearchSuggestions.address(query, preferences: preferences))
        }
        preferences.suggestions = false
        XCTAssertNil(SearchSuggestions.address("", preferences: preferences))
        XCTAssertNil(SearchSuggestions.address("winter", preferences: preferences))
    }
}
