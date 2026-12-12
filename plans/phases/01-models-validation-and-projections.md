# Phase 1 · Extract portable models, validation, and projections

**Priority P1 · Effort large · Risk medium · Depends on [Phase 0](00-baseline.md).** Prepared 12 November 2026 against the working tree. Check the phase 0 fingerprint and match named source symbols before editing. This phase introduces the shared Swift package target and makes the current macOS app call it for deterministic behavior. Phase 2 owns tab transfer and engine effects.

## Scope and compatibility

Edit `Package.swift`, add `core/Sources/AvenCore` and `core/Tests/AvenCoreTests`, and change only model/projection declarations and their callers listed below. Retain `AvenKit`, `AvenUI`, `AvenBridge`, `AvenPreview`, both legacy test targets and `Aven_AvenKit.bundle` on macOS. Keep the Swift language mode, deployment target, resource location, ABI 33, persisted JSON and raw shortcut encodings. `AvenStore` remains the legacy `ObservableObject` and event sink. Its mutable properties, `$workspace` and injected fixture adapters stay usable. Existing Swift tests, signed-browser E2E driver, scripts, fixture bytes and assertions remain unchanged. Add portable coverage in the new test target. Use the [AvenKit inventory](../avenkit-inventory.md), [AvenUI inventory](../avenui-inventory.md), [current UI behavior](../../docs/UI_BEHAVIOR.md), [design principles](../../DESIGN.md), and [repository rules](../../AGENTS.md).

