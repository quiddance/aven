# Phase 2 · Route tab placement and profile-aware transfer through the core

**Priority P1 · Effort large · Risk high · Depends on [Phase 1](01-models-validation-and-projections.md).** Prepared 12 November 2026 against the working tree. Compare the verified phase 1 revision or fingerprint and the source symbols below. This is the first end-to-end test of the proposed product boundary.

## Outcome and scope

The actual sidebar, menus and Spaces Manager use one shared tab-transfer implementation. Keep `AvenStore.moveTab`, `placeTab`, `groupTabs`, `moveTabToNewSpace`, `moveTab(toFolder:)` and `togglePin` signatures and behavior. Scope edits to shared transfer/placement policy in `AvenCore`, the related façade and callers, and additive `AvenCoreTests`. Keep AppKit event capture, drag cues/animation, Chromium page objects, attach/resize/focus, and confirmed-unload execution in their existing host. Preserve the unchanged [UI behavior](../../docs/UI_BEHAVIOR.md#spaces-tabs-and-drag-interactions), [engine contracts](../verification.md#engine-and-host-contracts), tests, E2E driver and fixtures. Follow [AGENTS.md](../../AGENTS.md).

`AvenStore.swift:1133` currently resolves source and target, checks Essentials and placement, and returns a `Bool` even when unload is pending. The callback re-resolves the tab within its original Space and checks destination and capacity again. It can run synchronously. Preserve accepted-for-handling versus committed semantics. The current call sites are in `AvenStore.swift:920–932,1128–1267` and `TabSidebar.swift` drop, context and grouping handlers. `EngineSmoke.swift` calls the same façade and stays byte-identical.

Set up macOS `AVEN_TEST_SCRATCH` as in [Baseline and gates](../verification.md#baseline-and-gates). Verify the phase 0 freeze before editing. Run step tests on the unchanged Mac suites and new portable tests as indicated.

## Ordered execution

Run 2.1 through 2.5 in order. Each step depends on the previous step passing. The grouping and native caller changes depend on the unload and commit path from 2.3.

### 2.1 · Pin the existing input and outcome contract

1. Trace every caller of `transferTab`, `moveTab`, `placeTab`, `groupTabs`, `moveTabToNewSpace` and `moveTab(toFolder:)` using `rg`. Write the slice around stable source tab and destination Space/folder IDs, optional `TabPlacement`, optional insertion anchor, activation intent and a snapshot of current page/profile metadata. Keep pending-request identity separate from tab identity.
2. Enumerate outcomes the existing façade must preserve. Unknown source/destination and invalid folder are rejected. Full Essentials rejects a new arrival and still permits a reorder. Self-anchor or same-Space no-placement can be a successful no-op. A missing insertion anchor falls back to the end. Private mode accepts ordinary tab placement only where currently allowed. Manager moves use their existing `activate` semantics.
3. Keep `Bool` as the compatibility result. At the portable boundary, distinguish rejected, no-op, pending unload and completed outcomes using the narrowest typed representation that works. Preserve the existing Essentials-full feedback.

**Verify** · Before editing behavior, `swift test --scratch-path .local/swift-build --filter 'AvenStoreTests|WebsiteProfileTests|TabDropLocationTests|TabDragTests'` passes on the baseline. Specifically identify the existing tests at `AvenStoreTests.swift:895,929,987,1071,1105,1389` and `WebsiteProfileTests.swift:170` in the output. A failure here is a baseline issue for this slice.

### 2.2 · Extract validation and deterministic commit planning

1. Add the pure transfer decision in the shared target. Given the current workspace and page metadata, determine whether the request can commit now, requires unload, or should be rejected. Reuse model rules and projections from phase 1. Keep a source Space ID and page/generation identity where the adapter can use it to validate a callback. Keep native handles, closures on `AVPage` and `NSView` out of this input.
2. Move the workspace mutation to the shared path. Preserve pin saved URL/title on conversion, custom title binding, Essentials/folder flags and clearing obsolete pin fields. Cross-Space moves clear prior folder membership as appropriate, remove the old split membership and preserve existing fallback selection. Respect insertion before the target ID or append, and activate only when requested.
3. Distinguish inherited cross-profile moves from explicit website/profile-bound tabs. An inherited cross-profile move needs a fresh identity at commit. A same-profile or explicitly bound page keeps its old page and ID. Pass the new ID into the commit when needed. Preserve confirmation eligibility even when the page is not yet loaded.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'AvenCoreTests|AvenStoreTests|WebsiteProfileTests'` passes. Add portable cases for capacity/no-op, destination removed while pending, canceled and approved transfer, and explicit binding. Compare actual committed workspace, not just the returned success flag.

### 2.3 · Connect unload, page lifetime, and persistence through the façade

1. Have the existing AvenStore entry points call the shared decision. Where required, ask the existing `AVPage` to confirm close on the main/engine UI executor. Capture stable IDs rather than array indices. Support synchronous and asynchronous replies, including immediate denial. Preserve the behavior that no destructive transfer effects occur until approval.
2. Re-read source tab, current page/request identity and target before committing. Revalidate folder/Essentials capacity and current profile conditions. A canceled or stale reply leaves selection, membership and live page ownership intact. The adapter retains the original `AVPage` object on a same-profile move. For the inherited cross-profile path, hide and remove the old page, close it using its old ID, and publish the new record with the fresh ID. Keep the pending creation cleanup in `ensurePage` and its original generation safeguards.
3. Preserve the current observable mutation, engine effect, `ensureSelectedPage()` and `persist()` ordering, including guarded effects that can re-enter the store. Keep one authoritative workspace. Use phase 1 value updates through the existing façade so nested writes and `$workspace` observation continue. Avoid making `requestClose` an unconditional queued/async task.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'AvenStoreTests|WebsiteProfileTests'` passes. Check same-page `===`, retained explicit binding, cancel atomicity, old ID disposal and delayed cross-profile creation. For any new async orchestration, add fake-engine cases for immediate and deferred replies under the portable target. Confirm a production call follows the shared path and produces the existing persistence and page visibility effects.

### 2.4 · Reconnect grouping and all user entry points

1. `groupTabs` trims the folder name, validates a root pin and the source, waits for existing unload confirmation where needed, and rechecks both before creating the folder. Preserve the existing confirmation and placement sequence and the `activate: false` behavior. Pass the approved transfer through the same shared rule without prompting twice. Cancel leaves the workspace unchanged. Avoid combining publications or changing persisted intermediate behavior without an existing compatibility proof.
2. Preserve the New Space path, normal Move to Space, Move to Folder, Pin/Remove Pin, Essentials insertion and Manager drops. Keep existing split-group/pane routing, the rule that drag cleanup completes before commit, and target invalidation when a row disappears. Use the existing drag geometry and hooks from phase 1. Keep AVPage, accessibility state and animations on macOS.
3. Remove the old duplicate decision code after all real callers delegate to the core. Confirm `EngineSmoke` and the original `@testable` tests still compile against the legacy façade.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'AvenStoreTests|TabDragTests|TabDropLocationTests|TabDropGeometryTests|EssentialsLayoutTests|PinnedSectionTests'` passes. Check grouping/no lost pin edits, Manager active-Space retention, private placement, no ghost duplicate after drop, and old/new selection semantics.

### 2.5 · Verify the signed production slice

Run the [phase gate procedure](../verification.md#phase-gate-procedure), including the unfiltered suite, source/test hashes and current signed default E2E. Run `python3 tools/smoke.py "$aven_app" "$aven_version" --website-profiles-only` on the validated saved copy. The default run includes native sidebar split row drops, layout/focus and Space profile behavior. The focused run checks browser-level profile storage isolation and redirect-before-request behavior. Preserve the real fixtures, page and view objects, and existing command route.

**Exit gate** · All original test and fixture bytes match phase 0. All 228 legacy macOS XCTest methods pass, plus portable tests. The exact signed default and website-profile sets pass. Record the receipt and explicit ownership of validation, commits and host effects in the [phase index](../README.md). Hand phase 3 the same state and effect path for further workspace commands. An unload veto regression, stale attach, changed host identity, duplicate workspace mutation, or modified existing test is a failing gate and must be corrected before expanding the migration.
