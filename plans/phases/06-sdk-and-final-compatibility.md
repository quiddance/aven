# Phase 6 · Prove native-client consumption and final compatibility

**Priority P1 · Effort large · Risk high · Depends on verified completion of [Phases 0–5](../README.md).** Prepared 12 November 2026 against the working tree. Use the phase 0 test manifest and the verified final phase 5 source revision or fingerprint. This phase certifies the extraction and provides the next native client with a working contract.

## Scope and compatibility

Scope changes to the `AvenCore` client API, its test target, narrow compatibility and build wiring where needed, and the migration handoff. SwiftUI/AppKit remains the current macOS client. Chromium C++ owns browser services, native page objects, and page lifetime effects. Windows/Linux UI construction, Chromium startup ports, a new browser distribution, and a public SDK are separate work. The typed Swift product is the deliverable. A thin C boundary and test consumer are appropriate when an actual C++ caller is part of the handoff. Keep the existing Mac entry points and ABI 33 either way. Freeze the original suites, smoke scripts and in-app driver, expectations and fixtures. Read [AGENTS.md](../../AGENTS.md), [current UI behavior](../../docs/UI_BEHAVIOR.md), [design philosophy](../../DESIGN.md) and [verification](../verification.md).

## Ordered execution

Run 6.1 and 6.2 in order. Step 6.3 depends on the platform-free client proof from 6.2 and applies when a C++ client is part of this handoff. Step 6.4 starts after the applicable client work passes, and 6.5 requires the frozen, passing source from 6.4.

### 6.1 · Audit all production entry points and state owners

1. Review the [AvenKit inventory](../avenkit-inventory.md) and [AvenUI inventory](../avenui-inventory.md) with the completed diffs. For each domain, name the command, projection or service entry point, state owner, native or engine effect, and an existing test exercising it. Include workspace/pins, navigation/session, command bar, permissions and extensions, media/library, settings, imports and restore, style and updates. Keep this map with the handoff and cite symbols in the current source.
2. Search production callers for `store.workspace`, direct mutation of `store.*Presented`, and use of `store.engine` or `store.selectedPage`. Inspect matches. Rendering consumers read projections and submit intents. Legitimate exceptions are local presentation state, native adapter work, and the unchanged E2E/test façades. Fix remaining duplicate policy or shadow state. Preserve the current renderer composition, UI motion, and page/profile rules.
3. Check state and callback lifetimes. One workspace writer, one registry for live page ownership, independent window selection, and private session separation must remain. Keep original page generation for in-flight events and synchronous reply timing for link routing and Escape. Check that core outputs expose only the data needed by the client and keep credentials and privileged objects in trusted adapters.

**Verify** · Run `rg -n 'store\.(workspace|engine|selectedPage|[A-Za-z]+Presented)' platforms/macos/Sources/AvenUI -g '*.swift' -g '!EngineSmoke.swift'` and record the allowed ownership of each remaining write and direct native effect. Run `swift test --scratch-path .local/swift-build --filter 'AvenCoreTests|AvenStoreTests|QuickViewTests|WebsiteProfileTests'` on macOS using the checkout-local scratch setup. All matching tests pass and no code path has a second state owner.

### 6.2 · Prove a platform-free client uses the production core

1. Exercise a realistic client in `core/Tests/AvenCoreTests`. Subscribe to or retrieve the initial state, submit a tab transfer using stable IDs, handle a profile-change preflight result from a fake engine, observe one committed state change, and dispose of the client or cancel observation. Use the same Swift contract as the macOS façade. Cover rejection/cancellation, same-profile identity, stale delayed callback, and clean shutdown. Use existing portable tests where they already cover these cases.
2. Verify package visibility and imports. A native macOS build still has `AvenKit`, `AvenUI`, `AvenPreview`, bridge, and both legacy suites. Linux and Windows build the core and its tests without Apple UI or bridge modules. On each host run the full core suite with a native toolchain. Record SQLite availability and FTS requirements for adapters introduced in phase 5. Keep app-dependent services capability-scoped and explicit.

**Verify** · On macOS run `swift test --scratch-path .local/swift-build --filter AvenCoreTests`. On native Linux and Windows run `swift package describe` and `swift test --scratch-path .local/aven-core-build`. All pass. `rg -n '^(@[^ ]+ )?import (AppKit|SwiftUI|Combine|AvenBridge|CoreGraphics|Darwin|Carbon|Network)\b' core/Sources/AvenCore` returns no matches. Record OS/architecture, toolchain and results for all three. A successful macOS build alone does not establish native Windows/Linux portability.

