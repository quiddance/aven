# Aven architecture

On macOS, Aven runs a native SwiftUI and AppKit client inside Chromium's browser process. The Mac target requires Apple silicon and macOS 14 or newer. Chromium's renderer, network, GPU, and utility processes remain separate. The [UI reference](UI_BEHAVIOR.md) describes the native controls and their behavior.

## Repository layout

| Path | Contents |
|---|---|
| [`core/`](../core) | Portable Swift AvenCore sources and tests. Keep native views, engine objects, and OS services in the clients. |
| [`platforms/macos/`](../platforms/macos) | SwiftUI and AppKit client, native tests, and macOS Chromium pin, build arguments, bridge, embedder, and patches. |
| [`platforms/windows/`](../platforms/windows) and [`platforms/linux/`](../platforms/linux) | Windows and Linux client directories. Put each platform's build configuration and tests with its client. |
| [`platforms/desktop/`](../platforms/desktop) | Shared Windows and Linux prototype presentation state, CEF configuration, and the separate pinned Chromium source build entry point. |
| [`platforms/ios/`](../platforms/ios) | iPhone and iPad app, XcodeGen specification, WebKit renderer and tests. |
| [`platforms/android/`](../platforms/android) | Planned Android client. |
| [`chromium/adblock/`](../chromium/adblock), [`updater/`](../updater), and [`assets/`](../assets) | Shared content blocker, update helper, and artwork. |

The root [Swift package](../Package.swift) exposes AvenCore and includes the existing native targets when built on macOS. Repository entry points live in [`tools/`](../tools). The current engine, preview, and browser smoke commands drive the macOS client from the repository root. Each new platform can add its own build entry points when its toolchain is ready.

## Boundaries

| Layer | Owns |
|---|---|
| [AvenCore](../core/Sources/AvenCore) | Portable workspace models, validation, navigation input, and projections for the sidebar, search results, and split layouts. SwiftPM exposes this target independently of the macOS client. |
| [AvenBrowser](../platforms/ios/Sources/AvenBrowser) | iPhone and iPad workspace, UIKit scenes, SwiftUI views and hardware keyboard commands. |
| [AvenWebKit](../platforms/ios/Sources/AvenWebKit) | WebKit page hosting, navigation, history, content blocking and downloads. |
| [AvenKit](../platforms/macos/Sources/AvenKit) | Workspace persistence, live page coordination, browser profiles, import, settings, and downloads. |
| [AvenUI](../platforms/macos/Sources/AvenUI) | Native windows, menus, browser views, the AppKit host for Chromium pages and the optional [managed services adapter](MANAGED_SERVICES.md). |
| [Chromium integration](../platforms/macos/chromium/embedder) | Browser startup, profile contexts, WebContents, Chromium-owned services, and the native embedder. |

Chromium starts first and loads `AvenUI.dylib`. The [Objective-C bridge](../platforms/macos/chromium/bridge/include/AvenBridge.h) exposes protocols and AppKit types. Chromium's C++ types and ownership stay on the embedder side. Calls share an address space and a main UI thread. AvenKit rejects an incompatible bridge version. The [interface preview](../platforms/macos/Sources/AvenPreview) runs without a page engine.

## Windows and Linux translation

The macOS SwiftUI hierarchy is the source for the native shell translation. Windows composes the shell in WinUI 3 and embeds Chromium through a native page host. Linux composes the shell and its live page in Chromium Views on Ozone. [Shared appearance values](../platforms/desktop/prototype/appearance.h) describe dimensions, color roles, and command-bar geometry drawn from the Swift client. [Desktop AvenStore](../platforms/desktop/prototype/aven_store.h) owns transient presentation state. The platform adapters own native events, focus, animation, and Chromium page handles. Swift AvenCore remains the common source of durable state and portable browser logic across all platforms.

