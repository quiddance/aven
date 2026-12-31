# QUI-614 · Opt-in command field keys

[CommandEditor::mount_with_keys](../../platforms/desktop/command-view/src/editor.rs)
extends the [scoped editor](command-editor.md) for one opening. Existing
mounts retain ordinary Return and native Tab navigation. No live command
route changes.

The host supplies EditorPlatform and a synchronous admission callback.
Eidos asks only for unmodified Tab outside composition. Shift-Tab and
other modified combinations remain native. A current TabRequest carries
the opening session, owner revision and committed edit generation. It
contains no draft or selected target.

Follow the [Swift keyboard contract](command-keyboard.md). Check the
original outer scope, actual editor, current draft, focus, composition,
repeat status and pending native completion. Return false on any refusal,
including an external completion or missing provider. Keep focus traversal
available. Never infer provider eligibility from the selected result.
Do not queue, log or reenter native dispatch during the decision.

Only an admitted Tab with a still-current revision and generation consumes
the presentation. It emits no second EditorEvent. Rejected Tab preserves
the presentation. A committed edit immediately disarms submission until
the matching generation is presented. Retire terminal openings and refresh
continuing ones after consumption as for Return.

Windows requests one submission per Return press. Mac keeps ordinary
Return handling. Both forward the same modifier facts to Swift. The owner
still validates admission and dispatches any resulting effects.

## Verification

Reviewed 31 December 2026 using Aven d1ecf033, QUI-612, QUI-613 and
Eidos #41 1a3539edd9805fdf5e8bcfde4ac55133a9d127a0 docs/controls.md,
include/eidos_ui.h and crates/eidos/src/lib.rs. Run the offline
[editor checks](command-editor.md) with this SDK sibling.
[Headless tests](../../platforms/desktop/command-view/tests/editor.rs)
query plain Tab directly, exercise marked text, external refusal, stale
rows, consumption and retirement, and inspect Return mode and modifier
delivery. The native backends own physical Shift-Tab, key repeat and focus
traversal. These and live input methods require separate guest checks.
Linux ARM64 is compile coverage only.
