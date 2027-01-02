# Remove Profile confirmation · QUI-762

## One confirmation per request

Create a [DesktopProfileRemoval](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileRemoval.swift)
when the [Profiles picker](profile-picker-owner.md) requests confirmation.
Pass its exact selection, including the generation. Keep one session for
one frame and one reply. On dismissal retire it. Start any retry from a
fresh picker request.

Both clients offer confirmation while more than one profile exists.
Recheck the Settings scope, source, selection, workspace and access revision,
and the original profile’s name and icon before accepting the reply. A
selection change, lock, stale snapshot or lost owner closes the request.
Require admission for a regular Settings window on every call.

Mac supplies the authoritative workspace used for removal checks, the
current selected profile grant, and accessible IDs from that same store.
A display copy may omit references and is unsuitable for eligibility checks.
Advance the store revision on workspace and access changes. Windows reads
the current workspace and protection grants directly.

## Frame and outcome

The version 1 frame carries a session UUID, platform style and name.
Mac leaves the name empty. Windows shows the selected profile’s name
under the picker’s nonblank, control-free 4,096-byte UTF-8 limit.
Neither profile IDs nor reference details cross into the view.

A matching session consumes the reply even if the action is malformed.
Cancel ends the request. Confirm checks the target’s current import state and
[shared profile eligibility](../../core/Sources/AvenCore/WorkspaceCommands.swift).
Windows also checks live references such as open Glances and Quick Views.
The result is a blocked selection or a removal proposal. The host must
recheck eligibility at any future write. This preview never removes records,
scripts or site data.

## Evidence

First-party review on 1 January 2027 at Aven 1b9f27c5 covered the
[Mac confirmation](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[Mac store](../../platforms/macos/Sources/AvenKit/SettingsStore.swift),
[Windows dialog](../../platforms/windows/WinUI/ProfileSettings.h),
[Windows removal checks](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift)
and [Settings behavior](../../docs/UI_BEHAVIOR.md#settings).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfileRemovalTests.swift)
cover frame contents, session replay, changed authority, imports and references.
Native focus, appearance and live removal remain outside those checks.
