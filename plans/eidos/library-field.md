# Shared Library field · QUI-684

Reviewed Aven `7dc7a608` on 1 January 2027. [Mac LibrarySearchField](../../platforms/macos/Sources/AvenUI/LibraryView.swift) and [WinUI LibrarySearchField](../../platforms/windows/WinUI/LibrarySearchField.h) both use a rounded 42-high field with 14-point medium text, a decorative magnifier and a conditional 28-wide Clear Search button. The [Aven font catalog](../../platforms/desktop/icons/aven_font_icons.h) supplies the magnifier and filled close symbol. These are Aven source observations. Native rendering remains unverified.

[LibraryField](../../platforms/desktop/library-view/src/field.rs) owns one Eidos input, commit handling and clear admission on both platforms. Bind a fresh opening UUID, prompt and owner-provided single-line seed. Seed installation emits nothing. Edits advance the generation after synchronous acceptance. The owner must check opening, exact live draft and composition before approving explicit clear. Only approval clears and requests focus. Refusal, dismissal or drop revokes input. Keep text local and discard it on retirement. The [Archive adapter](../../platforms/desktop/library-view/src/search.rs) invalidates old results before forwarding changes. Its existing probe uses the original text button for compatibility. Composed headers use the same editor with the icon appearance.

[Component tests](../../platforms/desktop/library-view/tests/support/search.rs) exercise marked and committed events, seeded input, clear, refusal, reopening and stale results. The field is retained within a section. Cross-section editor identity, prompt changes and composition continuity remain pending Eidos relabeling and integration. Native IME, Windows focus-before-clear, other sections’ native placeholders, high contrast, geometry and screen reader checks remain open. No production activation.


## History sheet · QUI-754

The [shared History sheet](history-view.md) uses the same commit handling
with a plain **Search history** input and no separate clear button. This
follows [ProfileHistorySheet](../../platforms/macos/Sources/AvenUI/ProfileHistorySheet.swift)
at Aven `69d71e76`, reviewed on 2 January 2027. The field requests focus
only on first authorized display. Deletion commits an empty query through
the same callback. Results and the footer retire before owner validation.
The owner decides whether to accept the edit. The history editor retires on
refusal, an invalid current delivery, loss of access or dismissal.

## Header prompts · QUI-858

Reviewed Aven main `40c5a02f` on 2 January 2027 UTC. The
[Mac prompt](../../platforms/macos/Sources/AvenUI/LibraryView.swift)
includes a trailing ellipsis. The Windows
[search field](../../platforms/windows/WinUI/LibrarySearchField.h)
adds that suffix to the placeholder separately from its automation name.
The [shared header](../../platforms/desktop/library-view/src/field.rs)
applies that distinction to Downloads, Archived Tabs, Media and Folios.
Spaces has no search field. The existing Folder and History rules remain
separate. Updating the displayed prompt does not edit the query.

The earlier QUI-857 probes expected a synthetic label without the suffix.
On `7f2ecec7` two isolated [AppKit](../../tools/eidos-settings-probe/native/DownloadHost.swift)
and two [WinUI](../../tools/eidos-settings-probe/native/windows/DownloadHost.cpp)
runs confirmed both the revised Downloads placeholder and the accessible
name, plus retained editor identity, empty states and removal. The checks
read native properties. Screen reader output and exact rendering are open.

## Shared search header · QUI-863

Aven main `40c5a02f` on 2 January 2027 UTC supplied the [Mac](../../platforms/macos/Sources/AvenUI/LibraryView.swift)
and [Windows](../../platforms/windows/WinUI/LibraryView.h) Library references.
Downloads, Media and Archived Tabs now use one shared search row.
Only Downloads supplies a trailing Filter. The regular row provides 12
logical units on each side of the controls and an 8-unit accessory gap.
Media starts Clipboard directly below that row, preserving the horizontal
12 and bottom 20 insets in MediaPanel.swift and MediaPanel.h. Folios,
Spaces, standalone searches, folders and History keep their own layouts.

[Workspace checks](../../tools/eidos-settings-probe/tests/library_sections.rs)
verify geometry, editor retention and clearing on both layouts. At
`ff700e9d` on Eidos `20a9906b`, both native hosts also exercised Downloads
and Archive twice. A fresh [empty Downloads comparison](download-view.md#header-spacing-and-compact-filter--qui-860)
repeated both themes twice per platform. Every main and candidate frame
matched its own QUI-860 predecessor byte for byte. All four main versus
candidate comparisons still fail. This rules out a new difference in the
420 × 400 empty pane only. Other widths, populated rows, Media pixels,
Archive pixels, gestures and animations remain unqualified.

| Paired report | SHA-256 |
| --- | --- |
| Mac | `da089be889cef2387e2b71dc7ba40c36a1462acab871941014026dd6c4cce198` |
| Windows | `1957bf244fa37294181be2d41c7f892402275a56c842f27d1ee334ea0ab5fdc3` |
