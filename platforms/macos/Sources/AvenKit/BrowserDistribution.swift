import Foundation

/// The signed outer bundle selects the default data root before any workspace is opened.
package enum BrowserDistribution {
    package static func isNightly(_ bundle: Bundle = .main) -> Bool {
        bundle.bundleIdentifier == "dev.aven.browser.nightly"
    }

    package static func name(_ bundle: Bundle = .main) -> String {
        isNightly(bundle) ? "Aven Nightly" : "Aven"
    }
}
