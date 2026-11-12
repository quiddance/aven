# Site permission prompts

When a page asks for permission, Aven opens a bubble from the Page Actions button in its address bar. The bubble identifies the requesting origin, names the requested access, and identifies the embedding origin when it differs. A hidden sidebar reveals itself for the prompt without changing the saved sidebar setting. Glance and Quick View anchor the bubble to a Page Actions button in their own chrome.

Allow and Don’t Allow use Chromium’s normal site permission settings. Allow This Time appears for requests that support temporary grants. Closing the bubble without choosing dismisses the request. Chromium cancels obsolete requests on navigation and can re-present pending requests when their tab becomes visible again. Chromium’s quieter requests are available from the Page Actions button and open on click. macOS may still prompt separately for app-level access.

## Provenance

The behavior comes from the Aven product request of 9 November 2026. Implementation was based on the pinned Chromium revision and Apple’s public AppKit API. The Chromium permission request manager continues to own checks, grouping, grant persistence, and request lifetime. Aven’s ABI 23 bridge exposes only the origin, prompt text, and decisions to the Swift UI. No proprietary third-party implementation research was used.

- [Chromium permission prompt interface at Aven’s pinned revision](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/components/permissions/permission_prompt.h)
- [Chromium permission request manager at Aven’s pinned revision](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/components/permissions/permission_request_manager.cc)
- [Apple NSPopover anchor API](https://developer.apple.com/documentation/appkit/nspopover/show%28relativeto%3Aof%3Apreferrededge%3A%29)

Implementation lives in `Sources/AvenUI/PermissionBubble.swift`, `chromium/embedder/aven_engine.mm`, and the permission prompt factory hook in `chromium/patches/native-ui.patch`. Browser smoke coverage lives in `Sources/AvenUI/EngineSmoke.swift` and `tools/smoke.py`.

Verified on 9 November 2026 with 143 app tests, 33 tooling tests, and 79 browser checks on both the signed build and its saved copy. The permission checks exercise temporary camera and microphone access with fake devices, denial on a separate origin, a location prompt with a hidden right sidebar, stale-request invalidation after navigation, and notification approval.
