# Phase 5 · Extract storage and service policy

**Priority P1. Effort large. Risk high for persisted data, import validation, and asynchronous service results.** Execute after [Phase 4](04-ui-workflows.md) on the merged results of Phases 0–4. Independent parser or SQLite investigation may start after Phase 2. Integrate only after Phase 4 has established the UI-facing workflows, so each transaction and state transition has one owner.

The macOS app must continue reading its current workspace, download index, update receipts, and cached styles. Portable policy should operate on typed values and use narrow capabilities for file, database, network, or process effects. Keep the signed macOS app on the real storage and service path. The existing Swift tests and signed-browser E2E suites must pass unchanged.

## Inputs and scope

- This plan was prepared from Aven source on 12 November 2026. The checkout had no Git `HEAD` when reviewed. Compare the functions and invariants below with the current working tree and the Phase 0 source and test fingerprints. Review any differences since the Phase 4 handoff before editing.
- Read [AGENTS.md](../../AGENTS.md), the [UI behavior reference](../../docs/UI_BEHAVIOR.md), [DESIGN.md](../../DESIGN.md), and the storage and service entries in the [AvenKit inventory](../avenkit-inventory.md). Keep the public and test-visible AvenKit entry points, initializers, state and errors. Refresh affected source references in the behavior reference while preserving the described UX.
- Touch only the storage and service slices identified below, `core/Sources/AvenCore`, and additive `core/Tests/AvenCoreTests` where needed. A narrowly scoped SwiftPM target adjustment is in scope if portable SQLite support needs it. Keep `Aven_AvenKit.bundle` staging, `AVBridgeVersion`, Chromium and the native C++ bridge, updater Go helper, Rust blocker, and the existing E2E inputs intact. No schema changes, new UI, feature expansion, or replacement dependencies are required.
- Phase 3 owns workspace commands, live page and window state, and renderer callback order. Phase 4 owns import and update presentation, user approval and restart workflow, command bar query state, and download projections. This phase supplies the service implementation beneath those entry points. The core consumes canonical Chromium values for browser preferences. Native file pickers, security-scoped access, app discovery, translation sessions, and preview rendering remain adapters.

