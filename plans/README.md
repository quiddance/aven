# Aven shared browser core migration

**Prepared 12 November 2026. The source inventory and seven execution plans are complete. The signed browser baseline is pending.**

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
| [0 · Establish an unchanged macOS baseline](phases/00-baseline.md) | P0 | Signed Apple Silicon GUI runner | Earlier Swift, Python, Go and Rust runs passed. The current test fingerprint and signed renderer baseline need fresh verification. |
| [1 · Extract models, validation, and projections](phases/01-models-validation-and-projections.md) | P1 | 0 | Planned |
| [2 · Route tab placement and profile-aware transfer through the core](phases/02-profile-aware-tab-transfer.md) | P1 | 1 | Planned |
| [3 · Migrate workspace, navigation, windows, and auxiliary sessions](phases/03-workspace-navigation-sessions.md) | P1 | 2 | Planned |
| [4 · Migrate commands, UI-derived state, and feature workflows](phases/04-ui-workflows.md) | P1 | 3 | Planned |
| [5 · Migrate storage and service policy](phases/05-storage-and-services.md) | P1 | 4 for integration | Planned |
| [6 · Prove native-client consumption and final compatibility](phases/06-sdk-and-final-compatibility.md) | P1 | 0–5 | Planned |

Phase 3 extends the state and engine-effect path proved by tab transfer. Phase 4 moves policy that still lives in the UI, including its service-facing workflows. Phase 5 supplies portable storage and service rules behind those workflows. Independent phase 5 investigation can start after phase 2. Integrate phase 5 changes after phases 3 and 4 so the shared ownership and client seams are established first. Phase 6 certifies the complete migration, including the original signed E2E suite and all six focused modes.

## Handoff rules

- Use the [current UI behavior](../docs/UI_BEHAVIOR.md) and [design philosophy](../DESIGN.md) when moving state that drives the macOS client. Refresh affected source references under [AGENTS.md](../AGENTS.md#ui-behavior-and-design-documentation).
- Preserve the existing tests, E2E scripts and in-app driver, selectors, expected check IDs and fixture bytes. Add new portable tests in their own target. Use the [phase gate procedure](verification.md#phase-gate-procedure) for current-source and current-artifact verification.
- Update a phase's status only after its exit gate. Record the named test or prerequisite for any open gate. A focused test pass is iteration feedback. Phase acceptance requires the complete applicable compatibility gate.

The checkout had no Git `HEAD` when reviewed. The inventories use paths and symbols from the working tree, and the verification guide records a fingerprint for the existing tests and fixtures. Compare those inputs before implementation. The pinned engine is Chromium `158.0.8127.18`, revision `6449d9f9a6a906edff724b7b220199b3fde4615c`, bridge ABI 33. The existing receipts have older source and native fingerprints. They cannot establish a green baseline for this source tree.

The findings come from Aven source, test and build tools, and its pinned Chromium checkout reviewed on 12 November 2026. The plan describes changes to Aven's own implementation. Follow [AGENTS.md](../AGENTS.md) and [CODE_STYLE.md](../docs/CODE_STYLE.md) when executing it.
