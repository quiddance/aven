# Aven architecture

On Apple Silicon macOS 14 or newer, Aven runs a native SwiftUI and AppKit client inside Chromium's browser process. Chromium's renderer, network, GPU, and utility processes remain separate. On iOS and iPadOS 17 or newer, a universal iPhone/iPad application hosts WebKit in SwiftUI. The [UI reference](UI_BEHAVIOR.md) describes the native controls and their behavior.

## Boundaries

| Layer | Owns |
|---|---|
| [AvenCore](../Sources/AvenCore) | Portable workspace models, validation, navigation input, and projections for the sidebar, search results, and split layouts. SwiftPM exposes this target independently of the macOS client. |
| [AvenKit](../Sources/AvenKit) | macOS live page coordination, browser profiles, import, settings, and downloads. |
| [AvenMobile](../Sources/AvenMobile) | iPhone and iPad browser scene, workspace coordination, and UIKit integration. |
| [AvenWebKit](../Sources/AvenWebKit) | WebKit page lifecycle, navigation events, data stores, dialogs, and downloads. |
| [AvenUI](../Sources/AvenUI) | Native windows, menus, browser views, and the AppKit host for Chromium pages. |
| [Chromium integration](../chromium/embedder) | Browser startup, profile contexts, WebContents, Chromium-owned services, and the native embedder. |

Chromium starts first and loads `AvenUI.dylib`. The [Objective-C bridge](../chromium/bridge/include/AvenBridge.h) exposes protocols and AppKit types. Chromium's C++ types and ownership stay on the embedder side. Calls share an address space and a main UI thread. AvenKit rejects an incompatible bridge version. The [interface preview](../Sources/AvenPreview) runs without a page engine.

Both hosts use the [AvenCore driver contract](../Sources/AvenCore/BrowserDriver.swift) for page creation and retirement. Each host keeps the native page type and engine-specific capabilities. The mobile build links AvenCore and the WebKit driver without the AppKit or Chromium bridge targets. The macOS startup path supplies the Chromium driver through the existing bridge. Workspace snapshot IO and split geometry are shared.

## Workspace and profiles

Each Space refers to one profile. Spaces sharing a profile share its browser storage. Switching a Space to another profile asks its live pages for unload approval and gives its tabs new page identities. Chromium profile contexts stay alive until shutdown, so switching away from a profile can preserve its session cookies. Moving a tab across profiles also requires closing its old page with unload approval. Moving it within a profile can retain the live page.

Regular windows share the workspace and live-page registry but keep their own selection and placement. Private windows use a separate temporary workspace and an off-the-record Chromium context. Each tab has at most one live view. Aven can transfer that view between hosts without reloading its document. Split groups store the ordered tab IDs and layout, with two to four live panes. Native focus determines which pane receives tab commands. [Regular windows](../Sources/AvenKit/RegularWindows.swift) · [Split layouts](../Sources/AvenCore/SplitLayout.swift) · [Page host](../Sources/AvenUI/PageHost.swift)

Workspace JSON stores tabs, pins, folders, Spaces, profile references, and preferences. It strips URL credentials on load and save. Optional session restore also stores window placement and bounded HTTP(S) navigation stacks. Portable workspace exports omit window placement, navigation stacks, credentials, and Chromium profile data. [Workspace model](../Sources/AvenCore/Workspace.swift) · [Import and restore](MIGRATION.md)

Downloads use Chromium's per-profile transfers. Aven indexes local files in SQLite with FTS5, tracks moves and removals, and rechecks file identity before opening, revealing, or previewing a file. Archived tabs are workspace data. Clearing a profile's archive and clearing Chromium browsing data are separate actions. [Downloads](../Sources/AvenKit/Downloads.swift) · [Library](UI_BEHAVIOR.md#library-downloads-and-media)

## Page lifecycle and navigation

The embedder owns each live WebContents, its delegate, and the AppKit view. Hiding a page updates both Chromium visibility and the native view. Aven separates unload approval from page destruction and defers removal from the engine registry until native close callbacks unwind. Shutdown detaches pages and delegates before Chromium tears down the browser process. [Store](../Sources/AvenKit/AvenStore.swift) · [Embedder](../chromium/embedder/aven_engine.mm)

The command bar resolves direct addresses, web searches, existing tabs, and registered macOS app links. App links open through Launch Services. Quick View and Glance can adopt an existing live page into a tab when the destination uses the same profile. Chromium owns web-originated navigation and popup policy. Cross-profile GET reroutes, web-triggered previews, and hover previews use an opaque initiator. A site that relies on Strict cookies may require opening its address directly. [Navigation input](../Sources/AvenCore/NavigationInput.swift) · [Link routing](../Sources/AvenKit/SettingsStore.swift) · [Quick View](UI_BEHAVIOR.md#quick-view)

Chromium retains its application delegate and termination machinery. Aven integrates unload approval, Dock reopen, native window restore, and standard menu routing with that lifecycle. The startup patch opens Aven's native window and retains the upstream path for Chromium integration tests. Some browser-owned surfaces still depend on upstream window support. [Startup patch](../chromium/patches/native-ui.patch) · [Window controller](../Sources/AvenUI/AvenWindow.swift)

## Browser services and release limits

Aven's startup patch disables Chromium Sync, AI Mode, and the translation-prompt ranker. The network time service runs on demand for certificate date diagnostics. Component update checks remain available with event pings disabled. Reader uses Chromium's article extraction and Apple Translation on supported macOS versions. [Startup patch](../chromium/patches/native-ui.patch) · [Reader view](../Sources/AvenUI/ReaderView.swift)

The borderless browser draws its own content corners. It also reports the radius to macOS through an optional AppKit selector when the selector is available and has the expected signature. Content clipping remains available without that selector. [Window implementation](../Sources/AvenUI/AvenWindow.swift) · [Window radius reference](https://github.com/M4cs/yarm#how-it-works)

Development component builds rely on their build-output directory. A distributable app needs a self-contained build, distribution signing, notarization, update testing, full privacy and network verification, and the release checks in the [project policy](../AGENTS.md#aven--clean-implementation-and-research-policy). See [Chromium builds](CHROMIUM_UPDATES.md), [app updates](APP_UPDATES.md), and [sources and release checks](PROVENANCE.md).
