# Aven shared browser core migration

**Prepared 12 November 2026. The source inventory and seven execution plans are complete. Phase 0 established the signed browser baseline.**

Extract one Swift implementation of Aven's product state, commands, validation, and workflows. The current macOS app becomes the first client. Its existing test suites and signed-browser end-to-end harness must pass unchanged. Chromium continues to own browser services and live pages in C++. Native shells own rendering, animation, OS input, accessibility presentation, and page attachment.

| Document | Use it for |
|---|---|
| [Migration contract and architecture](001-extract-shared-browser-core.md) | Ownership, client contract, compatibility strategy, and high-level sequence |
| [AvenKit inventory](avenkit-inventory.md) | Every source file in AvenKit, including the state and effect families within AvenStore |
| [AvenUI inventory](avenui-inventory.md) | Every UI source file and the preview entry point, including policy that currently lives in view controllers |
| [Verification and engine contracts](verification.md) | Baseline, commands, frozen test inputs, exact renderer coverage, and callback and ownership constraints |

## Execution order

Each linked plan has an edit scope, prerequisites, numbered implementation steps, per-step verification and a phase exit gate. Start with phase 0. Hand forward the verified source fingerprint, unchanged-test hashes and applicable signed E2E results at every phase boundary.

| Phase | Priority | Depends on | Status |
|---|---|---|---|
| [0 · Establish an unchanged macOS baseline](phases/00-baseline.md) | P0 | Signed Apple Silicon GUI runner | Passed. The candidate, saved copy and all six focused modes passed with Barbar paused. |
| [1 · Extract models, validation, and projections](phases/01-models-validation-and-projections.md) | P1 | 0 | Planned |
| [2 · Route tab placement and profile-aware transfer through the core](phases/02-profile-aware-tab-transfer.md) | P1 | 1 | Planned |
| [3 · Migrate workspace, navigation, windows, and auxiliary sessions](phases/03-workspace-navigation-sessions.md) | P1 | 2 | Planned |
| [4 · Migrate commands, UI-derived state, and feature workflows](phases/04-ui-workflows.md) | P1 | 3 | Planned |
| [5 · Migrate storage and service policy](phases/05-storage-and-services.md) | P1 | 4 for integration | Planned |
| [6 · Prove native-client consumption and final compatibility](phases/06-sdk-and-final-compatibility.md) | P1 | 0–5 | Planned |

Phase 3 extends the state and engine-effect path proved by tab transfer. Phase 4 moves policy that still lives in the UI, including its service-facing workflows. Phase 5 supplies portable storage and service rules behind those workflows. Independent phase 5 investigation can start after phase 2. Integrate phase 5 changes after phases 3 and 4 so the shared ownership and client seams are established first. Phase 6 certifies the complete migration, including the original signed E2E suite and all six focused modes.

## Phase 0 verification attempt, 12 November 2026

