import AvenCore
import Foundation
import WebKit

@MainActor
package final class WebKitWebsiteStyles {
    private static let world = WKContentWorld.world(name: "Aven.WebsiteStyles")
    private static let updateScript = """
        if (location.protocol !== scheme + ":" || location.hostname !== host) return;
        const state = globalThis.avenWebsiteStyles ??= { revision: 0, stylesheets: [], nodes: [] };
        if (revision < state.revision) return;
        state.revision = revision;
        if (stylesheets.length === state.stylesheets.length &&
            stylesheets.every((style, index) => style === state.stylesheets[index])) return;
        for (const node of state.nodes) node.remove();
        state.stylesheets = [];
        state.nodes = [];
        if (!document.head) return;
        state.stylesheets = stylesheets;
        for (const stylesheet of stylesheets) {
            const style = document.createElement("style");
            style.textContent = stylesheet;
            document.head.appendChild(style);
            state.nodes.push(style);
        }
        """

    private let styles: (URL) -> [String]
    private var styledOrigins = Set<String>()
    private var revision = 0

    package init(styles: @escaping (URL) -> [String]) { self.styles = styles }

    package static func matchPattern(for url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host?.lowercased(), !host.isEmpty
        else { return nil }
        return "\(scheme)://\(host)/*"
    }

    package func publish(for url: URL, in view: WKWebView) {
        guard let origin = Self.matchPattern(for: url), let scheme = url.scheme?.lowercased(),
            let host = url.host?.lowercased()
        else { return }
        var permitted = styles(url)
        var budget = MobileWebsiteStyleBudget()
        if !permitted.allSatisfy({ budget.add(bytes: $0.utf8.count) }) { permitted = [] }
        guard !permitted.isEmpty || styledOrigins.contains(origin) else { return }
        if !permitted.isEmpty { styledOrigins.insert(origin) }
        // A previously styled origin can return through Back after its permission was revoked.
        revision += 1
        view.callAsyncJavaScript(
            Self.updateScript,
            arguments: ["scheme": scheme, "host": host, "stylesheets": permitted, "revision": revision],
            in: nil, in: Self.world, completionHandler: nil)
    }
}
