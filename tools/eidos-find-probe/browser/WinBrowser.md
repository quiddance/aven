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
The [shared window exchange](../../../plans/eidos/find-exchange.md#batched-find-events--qui-846)
uses the shared [intent decoder](../../../core/Sources/AvenCoreDesktopBridge/FindWireIntent.swift)
for multiple events. The Windows fixture still needs to connect this path,
keyboard commands and recovery for missed edits.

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

## Isolated callback results on 2 January 2027

The macOS host cross-compiled Aven `7e6e2ac0` with merged Eidos #61
(`ce3c7a2b`) for Windows ARM64. Two hidden runs in the Windows guest
returned the exact success marker and exited zero. The host verified
53 WinUI files and 17 Swift files. The transferred copies were retired.

The retained WinStore bridge is older than this checkout. Only
`aven_core_find_action` is imported from that bridge. Its
`DesktopFindAction.swift`, `BrowserCommands.swift` and bridge header were
unchanged between `03c75f16` and the tested revision. These runs cover
the callback boundary only. A current browser build still needs verification.

| Evidence | SHA-256 |
| --- | --- |
| Cross-build receipt | `2ed2f1d759bc4d344def27310767ee86eb4c396bb6446fd0b5a8c5fa70a5c0d6` |
| Executable | `260eb460cb615253a4e3cb63b4f5293871b3b99c4aea607e562a1c7761c6cc5c` |
| First guest log | `6eb1949f7f00986a927c2ffc4e41c54bcb773485883a89da9d67f1b239ec2c1c` |
| Second guest log | `3ca5721f4e776f85a6b013058f82185b496c77bb188d02a6d3c17d6651f68d1b` |