[AvenCoreDesktopBridge](../core/Sources/AvenCoreDesktopBridge) exports a C ABI from Swift 6.3 and later. Linked CEF prototypes use the original navigation resolver, `BrowserSession`, `Workspace` transactions and sidebar projections, and a `CommandBarSession` for local results. Linux Views creates regular child windows from Ctrl+N and **Show in New Window**, with independent Space and tab selection and live Chromium view transfers. Windows WinUI can create independently addressed native windows. Its CEF browser prototype currently presents one regular browsing window. The shared Swift owner holds one exclusive writer lock, saves shared changes with the primary selection, and publishes after a successful write. The C++ adapters pass stable Swift identifiers to the native views and validate HTTP(S) destinations before Chromium navigation. The unlinked CEF build uses in-memory tabs and a CEF navigation resolver. [Child session ABI](../core/Sources/AvenCoreDesktopBridge/DesktopRegularWindow.swift) · [C++ adapters](../platforms/desktop/prototype/workspace.h) · [Linux native evidence](UI_BEHAVIOR.md#linux-swift-backed-workspace-prototype) · [Windows native evidence](UI_BEHAVIOR.md#windows-swift-linked-prototype)

The desktop private-window ABI creates an independent in-memory `BrowserSession`. Its search engine, local provider definitions and sidebar side come from the initiating regular window’s active Space. The parent profile UUID identifies the original profile for the native engine. Private rows use a separate temporary profile UUID, and callbacks carry a fresh session generation. The ABI has no save path and its command bar requests no browser history or remote suggestions. A native adapter will need a verified off-the-record Chromium context and unload-aware teardown before offering Private Browsing. [Private session ABI](../core/Sources/AvenCoreDesktopBridge/DesktopPrivateWindow.swift) · [Verification](DESKTOP_PORT.md)

The [source-build entry point](../platforms/desktop/build.py) stages a separate browser target in pinned Chromium. Its Windows window adapter hosts the WinUI DLL through a XAML Island, while the Linux source build uses a separate Views layout. With `--aven-desktop --aven-desktop-swift`, the shared [Desktop browser integration](../platforms/desktop/chromium/desktop.cc) loads the Swift bridge at browser startup. Swift owns saved tab identities, active Space and tab selection, Workspace close actions, and command results. Chromium owns the live pages, serves history queries in the corresponding profile, and checks main-frame requests and redirects against Swift's effective-profile policy. The startup Chromium profile directory still contains Workspace metadata. Swift profile UUIDs map to separate regular Chromium `Profile <UUID>` directories, including the effective profile of an explicitly bound tab. Complete source-build browser verification remains pending, separate from CEF and ABI fixtures. [Source-build behavior](UI_BEHAVIOR.md#first-linux-and-windows-clients) · [Module crosswalk](DESKTOP_PORT.md)

On macOS, Chromium installs the Seatbelt profile for a sandboxed helper before loading its engine library and checks sandbox state at content startup. Aven's shared helper policy denies reading or mapping `Contents/Frameworks/AvenUI.dylib`. The browser rejects launch switches that turn off renderer or GPU sandboxing or move those roles into the browser process. The network service stays out of process and keeps its sandbox when a previous launch fails. The browser process remains the trusted Chromium broker. A compromise in that process can reach the Swift client and workspace. An OS-enforced boundary for the client would require moving it to a different process and designing a restricted interface for page presentation and input.

The 12 November 2026 implementation uses Aven's [startup and Seatbelt patch](../platforms/macos/chromium/patches/native-ui.patch), the pinned Chromium [helper launcher](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/app/chrome_exe_main_mac.cc), [common sandbox policy](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/sandbox/policy/mac/common.sb), and [network service selection](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/net/system_network_context_manager.cc). macOS library validation and release signing are separate controls. [Apple Hardened Runtime documentation](https://developer.apple.com/documentation/security/hardened-runtime)

On a signed Chromium 158.0.8127.18 development build, the `--check-helper-sandboxes` profile smoke test observed separate renderer, GPU, and network helpers with Seatbelt active. macOS denied file reads and executable mapping of the UI library for all three roles. The temporary profile contained a previous network-helper failure and explicitly requested both disallowed network modes. The profile isolation and redirect checks passed, and four separate startup checks rejected the sandbox-disabling and in-process launch switches. [Browser smoke driver](../tools/smoke.py)

## Workspace and profiles

Each Space refers to one profile. Spaces sharing a profile share its browser storage. Switching a Space to another profile asks its live pages for unload approval and gives its tabs new page identities. Chromium profile contexts stay alive until shutdown, so switching away from a profile can preserve its session cookies. Moving a tab across profiles also requires closing its old page with unload approval. Moving it within a profile can retain the live page.

Regular windows share the workspace and live-page registry but keep their own selection and placement. Private windows use a separate temporary workspace and an off-the-record Chromium context. Each tab has at most one live view. Aven can transfer that view between hosts without reloading its document. Split groups store the ordered tab IDs and layout, with two to four live panes. Native focus determines which pane receives tab commands. [Regular windows](../platforms/macos/Sources/AvenKit/RegularWindows.swift) · [Split layouts](../core/Sources/AvenCore/SplitLayout.swift) · [Page host](../platforms/macos/Sources/AvenUI/PageHost.swift)

Workspace JSON stores tabs, pins, folders, Spaces, profile references, and preferences. It strips URL credentials on load and save. Optional session restore also stores window placement and bounded HTTP(S) navigation stacks. Portable workspace exports omit window placement, navigation stacks, credentials, and Chromium profile data. [Workspace model](../core/Sources/AvenCore/Workspace.swift) · [Import and restore](MIGRATION.md)

Downloads use Chromium's per-profile transfers. Aven indexes local files in SQLite with FTS5, tracks moves and removals, and rechecks file identity before opening, revealing, or previewing a file. Archived tabs are workspace data. Clearing a profile's archive and clearing Chromium browsing data are separate actions. [Downloads](../platforms/macos/Sources/AvenKit/Downloads.swift) · [Library](UI_BEHAVIOR.md#library-downloads-and-media)

## Page lifecycle and navigation

The embedder owns each live WebContents, its delegate, and the AppKit view. Hiding a page updates both Chromium visibility and the native view. Aven separates unload approval from page destruction and defers removal from the engine registry until native close callbacks unwind. Shutdown detaches pages and delegates before Chromium tears down the browser process. [Store](../platforms/macos/Sources/AvenKit/AvenStore.swift) · [Embedder](../platforms/macos/chromium/embedder/aven_engine.mm)

The command bar resolves direct addresses, web searches, existing tabs, and registered macOS app links. App links open through Launch Services. Quick View and Glance can adopt an existing live page into a tab when the destination uses the same profile. Chromium owns web-originated navigation and popup policy. Cross-profile GET reroutes, web-triggered previews, and hover previews use an opaque initiator. A site that relies on Strict cookies may require opening its address directly. [Navigation input](../core/Sources/AvenCore/NavigationInput.swift) · [Link routing](../platforms/macos/Sources/AvenKit/SettingsStore.swift) · [Quick View](UI_BEHAVIOR.md#quick-view)

Chromium retains its application delegate and termination machinery. Aven integrates unload approval, Dock reopen, native window restore, and standard menu routing with that lifecycle. The startup patch opens Aven's native window and retains the upstream path for Chromium integration tests. Some browser-owned surfaces still depend on upstream window support. [Startup patch](../platforms/macos/chromium/patches/native-ui.patch) · [Window controller](../platforms/macos/Sources/AvenUI/AvenWindow.swift)

## Browser services and release limits

Aven's startup patch disables Chromium Sync, AI Mode, and the translation-prompt ranker. The network time service runs on demand for certificate date diagnostics. Component update checks remain available with event pings disabled. Reader uses Chromium's article extraction and Apple Translation on supported macOS versions. [Startup patch](../platforms/macos/chromium/patches/native-ui.patch) · [Reader view](../platforms/macos/Sources/AvenUI/ReaderView.swift)

The borderless browser draws its own content corners. It also reports the radius to macOS through an optional AppKit selector when the selector is available and has the expected signature. Content clipping remains available without that selector. [Window implementation](../platforms/macos/Sources/AvenUI/AvenWindow.swift) · [Window radius reference](https://github.com/M4cs/yarm#how-it-works)

Development component builds rely on their build-output directory. A distributable app needs a self-contained build, distribution signing, notarization, update testing, full privacy and network verification, and the release checks in the [project policy](../AGENTS.md#aven--clean-implementation-and-research-policy). See [Chromium builds](CHROMIUM_UPDATES.md), [app updates](APP_UPDATES.md), and [sources and release checks](PROVENANCE.md).