- The run started before the initial commit. All 202 source-manifest entries still match after the import commit `e694c38392612f76087825413451e505f9310080`. The source manifest digest is `73f9635c2cf6e462e1c6f967f5f9ea41e039a5b2f5766183371b4afe57ef341e`. The frozen 62-file test manifest digest is `59b4c357ff5e71c77ee52d5e29d048de156e7d83319b4a61a5570ea9e4bb9a34`, and the Rust test source hash is `29c54b38220271b5c64d76fb32c8582cc4b7450ee6b922092b4dd02f4980e714`. The current Swift suite discovers 229 tests, including `testCommandBarResultsFitTheirRowsAndStopAtTheWindowCap`. Individual hashes and logs are in `.local/migration-phase-0/`.
- macOS 26.5 arm64, Xcode 26.6, Swift 6.3.3, Python 3.14.6, Go 1.26.3 and Rust 1.96.0. The unfiltered Swift suite passed 147 AvenKit and 82 AvenUI tests with a checkout-local `AVEN_TEST_SCRATCH`. Python passed 34 tests, Go passed four with loopback access, and locked offline Cargo passed three using `.local/cargo-home`.
- `python3 tools/engine.py verify` built and signed `.local/verified/build-fhfzuxzf/out/Aven.app` from verifier input `6cdea233e67bc21c18dcc055d35354ee062adf65dbdf274495a6221b61dcce71`. The candidate failed at split-tile drag. Four retries on that same app found three sidebar drag lift failures and one `Collapsed sidebar did not leave an edge-to-edge page` failure. The sidebar layout check uses a loopback page, where [Developer Mode](../Sources/AvenKit/AvenStore.swift#L203) automatically enables a [toolbar that reserves viewport height](../Sources/AvenUI/AvenView.swift#L649). The [layout assertion](../Sources/AvenUI/EngineSmoke.swift#L1172) expects the page to cover the entire root view. The full verification receipt reports failure, and the saved-copy stage was never reached.
- Diagnostic runs on the candidate passed `--roadmap-only` (6), `--website-profiles-only` (3), `--quick-view-hover-only` (6), `--tab-media-only` (4) and `--pip-only` (14). Both `--developer-mode-only` runs completed five checks and failed `site-permission-bubble` with `Location denial or notification request failed: location-error-1`. Phase 0 remains open.
- The approved smoke fixture changes use Developer Mode overrides for the [sidebar](../Sources/AvenUI/EngineSmoke.swift#L1141) and Quick View layout checks, wait for the old location panel to close before the notification request, and give native drag targets time to settle. The layout and permission assertions, expected check IDs, mouse targets, runner script, fixture files and XCTest sources are unchanged. The Developer Mode focused run passed all six checks on a signed iteration build. The default and saved-copy gates remain open.
- The signed diagnostics found a presented, loaded Quick View whose source renderer still held native focus, delayed focus callbacks that changed split selection after a correct rotation, and a split pane that received native focus on click without a fresh Chromium callback. The 12 November repair uses current focus intent in [Aven's page host](../Sources/AvenUI/PageHost.swift), validates renderer focus in [Aven's Chromium adapter](../chromium/embedder/aven_engine.mm), and reads the native first responder after a pane click in [Aven's window](../Sources/AvenUI/AvenWindow.swift#L111). Implementation references are Aven's `PageHost` and `AVPageImpl` plus `WebContentsViewMac::Focus` and `RenderWidgetHostViewMac::GetNativeView` from the pinned Chromium source. The candidate source manifest is `babec87908c474057b72c6f1b3e80271c1732a6e8e7b7c1c843c66e600011dbd`. The 62-file test manifest is `f3179d9f7affb590833216878750312542fd6388d39b1ac4620305b348fc6b16`, with only the approved driver setup differing from the original freeze. Two signed iteration runs passed all 95 default checks.
- A fresh candidate passed all 95 checks, and the saved copy failed `video-pip-size-toggle`. The native window trace showed repeated incoming Accessibility size writes alternating between 386 × 217 and 579 × 326 points after the resize. Barbar's live query confirmed its window manager was enabled and tracking both the test browser and its PiP window. See the local `verify-final.log`, `pip-window-resize-trace---pip-only:2.log` and `barbar-interference-smoke.log`. A signed run without the competing window management is pending.

## Phase 0 completion, 12 November 2026

- With Barbar's window management temporarily disabled, the full verifier passed 229 Swift, 34 Python, and three locked Rust tests. The separate uncached Go run passed all four tests. The candidate and saved copy each passed all 95 default renderer checks. The saved copy passed the six focused runs with 6, 3, 6, 6, 4, and 14 checks respectively. Barbar's original setting was restored and verified after the runs.
- The saved app is `.local/verified/build-jgbnk6c4/out/Aven.app`. The passing receipt is archived at `.local/migration-phase-0/barbar-paused/verification.json` with source and toolchain input `bd1bc9b29ffdaaf7c3fc25092a2e27ac2be3efe1356c3aa2a8cbfdbb414f167f`. The same directory contains the signed verifier and focused logs. The approved test manifest `f3179d9f7affb590833216878750312542fd6388d39b1ac4620305b348fc6b16` and Rust source hash above are the migration freeze. The source manifest matched the candidate manifest recorded above.
- Scoped formatting comparisons and lint found no new findings. The edited files have existing formatter findings and `AvenWindow.swift` has a pre-existing `weak_delegate` lint finding.

## Handoff rules

- Use the [current UI behavior](../docs/UI_BEHAVIOR.md) and [design philosophy](../DESIGN.md) when moving state that drives the macOS client. Refresh affected source references under [AGENTS.md](../AGENTS.md#ui-behavior-and-design-documentation).
- Preserve the existing tests, E2E scripts and in-app driver after the approved setup adjustment, selectors, expected check IDs and fixture bytes. Add new portable tests in their own target. Use the [phase gate procedure](verification.md#phase-gate-procedure) for current-source and current-artifact verification.
- Update a phase's status only after its exit gate. Record the named test or prerequisite for any open gate. A focused test pass is iteration feedback. Phase acceptance requires the complete applicable compatibility gate.

The checkout had no Git `HEAD` when reviewed. The inventories use paths and symbols from the working tree, and the verification guide records a fingerprint for the existing tests and fixtures. Compare those inputs before implementation. The pinned engine is Chromium `158.0.8127.18`, revision `6449d9f9a6a906edff724b7b220199b3fde4615c`, bridge ABI 33. The existing receipts have older source and native fingerprints. They cannot establish a green baseline for this source tree.

The findings come from Aven source, test and build tools, and its pinned Chromium checkout reviewed on 12 November 2026. The plan describes changes to Aven's own implementation. Follow [AGENTS.md](../AGENTS.md) and [CODE_STYLE.md](../docs/CODE_STYLE.md) when executing it.
