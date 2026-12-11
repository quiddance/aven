# Site controls and browser services

[Page Actions and site trust](UI_BEHAVIOR.md#page-actions-trust-and-extensions) describes the controls in the browser. This guide covers how their settings apply, what Chromium owns, and the limits of each feature.

## Content blocking

Aven enables ad and tracker blocking by default. The switches are independent. Site exceptions match the top-level hostname across profiles and ports. Subdomains have separate settings. Reload the page after changing a switch or exception.

The Rust adapter matches bundled EasyList and EasyPrivacy rules against HTTP(S) subresources and redirects. Rules apply to the main document's subresources and embedded frames. Top-level navigation remains available. Categories can overlap. On macOS, counts are per document and count canceled network requests; Windows does not yet expose those counters. [Rust adapter](../chromium/adblock/src/lib.rs) · [macOS request integration](../platforms/macos/chromium/embedder/aven_content_blocking.mm) · [Windows request integration](../platforms/windows/chromium/content_blocking.cc)

Windows Privacy settings use the same shared preferences and bundled rules, including in private windows. Adding an existing exception preserves its current allowances. Turning off both allowances removes that exception. Invalid entries and failed saves leave the effective settings unchanged. If the packaged blocking engine is unavailable, the controls explain the problem and are disabled. [Windows editor](../platforms/windows/WinUI/ContentBlockingSettings.h) · [Shared bridge tests](../core/Tests/AvenCoreDesktopBridgeTests/DesktopContentBlockingTests.swift) · [Windows request fixture](../platforms/windows/Tests/content_blocking_server.py)

When ad blocking is enabled for the host, Aven also runs bundled YouTube player scriptlets at document start on top-level HTTPS pages at `youtube.com`, `www.youtube.com`, and `m.youtube.com`. They filter selected ad fields in player data. That filtering is outside the network counters and covers only the selected player rules. [Generated script](../platforms/macos/chromium/embedder/aven_youtube_player_script.inc) · [Filter sources and licenses](PROVENANCE.md#bundled-content-and-licenses)

To refresh the player rules, review the upstream rule and license changes, verify the pinned scriptlet archive, and extract its `package/dist` directory. Run the generator with the extracted entry point:

```sh
node chromium/adblock/generate-youtube-script.mjs /path/to/package/dist/index.js > platforms/macos/chromium/embedder/aven_youtube_player_script.inc
```

The browser build uses the checked-in output. The engine smoke fixtures cover network request blocking, host exceptions, and counters. [Native checks](../platforms/macos/Sources/AvenUI/EngineSmoke.swift)

## Window appearance and site styles

Window opacity, grain, and per-Space themes affect Aven's backdrop. A separate **Web Transparency** switch controls whether eligible websites can use that backdrop. It defaults off. Reduce Transparency makes the native backdrop opaque. [Space appearance](UI_BEHAVIOR.md#space-appearance-and-window-backdrop) · [Site settings](UI_BEHAVIOR.md#general-and-site-transparency)

The regular browser offers bundled transparency and cleanup styles, exact-host preferences, and custom CSS. Supported cleanup blocks default on while web styling is enabled. A site's background switch can restore its opaque background while keeping cleanup. Turning web styling off leaves explicitly enabled cleanup in effect. Reset removes the site's overrides. Sites may change their layouts independently of the catalog.

Bundled styles work offline. **Update now** fetches the community CSS catalog explicitly. Automatic checks require enabling **Automatically update community styles**. When enabled, Aven checks on startup when due and polls hourly, with at least 24 hours between successful checks. Requests use an ephemeral session, a bounded response, and same-origin HTTPS redirects. Failed downloads leave the existing catalog in place. User preferences stay separate from downloaded styles. [Catalog updater](../platforms/macos/Sources/AvenKit/StyleCatalogUpdates.swift) · [Style updater tests](../platforms/macos/Tests/AvenKitTests/StyleCatalogUpdateTests.swift) · [Catalog provenance](PROVENANCE.md#bundled-content-and-licenses)

## Site permissions and extensions

Chromium supplies permission requests, the requesting and embedding origins, and the available actions. Aven presents them in the eligible page host. Temporary grants appear only when Chromium supports them. Closing the panel dismisses the pending request. [Permission behavior](UI_BEHAVIOR.md#page-actions-trust-and-extensions) · [Permission bubble](../platforms/macos/Sources/AvenUI/PermissionBubble.swift)

Aven runs the active profile's extension actions through Chromium and hosts their live popups. The private window requires Chromium's explicit private-access opt-in. Spanning extensions use the original profile's popup context and split extensions use the private context. Pin order is saved per profile. Extension side panels, popup eyedropper UI, and some tab and window APIs still depend on Chromium window integration. Third-party extension and Web Store compatibility need broader verification. [Extension actions](../platforms/macos/Sources/AvenUI/ExtensionActions.swift) · [Native embedder](../platforms/macos/chromium/embedder/aven_extensions.mm)

## Passwords and autofill

Settings changes password and autofill preferences for the selected Chromium profile. Chromium owns credential matching, storage, autofill, and saved-item management. The Swift bridge carries preference values, management state, and the save prompt's origin and decision. Credentials stay outside workspace exports. On macOS, **Show built-in password suggestions** independently controls Chromium’s password suggestion menu, including closing a currently open menu when disabled. Saved credentials, automatic filling, save/sign-in preferences, extension permissions and address/payment suggestions are unchanged.

Password fill and save in Aven require a regular profile, secure HTTPS, and a form origin matching the top-level origin. Save also requires a visible eligible page in the key window and a matching credential realm. Aven revalidates the request at acceptance. Automatic sign-in and automatic password leak checks default off. [Passwords and Autofill settings](UI_BEHAVIOR.md#passwords--autofill) · [Prompt behavior](UI_BEHAVIOR.md#browser-owned-and-operating-system-surfaces)

Address save/update uses Aven's custom prompt for regular, secure, visible pages with address autofill enabled. It shows the full proposed address and contacts, and the saved details when updating. Only explicit confirmation permits Chromium to save; cancellation or loss of the requesting document/page resolves without saving. Account migration prompts are suppressed. See [address prompt behavior and verification](UI_BEHAVIOR.md#passwords--autofill).

The native suite checks preference writes and profile isolation. Trusted HTTPS save, update, fill after restart, saved-item management, and OS authentication still need release verification. [Native checks](../platforms/macos/Sources/AvenUI/EngineSmoke.swift)

## Media and protected content

Chromium owns video and Document Picture in Picture. Aven can float a live meeting page when active media or capture coincides with an established WebRTC connection or a Media Session hang-up action. Site-provided Document PiP takes priority. The fallback keeps the live page, so the layout and controls depend on the site. Normal browser permissions and playback restrictions apply. Hosted meeting services, screen sharing, and physical trackpad gestures still need manual verification. [Playback controls and Picture in Picture](UI_BEHAVIOR.md#playback-controls-and-picture-in-picture)

Chromium's encrypted-media setting remains enabled by default, but Widevine is omitted from all desktop build configurations until licensed provisioning is configured. Sites requiring Widevine cannot play that protected content. Common MP4 codecs and the Clear Key test path remain available on macOS. The former development marker no longer enables Widevine; the development launcher rejects its old switch and the standard Mac launcher retires saved opt-ins. [Mac build flags](../platforms/macos/chromium/args.gn) · [Linux build flags](../platforms/linux/args.gn) · [Windows build flags](../platforms/windows/args.gn) · [Development launcher](../tools/run.py) · [Mac launcher](../tools/macos_run.py)

The smoke fixture tests audio and video decryption through Chromium's public Clear Key samples. Google Widevine product provisioning and distribution rights remain pending. Commercial-service compatibility requires testing with the licensed component. [Protected-media fixtures](../tools/fixtures/README.md#protected-media-fixtures) · [Google Widevine access](https://developers.google.com/widevine/access)
