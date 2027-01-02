# Windows Find browser callbacks · QUI-787

[WinBrowser.cpp](WinBrowser.cpp) exercises a regular window's Find callbacks in
the [hidden WinUI fixture](../native/WinFixture.h). It mounts the existing
presented Rust component once. A synthetic owner supplies current document
identity, popup admission and composition state on each dispatcher turn.
A document ID must change on replacement, including a same-URL reload.
The fixture denies focus requests, never opens a popup and requires the
editor to remain unfocused. Nothing is installed in either browser.

The adapter copies one borrowed Eidos event before returning, then drains
it once against the current owner and opening. The [Rust check](../src/browser.rs)
uses the shared [wire encoder](../../../platforms/desktop/find-wire/src/lib.rs)
to match the actual bytes for a button or the next committed edit using the
live field value. Scope IDs stay unsigned integers. The test sequence supplies
no expected action to the adapter. A suppressed edit cannot resume the old
query. This deliberately narrow fixture accepts one event at a time.
A live integration still needs the shared [intent decoder](../../../core/Sources/AvenCoreDesktopBridge/FindWireIntent.swift),
batch handling, keyboard commands and recovery for missed edits.

The destination is a synthetic instance of [UiCallbacks](../../../platforms/windows/chromium/ui_bridge.h).
Its Find handler invokes the same [shared action resolver](../../../platforms/desktop/prototype/workspace.h)
as [WinStore](../store/Windows.md). Its dismissal handler only records receipt.
The probe checks the following behavior.

- Editing 東京 reaches initial forward search. A count-only update preserves
  the editor, text and selection. The arrows request forward and backward steps.
- A competing surface and composition each suppress a queued step.
- Replacing the document retires the old count and Close. A new opening keeps
  the window query. Withdrawing admission during a pending edit retires the
  opening and its counts without searching. Reopening restores the last
  accepted query. Clearing stops search, disables arrows and rejects an old
  count from that same opening. Close is delivered once and separately.

## Checks and limits

Run the Find probe crate's `browser::exact_live_editor_and_scoped_commands_only`
test. Follow the [WinStore build and isolated launch](../store/Windows.md#reproduce)
using a rebuilt archive exporting `aven_probe_find_command`, this C++ source
and a distinct WinBrowser executable. Require exit zero and
`PASS: WinUI browser Find callback fixture`. Keep the guest watchdog,
hidden-window and retirement checks. No attached-popup run is required.

Reviewed 2 January 2027 UTC at Aven `5c9c2aab` and Eidos
`ce3c7a2b74a62684559bd1bfd017007b98723668`.
[AvenView](../../../platforms/windows/WinUI/AvenView.h) and
[PageFindBar](../../../platforms/windows/WinUI/PageFindBar.h) own popup,
composition, focus and callback delivery. The [regular host](../../../platforms/windows/chromium/window.cc)
resolves the current window. [Desktop::FindSession](../../../platforms/desktop/chromium/desktop.cc)
owns renderer request matching, primary-page retirement and search effects.
The fixture assumes counts already passed that request check. It cannot
establish real selection changes, Chromium search, native IME behavior,
popup attachment, focus restoration, private-window isolation or visual
parity. The [attached-popup investigation](../../../plans/eidos/windows-find-attached.md)
remains separate.