Run macOS commands from the browser root with `AVEN_TEST_SCRATCH` set per [verification](../verification.md#baseline-and-gates). Run Linux and Windows tests in a native SwiftPM shell using the supported Swift toolchain. Verify phase 0 test hashes before starting.

## Ordered execution

Run 1.1 through 1.5 in order. Each step depends on the previous step passing. In particular, downstream projections use the workspace and shortcut value contracts established in 1.2 and 1.3.

### 1.1 · Establish the package boundary

1. In `Package.swift`, add `AvenCore` as a Swift library target with no Apple UI or native bridge dependency and `AvenCoreTests` as its additive test target. Keep the `AvenKit` dependency on the core on macOS. Register existing macOS products and their targets under the native macOS manifest branch. Preserve current target names, order-independent dependencies and resource declarations. Keep `CSQLite` attached to its current macOS owner until phase 5 decides portable database support.
2. Make the first portable extraction a small real value or rule, such as theme hue normalization from `platforms/macos/Sources/AvenKit/SpaceTheme.swift`. Route its macOS usage through the core, retaining the old module-facing declaration as an alias or a delegate. Check package-level visibility for members used by unchanged `@testable` callers. Do not create a second authoritative `Workspace` to avoid a visibility problem.

**Verify** · `swift package describe` on macOS lists existing products and both existing test targets alongside the core. `swift test --scratch-path .local/swift-build --filter 'AvenCoreTests|SpaceThemeTests'` builds and passes matching suites. On Windows and Linux, `swift test --scratch-path .local/aven-core-build` builds the portable target and runs its tests without needing the bridge or UI products.

### 1.2 · Extract workspace values, schema, and validation

1. Start in `platforms/macos/Sources/AvenKit/Workspace.swift` at `Workspace`, its members and `validate()`. Move the storage-neutral values and validation together with their necessary Codable dependencies from `Preferences.swift`, `RegularWindows.swift`, `Shortcuts.swift`, `SplitLayout.swift`, and `SpaceTheme.swift`. Include the `TabPlacement` value where required by the moved projections. Keep window placement data as values. Native window, page, path resolution and actual persistence remain behind the Mac façade in this phase.
2. Preserve encoded keys, existing ID types, optional fields, defaults, selected- and hidden-window state, legacy split and pin metadata, and sanitation of credentials in saved URLs. Keep explicit navigation behavior separate from sanitized persistence. Keep fallback decoding where a bad optional preference is isolated from otherwise valid tabs. Preserve export behavior that omits session history/window placement.
3. Use compatibility initializers, forwarding declarations or package-level access where tested internal types and members cross the target boundary. `WebsiteProfileTests` uses `TabNavigation` and `AvenStoreTests` assigns nested workspace fields. Keep mutating behavior and publisher access through the façade. If a type cannot be moved independently, first extract its pure decision and delegate to it from the original declaration.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'WorkspaceTests|WorkspaceMigrationTests|PreferencesTests|PinnedSectionTests|WebsiteProfileTests|SpaceThemeTests'` passes. Check canonical value equality on decode/re-encode of a legacy workspace and a sanitized export. Compare semantic values and key presence, since JSON key order is not part of the format. Corruption and bad references are rejected without overwriting the saved data.

### 1.3 · Extract address, shortcut, profile, and search rules

1. In `Workspace.swift` (`NavigationInput`), `WebsiteProfile.swift`, `SettingsStore.swift` (Traffic Control), and `Preferences.swift`, extract deterministic parsing, host normalization, scheme and profile validation, rule matching and stored values. Preserve exclusions and first-match order. Inject the existing `NSWorkspace` handler lookup at the macOS call site. Keep navigation, network and effect scheduling in their present clients until phases 3–4.
2. Extract `SearchProvider.swift`, `SearchSuggestions.swift`, `HistoryMatch.swift`, `ReaderArticle.swift`, and `CommandBarResult` ranking and comparison URL behavior from `CommandBar.swift`. Preserve original, comparison and safe display URLs as separate values. Keep request construction, query lifetime, source profile, and UI text field state in their existing owner for now. Preserve the current Mac `CommandBar.resultsHeight(for:rowCount:)` and `width(for:)` as presentation helpers. The current result-list test covers fitting the rows and the window cap.
3. Extract `Shortcuts.swift` command identifiers, override normalization/conflict/precedence, and shared catalog metadata. Keep AppKit modifier bits, special key encoding, disabled overrides, the `renameSpace` alias, and current macOS defaults and aliases. Supply actual platform defaults, native event conversion, shortcut display glyphs and keyboard capture at the host edge. This phase preserves the existing keyboard dispatcher.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'WorkspaceTests|WebsiteProfileTests|ShortcutTests|CommandBarTests|CommandBarResultTests|CommandBarInputTests'` passes. New portable tests cover high-value boundaries that currently live only in Mac test modules, such as malformed persisted overrides and comparison versus submitted URL. Keep the same Mac tests as-is.

### 1.4 · Extract ordered UI projections and geometry

1. Use the `sidebarTabIDs` and split selectors in `AvenStore.swift`, `SplitLayout.swift`, and `TabSidebar.swift` to expose the same order, selected item, active pane, grouping and action visibility from typed values. Preserve Essentials, root pins, expanded folder children and regular/split-row order. Use `LibraryView.swift` for archive order/filter and `TabRowMotion.swift` for row follower order. Keep these as queries over the current workspace; the store remains the state owner in this phase.
2. Move reusable rules from `EssentialsLayout.swift`, `TabDropLocation.swift`, and `SplitGeometry.swift` when the inputs can be shared without native frames. Keep the actual viewport, measured row rects, drag capture, scroll, animation and focus in the view. If Foundation geometry is inconsistent across the supported toolchains, use small portable values at the interface and preserve current AppKit-facing geometry through adapters. Match existing precedence, grid capacity, insertion cues and four-pane behavior.
3. Switch existing consumers to the same functions. Preserve named `AvenUI` entry points and return types where `@testable` clients reach them. Remove duplicate inline policy after proving that the new implementation serves the actual production callers.

**Verify** · `swift test --scratch-path .local/swift-build --filter 'PinnedSectionTests|TabDropGeometryTests|TabDropLocationTests|TabDragTests|SplitGeometryTests|EssentialsLayoutTests|TabRowMotionTests|SidebarTabRevealTests'` passes. Confirm normal sidebar, command bar, and management callers reach the new shared projections. Native animation and accessibility contract stays as documented.

### 1.5 · Complete the first compatibility checkpoint

Run the complete macOS suite, portable suites on all three hosts, scoped style, and the [phase gate procedure](../verification.md#phase-gate-procedure). The full signed verifier exercises default and website-profile E2E on current artifacts. No additional focused modes are required for phase 1 unless a step affects a corresponding focused workflow. Record any extra modes run.

**Verify** · All 229 macOS XCTest methods from the phase 0 baseline remain discoverable and pass, plus additive tests. `rg -n '^(@[^ ]+ )?import (AppKit|SwiftUI|Combine|AvenBridge|CoreGraphics|Darwin|Carbon|Network)\b' core/Sources/AvenCore` returns no matches. Phase 0 hashes match. Record the core package build results, compatibility declarations and signed receipt in the [phase index](../README.md). Handoff to phase 2 includes the portable workspace/placement types and verified legacy façades.

If unchanged tests lose internal access, fix the façade or defer moving the declaration. If decoding or UI behavior changes, fix the shared implementation and rerun the unchanged tests. A new migration format, UI change, or forced Apple dependency requires a design decision before proceeding.
