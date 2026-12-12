# Extract the shared Aven browser core

**Priority P1. Effort large. Risk high around page identity, callback ordering, and persistence.** Read the [AvenKit inventory](avenkit-inventory.md), [AvenUI inventory](avenui-inventory.md), and [verification guide](verification.md) with this plan. All three are part of the handoff. Run from the browser checkout root unless a command specifies otherwise.

This is the shared architecture and compatibility contract. Use the [seven detailed execution plans](README.md#execution-order) for ordered steps, per-step checks and phase acceptance.

## Outcome and scope

The macOS app exercises the same shared Swift logic that future Windows and Linux frontends will consume. One implementation owns the workspace, validation, business decisions, commands, effects, and feature state. The macOS app keeps its current UX, storage compatibility, observable behavior, entry points, and public and test-visible symbols. Chromium retains authority over browser operations. The frontend consumes state and results and supplies native UI and OS adapters.

Production changes may reach `Package.swift`, `platforms/macos/Sources/AvenKit`, `platforms/macos/Sources/AvenUI` outside the frozen `EngineSmoke.swift`, and the new portable core target. Make focused build changes only where the extracted package or resources require them. Cross-platform UI construction, Chromium porting, changes to the persistence format, a toolkit or styling migration, dependency replacements, updater protocol changes, and platform feature parity work are outside this migration. Existing test cases, the in-app E2E driver, and fixtures stay byte-for-byte identical. Add portable tests in a new target for cases that need a platform-free driver. Follow [AGENTS.md](../AGENTS.md) and scope formatting to changed source files.

## Target ownership

| Owner | Responsibilities | Boundary |
|---|---|---|
| **Shared Swift core** | Canonical workspace and per-window/session selection, domain validation, commands, navigation intent, profile and privacy policy, persistence and migration policy, projections, async feature state, and requests requiring a native response | Typed commands, read-only snapshots, events, and narrow dependency ports |
| **Chromium integration** | Profile contexts, network and storage, live `WebContents` and native surfaces, load and history execution, downloads, extensions, permission objects, media/PiP, unload, credentials, DevTools, content-blocker and renderer execution | Typed values and opaque page/request IDs cross the product boundary. Keep Chromium objects and callback conventions in the integration. |
| **Native client and adapters** | Rendering, motion, drag capture, native hit testing, focus and accessibility presentation, page attachment and coordinates, app/window/menu lifecycle, shortcuts and platform services | Map platform input to semantic intents. Render the shared state, return user decisions by request ID, and execute OS effects. |

Use one portable `AvenCore` Swift target in `Package.swift`. Register its tests on all hosts, and register the existing `AvenKit`, `AvenUI`, `AvenBridge`, preview and macOS test targets on macOS. Keep the current macOS products, Swift language mode and deployment target. Verify with native Windows and Linux SwiftPM jobs. Keep an additional runtime or ABI artifact out of the macOS app until there is an actual consumer and a packaging test. The existing link product is `AvenUI.dylib`, built by `tools/engine.py`.

### Client contract

The names below describe the contract. Fit them to the existing types and avoid duplicate models or generic message buses. Swift clients can call typed functions directly.

| Surface | Inputs | Read state and results |
|---|---|---|
| Workspace and window | Create/edit/select/move Space or profile, select/move/pin/group/close tab, archive/restore, assign split panes, select library, open/close window | Stable IDs, ordered sidebar sections and rows, effective profile, selection, visible pane IDs, pending status, action eligibility |
| Navigation and command bar | Edit text, query/submit command or result, find/reload/back/forward, explicit action vs renderer-originated link | Request identity and originating profile/window, ranked results, page title/committed URL/loading/security/history availability, find and reader state |
| Page/session workflows | Engine callbacks, transfer or promote auxiliary page, cancel/dismiss, reply to request | Live page IDs, source/owner/profile, private and close status, presentation intent, typed user-facing request/result |
| Library, permissions, extensions, media | Select/filter/page through downloads, act on IDs, respond to permission request, run extension action, playback commands | Status, eligibility and reason, progress, asset key, scoped request ID, action metadata, route or presentation effect |
| Preferences and services | Validate/update preferences, import/restore, refresh catalog, check/prepare/restart update | Typed settings, proposal/preview/consent/progress, errors and outcomes, capability flags |

Provide initial read state and subsequent changes from a single authority. Use read models sized to each consumer. The host keeps pointer positions, layout measurement, animation phase and native view handles. Aven's policy can emit an open, reveal, focus, request confirmation, or attach intent. The host supplies meaningful lifecycle events, such as pointer entered region, popup dismissed, window activated, or transition completed. Treat security decisions and irreversible operations as trusted adapter effects. A projected enabled button never authorizes an action on its own.

Keep durable workspace IDs, window and private-session IDs, and active page/request identity distinct. A page replacement or a restarted lookup invalidates completions captured against the prior page or request even if the visible tab or query is similar. Serialize transitions on the engine UI executor or a compatible main-actor path. Commit and publish from the same transition. Use operation IDs and re-read current state when a deferred effect completes. Keep profile data, privileged handles and imported credentials out of generic state payloads. Report safe outcome data and route the remaining request to its trusted adapter.

### macOS compatibility façade

- Keep module names and existing method, initializer, property, callback, accessibility, menu and entry point contracts. Existing tests use `@testable import AvenKit` and `@testable import AvenUI`, mutate store properties, and compare native page objects by identity. See `AvenStoreTests.swift` (`TestPage`, same-profile transfer, private isolation, mirrored windows), `WebsiteProfileTests.swift` (`TabNavigation`), and `QuickViewTests.swift` (native host, scale, hit testing and promotion).
- Keep `AvenStore` as the AppKit/Combine `NSObject`, `ObservableObject`, `AVEngineEvents` façade initially. Preserve `$workspace` and other published behavior where used, injected fake engine/pasteboard/paths, and existing nil-engine preview behavior. Route legacy setters through the same authoritative state and retain property observation semantics. Avoid synchronizing two writable workspaces. Keep `pages: [UUID: AVPage]` in the adapter and expose only page metadata/IDs to the core. A page appearing in multiple windows still has one live owner/host.
- Move pure functions first. Where tested types cross module boundaries, preserve their original names and signatures with aliases or forwarding. Use same-package visibility where needed and build against the unchanged tests before moving more symbols. Public re-exports alone do not expose tested internal APIs. Where a move requires a larger compatibility break, leave the type in place temporarily and delegate its policy to the core. Keep raw shortcut encodings, asset identifiers, JSON keys, defaults, error behavior, SQLite schema, and resource lookup paths compatible.
- Keep the Objective-C ABI, exported macOS entry points, existing UI lifecycle, and Swift resource staging intact. `AVEngineEvents` has synchronous decision callbacks. Keep them synchronous and preserve deferred reopen only where the current engine requires it. See [engine contracts](verification.md#engine-and-host-contracts).

## Execution order

### 0. Establish the current baseline

Record the frozen test fingerprint and the current code snapshot, then run the [baseline commands](verification.md#baseline-and-gates) on a signed Apple Silicon GUI host. The current receipts predate this source. Record distinct results for the Swift suite, Python tooling, Go helper, default signed-browser smoke, frozen build smoke, and six focused modes. Report any pre-existing failure with the exact test or check name and environment. Establish a green unchanged baseline before using later failures to judge the migration. Avoid running GUI fixtures in parallel, and leave the current accepted build pointer alone.

### 1. Extract pure rules and projections

1. Add `AvenCore` and its independent tests. Move workspace-compatible value types, split geometry and validation, theme values, reader/suggestion models, and the portable portions of URL parsing, search providers, shortcut rules, site matching, and command-bar ordering. Start with functions that accept and return values. Inject external URL handler lookup and platform defaults at call sites. `Workspace.swift` currently includes file load/save, URL sanitation, and AppKit-backed `NavigationInput` lookup in one file.
2. Add shared read projections for ordered sidebar groups, Essentials/folder membership, selected and visible panes, command-bar result groups, and archive filtering. Move drop eligibility/order and normalized geometry where it can be computed without native frames or toolkit types. Keep pixel measurement, scrolling, hover and easing in the client.
3. Reconnect both existing UI and store call sites. Keep legacy compatibility methods used by tests, including result methods that live in `AvenUI` today. Compare decoded/re-encoded legacy workspaces and all shortcut overrides and defaults. Add platform-neutral tests only where the current test module depends on AppKit and cannot run on the other hosts.

**Gate:** Full existing `swift test --scratch-path .local/swift-build` on macOS. New portable core tests on each native host. Existing workspace round-trip, malformed input, command results, split and drop tests remain unchanged.

### 2. Extract the first real engine-backed command

Use `AvenStore.transferTab` (`AvenStore.swift:1133`) as the vertical slice. The UI sends source tab, destination Space, optional placement and insertion target, and activation intent. The core validates the move and determines whether the effective profile changes. Request unload from the engine where required. On return, re-resolve IDs and validate placement and capacity again. On cancellation the workspace, live page, split and selection remain unchanged. On commit preserve the same live page for same-profile moves; re-create and re-key only the inherited cross-profile case as today. Apply placement/pin fields, update selection and split membership, and persist in existing order.

Connect the legacy façade entry points, including sidebar drops, grouping and management callers, without leaving a second mutation path. Keep `AVPage` identity and main-thread effects in the adapter. Bind completions to original page and operation IDs. Add a portable fake-engine case for cancellation and delayed results if no headless equivalent exists.

**Gate:** Existing `AvenStoreTests` including same/cross-profile moves, grouping, Essentials, manager drops, unload cancellation and pending creation. Run the whole suite before landing the phase, then the signed default renderer smoke. Use `dev --smoke` only when its unchanged-native prerequisite is satisfied.

### 3. Move workspace, navigation, windows and auxiliary sessions

- Complete tab, Space, pin/folder, archive, split and profile commands around the same state. Preserve pin destination/title semantics, selection across Spaces, profile override precedence, scope of changes and next selection. Retain save-after-commit, restored Back/Forward where eligible, URL credential stripping, and corruption protection.
- Move command dispatch, recency and keyboard traversal, link routing, renderer adoption, lazy page creation, close/quit orchestration and mirrored-window arbitration. Keep one authoritative page ownership map in the engine adapter and one workspace writer. Preserve serialized callbacks, beforeunload veto, synchronous link decisions, pending load generations, and regular/private isolation. Avoid replaying adopted popups as GET requests.
- Move Quick View, Glance, hover preview, Reader and Find policies into feature state driven by page IDs and engine events. Keep actual window geometry, event capture, animation completion, prompt presentation, focus, and page mounting in the UI. Keep same-profile promotion as a transfer and cross-profile promotion as a confirmed reopen. Distinguish a committed page URL from an opening or provisional URL.

**Gate:** Full unchanged Swift suite plus default signed smoke and focused roadmap, website profiles, and Quick View hover. Validate close cancellation, mirrored focus and identity, profile changes during pending creation, private isolation, and Back/Forward restore.

### 4. Move UI-owned workflows and projections

- Follow the [AvenUI inventory](avenui-inventory.md). Start with command bar query orchestration and stale results, shortcut availability, address/page action capabilities, permission requests, extension metadata and pinning, media selection, downloads/library projections and capture eligibility. Feed every client the same eligibility and decisions. Preserve current security and privacy scope for all result and request payloads.
- Move onboarding, import/restore job state, update approval/restart, browser startup and quit coordination where they express product rules. Pass platform discovery, picker, window, and app termination callbacks through narrow ports. Keep one in-flight job or request wherever the current implementation has that guard. Scope user responses to the originating request and window, including dismissal, stale responses and restart cancellation.
- Keep the current visual implementations. Feed them the derived state and leave pointer geometry, platform keyboard handling, accessibility nodes, native prompts, focus, animation and lifecycle glue in the client. Keep test-visible coordinators as compatibility façades when needed.

**Gate:** Full unchanged Swift suite, signed default smoke, focused developer, tab-media, PiP and Quick View hover. Confirm existing menu identifiers, permission response ordering, input/IME, capture and update views still behave as before.

### 5. Extract storage and service policy behind adapters

- Move download indexing and reconciliation rules, import and restore validation, style/catalog refresh, and update workflow state in separate changes. Keep existing SQLite schema and FTS behavior, pending restore atomicity, file-identity and trust checks, bounded network/file payloads, no-cookie/same-origin restrictions, and staged update token lifetime. Use real file and resource implementations on macOS so existing tests and signed fixtures exercise the production path.
- Provide adapters for secure file reads, filesystem identity and watches, browser profile discovery, platform process handling, translation and native file previews. Preserve capability absence, cancellations and errors. A Windows or Linux client can advertise a capability as unavailable until its adapter exists. The macOS capability set and results must stay as they are today.
- Keep the Go updater, Rust blocker and Chromium services in their existing implementations. Share the Aven-side preferences, rules and state driving them. Preserve `Aven_AvenKit.bundle`, CSS/catalog resource naming and license staging. Inject resource data or paths from the packaging owner instead of relocating those resources in the extraction.

**Gate:** Full unchanged Swift suite, Python tooling and Go tests, signed default smoke including downloads, content blocking, transparency, profile settings and credential boundaries. Run focused modes for any affected lifecycle or native feature.

### 6. Prove the SDK boundary and release-level compatibility

Expose the Swift package's typed client surface. If a C++ caller is part of the handoff, implement one thin in-process C interface over the same path as the macOS client, starting with the tab-transfer slice. Use opaque instance and page IDs, explicit buffer ownership, documented destruction and callback rules, and an executor/thread contract. Exercise creation, snapshot, command, event, and shutdown from a small consumer on Windows and Linux. Keep Chromium/C++ objects and native widgets behind the host adapter. Avoid per-frame calls, UI tree transport and an out-of-process backend. Expand the foreign interface when the next client needs a domain, using the contract table as the surface map.

Run [the complete final matrix](verification.md#final-acceptance) against the current source and freshly built signed artifacts. Add Windows and Linux jobs for the shared core; macOS remains the only host of the unchanged native suite and existing real-browser E2E. Treat any signed-bundle resource or ABI change as a build change and prove it in the packaged app.

## Definition of done

- Existing tests and fixtures are byte-identical and pass in their normal macOS entry points. All named E2E modes pass and report their original check sets.
- macOS routes normal app commands through the shared owner. The code has one authority for durable workspace state, derived behavior, and each live-page or async-request lifetime. Rendering clients use projections and send intents.
- Core builds and tests run natively on macOS, Linux, and Windows without Apple frameworks. A grep for `AppKit`, `SwiftUI`, `Combine`, `AvenBridge`, `Darwin`, `Carbon`, and `Network` imports in the core sources yields zero matches. Adapt platform operations at the edges.
- Existing workspace files, preferences, shortcut overrides, download databases and restore files still load. Signed package resources and browser entry points match the existing runtime contract. Verification records actual test and receipt results.
- Record any approved OS capability difference, along with its adapter and test status. A missing macOS capability or old test regression is an implementation issue to fix before completion.

If a phase uncovers a baseline failure, a shared-source change during verification, or a need to change the existing E2E assertions, resolve the underlying implementation or environment issue and rerun the original checks. Escalate a genuine compatibility conflict before changing the contract. Keep each phase independently reviewable and avoid unrelated edits in the shared checkout.