Run commands from the checkout root. Use the [macOS fixture environment](../verification.md#baseline-and-gates), including the disposable checkout-local `AVEN_TEST_SCRATCH`. A focused Swift gate succeeds only if the named suites actually run with zero failures. Recheck the frozen test and fixture digest after each step. The [phase gate](../verification.md#phase-gate-procedure) specifies how to select a fresh signed artifact and run the existing smoke harness.

## Ordered execution

### 5.1 · Make workspace persistence use the shared snapshot

**Depends on** · Phase 3's canonical workspace and window reconciliation, and Phase 4's startup state projection.

1. Trace `AvenStore.init`, `persist`, `writeWorkspace`, `pruneSavedNavigation`, and `RegularWindows.save(from:)`. Treat `Workspace.load` and `Workspace.save` in [Workspace.swift](../../platforms/macos/Sources/AvenKit/Workspace.swift#L289) as the compatibility surface for the existing path and JSON format. Keep startup's sequence of applying any pending restore, then loading the workspace. Missing files yield a new workspace. Unreadable or invalid existing files keep the error and write lockout. Private sessions and mirrored windows must keep their current persistence and ownership behavior.
2. Let portable logic sanitize, validate, and encode the committed state using the Phase 1 model. Use the existing file operations for loading bytes and atomically replacing a file. Preserve the optional best-effort rewrite after credential sanitation, the archive and Glance URL handling, the navigation-history retention set, and omission of navigation and window metadata from portable exports. Keep one writer and the current publication and error paths. Preserve `completeOnboarding` and bookmark import's save-before-publication path.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'WorkspaceTests|WorkspaceMigrationTests|AvenStoreTests'`. The existing workspace round-trip, URL sanitation, invalid-reference, private isolation, and window tests run unchanged. Compare normalized encoded contents and effective state for current and legacy workspace data.

### 5.2 · Extract staged restore and bookmark import

**Depends on** · 5.1 and Phase 4's import and restore user workflow.

1. Separate bounded read and decoding from restore policy in [WorkspaceMigration.swift](../../platforms/macos/Sources/AvenKit/WorkspaceMigration.swift#L296). Keep the 64 MiB backup bound, credential removal, validation and error mapping. Schedule the same `.pending-restore` file. Preserve normalization of tab selections, Glance-to-archive behavior, and portable metadata omission. Read the existing workspace before committing the restore, preserve current style-update consent, and keep the recovery copy. A malformed pending file or failed replacement must leave the current workspace recoverable. Use the existing same-directory rename to consume the pending file as part of replacement. Preserve the cancel path and its visible state change only after file removal succeeds.
2. Reuse `BookmarkImport` parsing and its preview/apply planning in [WorkspaceMigration.swift](../../platforms/macos/Sources/AvenKit/WorkspaceMigration.swift#L31). Preserve URL acceptance, count limits, duplicate and folder handling, heading and fenced-example behavior, XML declaration rejection, and retry safety. Keep Safari ZIP streaming through the macOS adapter, restricted to HTML with the existing bounds. Avoid extracting archive paths to disk. Route the Phase 4 confirmation to the existing destination validation and `AvenStore.importBookmarks` save-and-publish sequence.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'WorkspaceMigrationTests|WorkspaceTests|OnboardingTests'`. Confirm the unchanged tests cover cancellation, invalid pending backups, latest style consent, safe repeat import and Safari archive handling. If the filesystem port changed, add one portable failure-path case for replace failure and pending-state preservation under `core/Tests/AvenCoreTests`.

### 5.3 · Isolate browser profile discovery and import effects

**Depends on** · 5.2, and the validated profile IDs and command entry points from Phases 3–4.

1. Keep browser discovery, selected-profile file lookup, security-scoped access, and existing safe file opens at the platform boundary. Extract the history, cookie, and profile parsers behind [LocalBrowserImport](../../platforms/macos/Sources/AvenKit/LocalBrowserImport.swift#L67) and [ProfileDataImport](../../platforms/macos/Sources/AvenKit/ProfileDataImport.swift#L24) where they can consume bounded data or validated rows. Maintain supported formats, time epochs, malformed URL and cookie checks, and existing import limits. Preserve live SQLite locking and committed WAL reads for selected browser profiles, and sidecar isolation for chosen backups. Keep `SQLITE_OPEN_NOFOLLOW`, read-only URI handling, trusted-schema disablement, virtual table exclusion, and the query budget in the SQLite reader.
2. Keep Chromium's history, cookies, and CSV password import APIs as the effects. Retain the regular-only, available-profile, compatible-engine, and one-import-per-profile guards in `beginProfileImport`. Clear ownership on every completion path, preserve imported/skipped count calculations, and keep credential values out of public snapshots or logs. A client with no secure filesystem or browser import adapter reports that capability unavailable.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'ProfileDataImportTests|WorkspaceMigrationTests|OnboardingTests'`. Require all seven existing `ProfileDataImportTests` to run, including linked-file rejection and the committed Gecko WAL case. Use the fixture directory configured above if SQLite rejects the default temporary path. Keep the original trust controls and assertions.

### 5.4 · Keep download indexing and file identity in one lifecycle

**Depends on** · Phase 4's download/media projections and the 5.1 persistence boundary. The index change is independent of bookmark and credential parsing.

1. Retain [DownloadIndex](../../platforms/macos/Sources/AvenKit/DownloadIndex.swift#L46) as the single SQLite actor. Keep table columns, WAL, FTS5 tokenizer, indexes and triggers, date/ID keyset ordering, batch transaction boundaries, and the persisted payload shape. Make record and filtering rules portable where possible. If SQLite is unavailable on a supported host, keep the SQL implementation behind a persistence port until that host links SQLite with FTS5. Keep the macOS path on the existing database, including private in-memory operation.
2. Retain the distinction between the engine's reported path and the resolved path, so stale engine updates cannot undo a verified move. Preserve bookmark resolution without UI or mounting, device/inode identity checks on macOS, bounded reconciliation with cancellation, and selection invalidation. Immediately before preview, reveal, or open, use the verified adapter and check identity and blocked status again. Keep `DownloadRecord.previewURL` behavior for existing callers and tests. Use the platform path validator for existing absolute paths and explicitly handle Windows volume or share syntax where implemented.
3. Preserve [DownloadStore](../../platforms/macos/Sources/AvenKit/Downloads.swift#L73) update coalescing, active and recent progress, generation checks around search and pagination, removal, refresh on app activation and file events, and watcher lifetime. Mac `DownloadFileWatcher` continues using FSEvents. Keep the content classification adapter and current Media filtering, screenshot atomic file write and cleanup on indexing failure. Chromium keeps its own download authorization and action revalidation. Keep file preview and screenshot capture in the host, with typed success or error handed to the existing workflow.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'DownloadIndexTests|AvenStoreTests|ScreenshotCaptureTests'`. Require the unchanged rename/move, delete/replacement, stale engine snapshot, active aggregate and private-on-disk cases to run. At the phase signed gate the default run must include its original download progress/index/file-identity checks. Run `--developer-mode-only` if the screenshot/save path changed.

### 5.5 · Keep preference and content-blocking effects scoped

**Depends on** · Phase 4's settings and eligibility projection, and the Phase 3 profile-lifetime contract.

Wire [ContentBlocking.swift](../../platforms/macos/Sources/AvenKit/ContentBlocking.swift#L59) to the shared preference reducer while keeping normalized host, independent ad/tracker flags, persistence order and current profile/privacy behavior. Pass the effective rule to the existing engine and Rust blocker. Use canonical returned values from `AvenStore.refreshProfileSettings` only after checking the current profile. Preserve managed and unavailable states, profile-only access, and the existing error/callback behavior for stale profiles. Keep Chromium's key/type allowlist, Autofill/credential authority, and browser preference writes at its existing boundary.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'PreferencesTests|AvenStoreTests|SettingsWindowTests'`, then `cargo test --locked --manifest-path chromium/adblock/Cargo.toml`. The existing independent rule and privacy cases pass. The default signed run retains its content-blocking and profile settings checks. Include `--roadmap-only` for native Autofill behavior when the Chromium preference adapter changed.

### 5.6 · Extract style catalog policy and its fetch/cache adapter

**Depends on** · 5.1 workspace consent and 5.5 preference ownership.

Reuse `SiteStyleCatalog.parse`, `resolvedCSS`, and `SiteStyleUpdates.check` in [StyleCatalogUpdates.swift](../../platforms/macos/Sources/AvenKit/StyleCatalogUpdates.swift#L4). Move the result and scheduling decisions with the single service owner. Preserve cascade order, aliases, site boundaries, cleanup overrides, default inheritance, manual and scheduled checks, request coalescing and cancellation, last known good catalog and stale cache rejection. Publish a new catalog after the validated cache write. Preserve the byte bounds, ephemeral no-cookie/no-credential/no-cache transport, same-origin HTTPS redirect rules, conditional ETag requests, and 304 behavior. Keep clock and transport injection compatible with the existing tests. Gate unimplemented transport capabilities without issuing a background request.

Keep [TransparencyCatalog](../../platforms/macos/Sources/AvenKit/Transparency.swift#L73) and the existing staged `Aven_AvenKit.bundle/Resources` path for the macOS runtime and SwiftPM tests. Feed bundled values to portable policy instead of moving the assets. Retain licenses and notices staged by [engine.py](../../tools/engine.py#L43). Renderer CSS application and Chromium's live page lifetime remain at the current boundary.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'StyleCatalogUpdateTests|TransparencyTests|SiteCleanupTests|AvenStoreTests'`, then `python3 -m unittest discover -s tools/tests -v`. Require existing stale/corrupt cache, conditional request, cancellation, and bundled resources tests. At the signed gate include `--quick-view-hover-only` to retain its style-isolation coverage.

### 5.7 · Separate updater policy from process and package effects

**Depends on** · Phase 4's update UI and restart flow, and 5.1 file persistence semantics.

Use [BrowserUpdater.swift](../../platforms/macos/Sources/AvenKit/BrowserUpdater.swift#L22) to pin the lifecycle of offer, ready token, expiry, approval, cancellation, and one-time version-matched receipts. Keep one token owner and keep shutdown approval after the existing page-close veto path. Native code supplies bundle/support directory, helper `Process` and pipes, cancellation and platform-specific SIGPIPE behavior. Preserve bounded receipt reads, atomic writes, helper response validation, and the existing distribution-only eligibility. The Go helper remains responsible for signed feed validation and installation. Keep native translation sessions, Quick Look/file preview, and file-picker lifetimes in their existing host adapters. Only expose capabilities and outcomes where the UI needs them.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'BrowserUpdaterTests|BrowserUpdateUITests|WorkspaceMigrationTests'`, then `go -C updater test ./...`. The version-matched receipt, preview-consumption, and release-notes behavior pass without replacing the real updater code or requiring a live update.

## Phase gate and handoff

1. Run the complete macOS Swift suite (`swift test --scratch-path .local/swift-build`), Python, Go and Rust commands above, and the portable suite on Linux and Windows (`swift test --scratch-path .local/aven-core-build` on each host after Phase 1). Keep the 228 existing macOS cases and all existing fixtures intact. Verify that no AppKit, SwiftUI, Combine, AvenBridge, Darwin, Carbon or Network imports entered the portable core. Run `make lint FILES="path ..."` and `make format-check FILES="path ..."` for changed source files.
2. Follow the [signed phase procedure](../verification.md#phase-gate-procedure). Require the original 95 checks in each signed default run, including downloads, content blocking, transparency, profile settings and credential boundaries. Run `--quick-view-hover-only`, `--developer-mode-only`, and `--roadmap-only` on the same artifact for the affected slices above. Phase 6 still runs full verification and every focused mode against the final source.
3. Match the Phase 0 frozen-input digest. Record the final source fingerprint, actual test results, signed receipt or candidate path, and portable capability outcomes. Keep the recovery and rollback evidence separate from the user's workspace. Mark Phase 5 complete in the [index](../README.md) only after its gate passes.

Pause the affected slice and report a compatibility conflict if unchanged tests or signed fixture assertions would need edits, if an existing workspace or index requires a schema change, or if a new host cannot provide equivalent trust checks. A platform-specific adapter can stay unavailable on that host while macOS continues using the existing capability. An incorrect macOS service result or signed E2E failure blocks the phase.
