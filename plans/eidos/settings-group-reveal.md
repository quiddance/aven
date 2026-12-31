# Revealing Settings headings · QUI-638

Mount [Startup](../../platforms/desktop/settings-view/src/startup.rs)
and [Tab switcher](../../platforms/desktop/settings-view/src/switcher.rs)
in an ordinary Eidos scroll region. The caller rechecks the
[authorized search destination](settings-catalog.md), owner, live pane
and visibility. Call `reveal(revision)` on the matching group after its
accepted frame has mounted. Use the group revision, independent of the
search revision.

The [shared group](../../platforms/desktop/settings-view/src/preferences.rs)
retains the existing accessible heading for one request per revision.
A stale or early request returns false without consuming a later target.
A batched replacement can be requested after the keyed subtree mounts.
Clearing, invalid input, an accepted edit or disposal prevents future
requests. An edit cannot cancel an issued scroll to a still-mounted heading.
Drain the layout updates before dispatching more input.
A pending menu change blocks a reveal even before its observer runs.
Visible headings remain reachable when their switches are disabled.
Revealing a heading leaves its control values and edit eligibility intact.

True means the view issued a request. The
[Eidos #51 navigation contract](https://github.com/quiddance/eidos/blob/48b8fda22c4e113a6c24d08e711a4e8a2d8cb0c2/docs/navigation.md)
lets the nearest ordinary scroll region act after layout, without moving
focus. Only the last request per scroll region survives a batch. Hidden
or removed targets cannot establish a successful native reveal.

Reviewed 31 December 2026 UTC against Aven `52b90dfd` and Eidos #51.
The [headless tests](../../platforms/desktop/settings-view/tests/reveal.rs)
inspect command 64, both heading IDs and the scroll owner, reject focus
commands, exercise replacement and retirement, and verify edits after
reveal. They do not verify native offsets, visibility or keyboard focus.

The isolated [WinUI probe](../../tools/eidos-settings-probe/native/windows/reveal.md)
passed twice on #51. The [AppKit probe](../../tools/eidos-settings-probe/native/Reveal.md)
caught a 17-point overrun on #51. The same checks passed twice on #53
with the scrollbar space reserved by Eidos. Browser integration remains open.
