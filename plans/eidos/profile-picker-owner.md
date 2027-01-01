# Profiles picker and management menu · QUI-759

## Scope

This inactive Settings header previews the Profiles selector, the selected
profile’s Space count and Manage Profiles. It requires an accessible selection
and omits locked profiles entirely. Existing clients can show redacted entries.
The preview leaves those entries, unlock, icons and downstream dialogs outside
this header.

The [paired check](../../tools/eidos-settings-check/main.swift) switches between
two profiles with the same name and opens both editor modes from the
management menu. Since QUI-760 the [combined pane](profile-pane-owner.md)
refreshes the picker and preferences in one Settings root. The paired
exercise checks the folder and custom provider list after each switch.

## Host responsibilities

Keep one [DesktopProfilePicker](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePicker.swift)
per Settings window. Start from the invoking Space’s profile. Share the
selection with [Profiles preferences](profile-owner.md) alone. Other Settings
pickers keep independent selections. On a selection request, use the returned
profile and fresh generation together and refresh the preferences. Returning
to the same profile still requires a fresh generation. Space assignments stay
unchanged.

Provide the current navigation scope and admission for the Profiles pane.
Refuse admission while busy or unable to act. On Mac, supply the current
presentation workspace and its revision, the selected profile’s access
decision and the set of profiles that pass
[AvenStore.isProfileAccessible](../../platforms/macos/Sources/AvenKit/ProtectedBrowsing.swift)
in that same sample. Advance the revision on roster or access changes,
including lock and unlock. Windows reads the live workspace and its protected
access grants. Recheck the inputs on every action and freshness check. Remove
the header if those inputs expire. Retire outstanding actions on dismissal.

## Frame and actions

The view receives the window, session, revision, style, accessible names in
workspace order, zero-based selection, Space count and confirmation availability.
The owner keeps profile IDs private and checks their order even for identical
names. Duplicate IDs invalidate the frame. Each of 1–256 displayed names
must be nonblank, free of controls and at most 4,096 UTF-8 bytes. The encoded
version 1 frame must fit in 64 KiB.

One matching envelope consumes its frame. Selection requires a canonical
decimal index different from the current index. New and Edit request an editor
for the current context. Remove requests confirmation only. Both native menus
allow confirmation when more than one profile exists in total, even if only
one is visible here. The eventual removal operation owns reference checks.
The preview never writes to the workspace.

## Evidence

First-party source review on 1 January 2027 at Aven a8366c23 covered
[Mac Profiles](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[Windows Profiles](../../platforms/windows/WinUI/ProfileSettings.h),
[the shared Windows data source](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift)
and [Settings behavior](../../docs/UI_BEHAVIOR.md#settings).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfilePickerTests.swift)
cover duplicate names, changed ordering, stale grants, one-shot actions,
protected profiles and data limits. Native focus, menu behavior and appearance
still require host verification.
