# QUI-601 · On-demand Settings search on Mac

[DesktopSettingsDemand](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsDemand.swift)
is an inactive opt-in owner. It shares the existing sidebar navigation and
[search transfer](settings-search-transfer.md). The ordinary transfer still
rejects Mac frames. Windows keeps its permanent header and section history.
No pane-local filter, host editor, application command or shortcut changes.

## Host contract

- Retain one owner per Settings window on the native event loop. Resolve
  `.menu` and `.shortcut` synchronously in key Settings only. The host checks
  current command availability and supplies focus and admission. Only
  `.settings` can open. Local editors, marked text, shortcut recording,
  modals and other windows keep their input. Locked and missing-source
  panes cannot open search. No global binding or key equivalent is assigned.
- `open` returns a closed-list v1 frame with a new session and revision 1.
  Mount and focus only the transient editor. Keep the query and composition
  native. Send edits with the issuing session and revision and a fresh
  context. Use current capability flags and the [Mac catalog](settings-catalog.md).
  Only static rows enter frames. Never log queries or
  substitute account titles. Never copy or clear local filter contents.
- Use the existing v1 `pick:N`, `enter` and `back` events. Highlighted Return
  selects the captured index. Bare Return selects the first result. No
  matches leaves the pane unchanged. Ignore stale callbacks. On Escape or
  transient dismissal use `dismiss` with the originating session and revision.
  Restore prior focus only if still appropriate for the current native owner.
- A successful action closes search. Apply `clearSearch` only to that editor.
  Present the new navigation snapshot without rotating its scope. Apply the
  ordered focus and scroll effects, checking `canReveal` with fresh context
  before and after layout. Reopening invalidates outstanding reveals.
- When the chosen pane differs, a subsequent opening offers one Back to the
  exact previous pane, including nested Site Transparency. This restores the
  previous navigation history. A same-pane choice offers no redundant Back.
  Closing the transient editor alone preserves the return. Another navigation,
  capability change or context replacement invalidates it.
- Lorica's Site exceptions editor is local to the mounted Privacy pane. A committed
  departure from Privacy can replace `macSiteExceptions` with
  `macSiteProtection` as the pane unmounts. Only the destination scope can
  accept that one-way replacement for delayed reveal or Back on reopen.
  The original flags may still be visible before layout. All other flags
  must match, including the destination's access gates. Edits and choices
  always require the exact flags of the displayed frame. Returning to
  Privacy restores the pane without reopening its old exceptions editor.
- On admission loss, failed delivery or context replacement call `invalidate`
  and unmount the editor. Refresh navigation on ownership or capability
  changes even if values look identical. Call `retire` on Settings close.
  Retired owners cannot reopen.

## Evidence and limits

Reviewed 31 December 2026 against Aven `620955cc`, the owner's on-demand
choice in [QUI-601](https://linear.app/quiddance/issue/QUI-601),
[SettingsWindow.swift](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift),
[shared navigation](settings-navigation.md), [Windows search behavior](../../docs/UI_BEHAVIOR.md#windows-settings-header-and-search--15-december-2026)
and [design](../../DESIGN.md). Swift 6.3.3 with Custos `b0ffc57d` passed
30 focused synthetic tests, including [nine demand tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsDemandTests.swift).

```sh
swift test --scratch-path .local/swift-build --disable-automatic-resolution -j 4 -Xswiftc -gnone \
  --filter 'DesktopSettingsCatalogTests|DesktopSettingsDemandTests|DesktopSettingsSearchTransferTests|DesktopSettingsSearchTests|DesktopSettingsNavigationTests'
```

Follow-up on 31 December 2026 at Aven `842d694d` checked the local
`exceptionsOpen` state in [ContentBlockingSettings.swift](../../platforms/macos/Sources/AvenUI/ContentBlockingSettings.swift)
and pane replacement in SettingsWindow. The expanded filter above passed
39 tests, including the Mac catalog and the departure tests for Browsing
data in Profiles. Scoped lint and format checks passed.

No native menu, shortcut, field, focus restoration, accessibility, motion
or live layout was exercised. Host delivery and qualification remain open.
