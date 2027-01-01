# Reset All Shortcuts · QUI-765

## Opening and dismissal

The [Shortcuts owner](../../core/Sources/AvenCoreDesktopBridge/DesktopShortcutPresentation.swift)
accepts Reset All only when the active platform has overrides, including
disabled bindings. Search can hide every customized row without disabling
Reset All. The list request stages a confirmation in resetConfirmation.
Only a confirmed reply yields a reset proposal. Neither step changes
bindings or registers keys.

Both clients ask **Reset all shortcuts?** and explain **Your custom keyboard
bindings will be replaced with Aven’s defaults.** The choices are
**Reset Shortcuts** and **Cancel**. Windows makes Cancel the default.
The view gets the platform style, version 1, a fresh session UUID and an
empty name. It receives no command, query, binding or Space information from
the confirmation. The [one-use confirmation](../../core/Sources/AvenCoreDesktopBridge/DesktopRemovalConfirmation.swift)
consumes the first reply for that session, including malformed replies.
Cancel discards the request. A retry requires another list action.

## Authority

Supply current Settings navigation and admission, exact query and the
[platform observations](shortcut-controls.md) used by the list. Mac must
supply the full effective binding map and current available commands.
Advance its revision on source, access, layout, selection or binding changes,
including a switch back to the same selection. Windows consults the live
owner, protection grants and shortcut catalog.

Opening and replying both recheck the original presentation. The selected
Space, tab and profile, effective bindings and full override map matter
even when the displayed search results look unchanged. A changed selection,
lost access, dismissal or replacement retires the pending or open request.
Recheck authority before any future write.

## Evidence

Reviewed Aven 1976b449 on 1 January 2027 using the
[Mac pane](../../platforms/macos/Sources/AvenUI/ShortcutSettings.swift),
[Mac store](../../platforms/macos/Sources/AvenKit/AvenStore.swift),
[Windows pane](../../platforms/windows/WinUI/ShortcutSettings.h),
[shared shortcut controller](../../core/Sources/AvenCore/ShortcutController.swift)
and [Settings behavior](../../docs/UI_BEHAVIOR.md#settings).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopShortcutResetTests.swift)
exercise filtered overrides, exact frames, cancellation, stale bindings,
access changes and replay. Native dialog behavior, keyboard handling and
persistence remain outside these synthetic checks.
