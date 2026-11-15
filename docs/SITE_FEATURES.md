# Site controls and browser services

[Page Actions and site trust](UI_BEHAVIOR.md#page-actions-trust-and-extensions) describes the controls in the browser. This guide covers how their settings apply, what Chromium owns, and the limits of each feature.

## Content blocking

Aven enables ad and tracker blocking by default. The switches are independent. Site exceptions match the top-level hostname across profiles and ports. Subdomains have separate settings. Reload the page after changing a switch or exception.

The Rust adapter matches bundled EasyList and EasyPrivacy rules against HTTP(S) subresources and redirects. Rules apply to the main document's subresources and embedded frames. Top-level navigation remains available. Counts are per document, may overlap between categories, and count canceled network requests. [Rust adapter](../chromium/adblock/src/lib.rs) · [Chromium request integration](../chromium/embedder/aven_content_blocking.mm)

When ad blocking is enabled for the host, Aven also runs bundled YouTube player scriptlets at document start on top-level HTTPS pages at `youtube.com`, `www.youtube.com`, and `m.youtube.com`. They filter selected ad fields in player data. That filtering is outside the network counters and covers only the selected player rules. [Generated script](../chromium/embedder/aven_youtube_player_script.inc) · [Filter sources and licenses](PROVENANCE.md#bundled-content-and-licenses)

To refresh the player rules, review the upstream rule and license changes, verify the pinned scriptlet archive, and extract its `package/dist` directory. Run the generator with the extracted entry point:

```sh
node chromium/adblock/generate-youtube-script.mjs /path/to/package/dist/index.js > chromium/embedder/aven_youtube_player_script.inc
```

The browser build uses the checked-in output. The engine smoke fixtures cover network request blocking, host exceptions, and counters. [Native checks](../Sources/AvenUI/EngineSmoke.swift)

On iPhone and iPad, Aven compiles separate WebKit network rule lists using the same pinned EasyList and EasyPrivacy inputs. The translation covers compatible hostname and URL patterns, resource types, frame-origin conditions for subresources and their representable exceptions. WebKit’s fetch and ping types handle compatible XHR, Fetch and HTML link-audit pings. The iPhone simulator sent a JavaScript `navigator.sendBeacon()` request that the same `$ping` rule blocked for a link-audit ping. Top-level web addresses stay available once the selected policy is ready, while matching subresources and child documents can be blocked. Aven’s exact-host exceptions are applied separately within each category. WebKit’s supported options and resource classification can yield different matches from Chromium. Mobile does not run Chromium’s YouTube player scriptlets, cosmetic selectors, redirects, header rewrites, or per-document counters. During rule preparation or a failed update, loaded documents can start new subresource requests under their previous filters. Open connections and long-running transfers can continue. Aven pauses page navigation until it can install the requested rules. Aven does not change WebKit authentication or TLS enforcement. [Privacy behavior](UI_BEHAVIOR.md#iphone-and-ipad) · [WebKit translation](../Sources/AvenWebKit/WebKitBlockingRules.swift)

## Window appearance and site styles

Window opacity, grain, and per-Space themes affect Aven's backdrop. A separate **Web Transparency** switch controls whether eligible websites can use that backdrop. It defaults off. Reduce Transparency makes the native backdrop opaque. [Space appearance](UI_BEHAVIOR.md#space-appearance-and-window-backdrop) · [Site settings](UI_BEHAVIOR.md#general-and-site-transparency)

The regular browser offers bundled transparency and cleanup styles, exact-host preferences, and custom CSS. Supported cleanup blocks default on while web styling is enabled. A site's background switch can restore its opaque background while keeping cleanup. Turning web styling off leaves explicitly enabled cleanup in effect. Reset removes the site's overrides. Sites may change their layouts independently of the catalog.

Bundled styles work offline. **Update now** fetches the community CSS catalog explicitly. Automatic checks require enabling **Automatically update community styles**. When enabled, Aven checks on startup when due and polls hourly, with at least 24 hours between successful checks. Requests use an ephemeral session, a bounded response, and same-origin HTTPS redirects. Failed downloads leave the existing catalog in place. User preferences stay separate from downloaded styles. [Catalog updater](../Sources/AvenKit/StyleCatalogUpdates.swift) · [Style updater tests](../Tests/AvenKitTests/StyleCatalogUpdateTests.swift) · [Catalog provenance](PROVENANCE.md#bundled-content-and-licenses)

## Site permissions and extensions

Chromium supplies permission requests, the requesting and embedding origins, and the available actions. Aven presents them in the eligible page host. Temporary grants appear only when Chromium supports them. Closing the panel dismisses the pending request. [Permission behavior](UI_BEHAVIOR.md#page-actions-trust-and-extensions) · [Permission bubble](../Sources/AvenUI/PermissionBubble.swift)

Aven runs the active profile's extension actions through Chromium and hosts their live popups. The private window requires Chromium's explicit private-access opt-in. Spanning extensions use the original profile's popup context and split extensions use the private context. Pin order is saved per profile. Extension side panels, popup eyedropper UI, and some tab and window APIs still depend on Chromium window integration. Third-party extension and Web Store compatibility need broader verification. [Extension actions](../Sources/AvenUI/ExtensionActions.swift) · [Native embedder](../chromium/embedder/aven_extensions.mm)

On iOS and iPadOS 18.4 or later, Website Styles imports unpacked manifest version 2 or 3 folders that declare only UTF-8 CSS for top-level documents at exact HTTP or HTTPS hosts. Aven validates the manifest with WebKit, copies only the manifest and referenced root-level CSS, and limits each import to 2 MiB. Within a folder, each declaration lists unique sites and CSS files. Each website can enable at most 64 stylesheet occurrences and 512 KiB of stylesheet text across its profile’s active packages. The 256-occurrence folder limit counts all site and stylesheet pairs. An over-limit change keeps the prior grants and styles. Fixed browser code in an isolated content world adds the approved CSS to the matching regular document as style elements. The page can read their stylesheet text. The website’s own policy applies to inline styles and resource requests. The document’s base URL resolves relative CSS references, including @import and image resources. CSS can use absolute remote resource URLs when the site permits them. The copy contains no package-relative asset loader. Scripts, background work, popup actions, wildcard grants, extension APIs and the Chromium Web Store remain outside this mobile feature.

The workspace saves install and grant decisions in one write. Changes refresh each existing regular view for that profile and update fresh documents on navigation. Removing a profile removes its registrations and locally owned folder copies. Workspace restore keeps only this device’s registrations for the profiles it retains. Valid backups and recovery exports omit styles and grants. Private views have no stylesheet publication.

The 15 November 2026 public WebKit comparison observed native WKWebExtension CSS on the initial eligible document and after a cross-origin return. A distinct same-origin navigation dropped that CSS even after public tab notifications and document_start. An already-injected script timer survived both live grant revocation and unload. Separately, authored iOS 26.5 controls confirmed the inline style element path honors style-src while preserving the page’s own adopted stylesheet and form during style removal. App distribution approval for importing user packages remains separate. [Apple WKContentWorld](https://developer.apple.com/documentation/webkit/wkcontentworld) · [Native extension controller](https://developer.apple.com/documentation/webkit/wkwebextensioncontroller) · [Apple App Review](https://developer.apple.com/app-store/review/guidelines/#software-requirements) · [Simulator workflow](../platforms/ios/UITests/MobileExtensionUITests.swift)

## Passwords and autofill

Settings changes password and autofill preferences for the selected Chromium profile. Chromium owns credential matching, storage, autofill, and saved-item management. The Swift bridge carries preference values, management state, and the save prompt's origin and decision. Credentials stay outside workspace exports.

Password fill and save in Aven require a regular profile, secure HTTPS, and a form origin matching the top-level origin. Save also requires a visible eligible page in the key window and a matching credential realm. Aven revalidates the request at acceptance. Automatic sign-in and automatic password leak checks default off. [Passwords and Autofill settings](UI_BEHAVIOR.md#passwords--autofill) · [Prompt behavior](UI_BEHAVIOR.md#browser-owned-and-operating-system-surfaces)

The native suite checks preference writes and profile isolation. Trusted HTTPS save, update, fill after restart, saved-item management, and OS authentication still need release verification. [Native checks](../Sources/AvenUI/EngineSmoke.swift)

## Media and protected content

Chromium owns video and Document Picture in Picture. Aven can float a live meeting page when active media or capture coincides with an established WebRTC connection or a Media Session hang-up action. Site-provided Document PiP takes priority. The fallback keeps the live page, so the layout and controls depend on the site. Normal browser permissions and playback restrictions apply. Hosted meeting services, screen sharing, and physical trackpad gestures still need manual verification. [Playback controls and Picture in Picture](UI_BEHAVIOR.md#playback-controls-and-picture-in-picture)

On iPhone and iPad, compatible sites can enter the system’s video Picture in Picture through WebKit. Aven’s Page Media can also ask WebKit to float the original playing video from the selected regular tab when WebKit supports it, the video allows it, and the main document has a single eligible player. WebKit owns the original player and the operating system owns the floating controls. [Mobile Page Media](UI_BEHAVIOR.md#iphone-and-ipad)

Chromium's encrypted-media setting remains enabled by default, but Widevine is omitted until licensed provisioning is configured. Websites requiring Widevine cannot play that protected content. The former development opt-in is unavailable; macOS retains common MP4 codecs and the public Clear Key test path.

The smoke fixture tests audio and video decryption through Chromium's public Clear Key samples. Google Widevine product provisioning and distribution rights remain pending. Commercial-service compatibility requires testing with the licensed component. [Protected-media fixtures](../tools/fixtures/README.md#protected-media-fixtures) · [Google Widevine access](https://developers.google.com/widevine/access)
