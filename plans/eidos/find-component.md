# Shared Find controls · QUI-554

The [Find view](../../platforms/desktop/find-ui/src/lib.rs) mounts inside
an existing Eidos root. Both experimental desktop hosts reach it through
the [pilot adapter](../../tools/eidos-find-probe/src/lib.rs). The regular
browser and private windows still use their original routes.

## Integration

Mount `FindView` once with `Appearance::Desktop` and retain the returned
handle on the UI thread. The parent keeps the root snapshot receiver.
Apply a complete `FindSnapshot` with the displayed and spoken counts,
button availability, help, accelerator labels, visibility and focus request.
Only an explicit `replace_query` writes the editor. Supply the outer panel
width when the native border reduces the Windows viewport. The optional
`match_labels` formatter covers the reviewed US English phrase pair.

Handle `FindIntent` in the parent. Edits carry committed text and submits
carry the original modifiers. Previous, Next and Close remain distinct.
Return false for an undelivered edit. This suspends navigation until an
accepted edit or an explicit replacement, while Close keeps its own
availability. The parent owns search, browser commands and document
identity. The pilot checks wire generations and revisions, queues JSON
intents and supplies the native factories. Its original unstyled fixture
uses `Appearance::Plain`.

The [presentation](../../platforms/desktop/find-ui/src/presentation.rs)
keeps the Mac row, Windows grid, local control styles and accessibility
labels together. Native hosts own popup placement, panel chrome, template
registration and input integration. No framework additions are required.

## Verification and provenance

On 31 December 2026 the extraction used Aven draft `93ddcefc`, its
[existing pilot](../../tools/eidos-find-probe/README.md), the
[documented behavior](../../docs/UI_BEHAVIOR.md) and the
[embedding plan](../eidos-desktop.md). The implementation uses the public
[Eidos #25 API](https://github.com/quiddance/eidos/tree/75139a99879b82c9dc2425cd019a1764b37e2025)
from a sibling checkout. The synthetic fixtures exercise both platform
input shapes without browsing. [Component tests](../../platforms/desktop/find-ui/tests/component.rs)
cover embedding, typed intents, retained edits and atomic rejection.
The pilot still checks generation changes, transport failures, help,
selection, geometry and host commands.

Run offline locked Cargo tests with default features and again with
`--all-features` for both `platforms/desktop/find-ui` and
`tools/eidos-find-probe`. The [combined archive](../../tools/eidos-find-probe/combined/README.md)
continues to select pilot features through `aven-find-probe`.

The Mac host passed four component tests and 27 pilot tests with defaults,
then six and 29 with all features. The combined root isolation test passed
in both configurations. Rustfmt and Clippy passed for the component and
pilot. Default and opt-in combined static archives built for ARM64 macOS
and Windows MSVC. Both opt-in archives exported the two Find factories
and the single default Eidos entry point.

This inactive slice does not verify real browser delivery, focus,
accessibility, rendering, motion or end-to-end behavior. Keep the existing
[implementation and activation gates](../eidos-desktop.md#implementation-and-activation)
and the open [Mac](../../tools/eidos-find-probe/visual/macos/README.md)
and [Windows](../../tools/eidos-find-probe/visual/windows/README.md)
visual differences.

## Shared transport · QUI-574

The [Find wire crate](../../platforms/desktop/find-wire/src/lib.rs) extracts the existing probe snapshot schema, transition checks, count decoding and event encoding. Its `prepare` method validates the next delivery without modifying the live generation or query revision. Commit that delivery only with the accepted view state. The existing [probe](../../tools/eidos-find-probe/src/lib.rs) keeps its factories, legacy unversioned support and feature choices. No native route or C entry point changes.

The 31 December 2026 review used Aven draft `e12f6107`, the probe’s [generation tests](../../tools/eidos-find-probe/src/generation_tests.rs), [Find intent ownership](find-intents.md) and [Eidos #25](https://github.com/quiddance/eidos/tree/75139a99879b82c9dc2425cd019a1764b37e2025). Count decoding tests moved with the implementation. Run the standalone wire and probe suites with default and all features, using their locked dependencies. The isolated desktop composition uses its own Eidos pin.