### 6.3 · Prove the foreign interface if the handoff includes a C++ consumer

1. Keep the interface in-process and layer it over the shared command path from step 6.2. Start with lifecycle, read state, tab-transfer command, events and disposal. Exchange opaque instance/page/request IDs and documented values or byte buffers. Define caller/callee ownership, matching release function, encoding and error handling, callback thread/reentrancy rules, and teardown behavior. Keep Objective-C, Swift class references and Chromium C++ objects inside their owners.
2. Add a separate small C or C++ test consumer for the declared ABI, using the actual platform toolchain and linked product. Choose the Swift export mechanism supported by the pinned project toolchain. Keep the current macOS bridge and shipping app layout stable. If an actual client needs an extra library, explicitly test staging, runtime loading and signing with the product owner before changing the packaged app. Expand the ABI when a client needs additional operations.

**Verify** · If the interface ships in this migration, build and run the test consumer natively on Windows and Linux with the packaged Swift runtime. Exercise create, state, dispatch, deferred decision, event and destroy, including a late callback and the documented ownership rules. Supply the concrete build commands and logs with the phase result. If the scope is the Swift product only, record the Swift client proof and list the C adapter as a dependency for the first C++ client.

### 6.4 · Freeze final inputs and run the complete existing suites

1. Recompute the individual test-file hashes and aggregate manifest from [Freeze the existing tests](../verification.md#freeze-the-existing-tests), and compare the separately recorded Rust source hash. Verify the same legacy test modules, method names, native selectors and fixture payloads. Keep new `AvenCoreTests` additive. Review [UI behavior](../../docs/UI_BEHAVIOR.md) and update source references that moved.
2. Prepare the [macOS fixture environment](../verification.md#baseline-and-gates) in the shell running the final verification. Run the full existing Swift, Python, Go and Rust suites, then scoped style on changed source paths.

   ```sh
   swift test --scratch-path .local/swift-build
   python3 -m unittest discover -s tools/tests -v
   go -C updater test ./...
   cargo test --locked --manifest-path chromium/adblock/Cargo.toml
   ```

**Verify** · The baseline legacy counts pass unchanged. For the reviewed baseline these are 228 Swift XCTest methods, 34 Python tests, four Go tests and three Rust tests. The new portable suite also passes on macOS. If a frozen file or assertion differs, identify the change and restore the agreed baseline before continuing. Use ordinary signing, clipboard, GUI and local-network access in the supported runner.

### 6.5 · Run and retain the final signed E2E evidence

1. Run `python3 tools/engine.py verify` from the final unchanged checkout. This validates build/signing, current native dependencies, default signed E2E on both candidate and saved copy, and focused website profiles on the saved copy. Use [Phase gate procedure](../verification.md#phase-gate-procedure) to confirm the receipt matches the final source and artifact hashes and obtain `aven_app` and `aven_version`.
2. Run the original focused modes serially against that verified saved copy.

   ```sh
   for aven_mode in --roadmap-only --website-profiles-only --quick-view-hover-only --developer-mode-only --tab-media-only --pip-only; do
       python3 tools/smoke.py "$aven_app" "$aven_version" "$aven_mode" || exit 1
   done
   ```

3. Keep the final receipt, focused results and log locations in the handoff. Recheck hashes and source fingerprint after the runs. The accepted runtime pointer is independent of this verification and remains on the existing accepted build.

**Verify** · The two default runs each pass 95 named checks. The focused runs pass 6, 3, 6, 6, 4 and 14 respectively, with exact original names, pinned Chromium version, and zero requests to the untrusted TLS fixture. `tools/smoke.py` enforces the exact check sets. On any failure retain the named check, identify the implementation or runner issue, and rerun the original gates after correcting it.

## Exit gate

- The original suites, E2E driver and fixtures match the phase 0 hashes and pass against final sources and signed artifacts. No skipped or weakened legacy check is counted as passing.
- The native macOS app uses the shared rules on its normal production paths. The Swift product and headless client pass on all three native hosts. If a foreign interface was added, its actual client and packaging smoke pass too.
- Update the [phase index](../README.md) with the verified snapshot, receipt and per-host results. Hand off the ownership/API map, supported capability differences, retained compatibility façades and any work that belongs to a future native UI. An unavailable runner, nonmatching artifact or failing original test keeps the corresponding gate open.
