# One General pane · QUI-647

[DesktopGeneralSettings](../../core/Sources/AvenCoreDesktopBridge/DesktopGeneralSettings.swift)
coordinates three inactive Settings owners on their existing owner thread.
Create one coordinator for the lifetime of a regular General pane, with
one navigation owner and either a live Mac source identifier or the
Windows workspace. Keep that workspace alive. A replacement source needs
a new coordinator and new group sessions.

Supply one current admission decision and one observation per call. On
Mac include the live navigation scope, source, preference revision,
restore and quit-warning values, sidebar position, full URL setting and
tab switcher preferences. On Windows report which reads succeeded. The
bound owners read the workspace synchronously. Keep the Mac warning
value current even if only the store preferences have a revision.

Each presentation reserves the next revision in **all three** owners.
Deliver the immutable startup, sidebar and switcher bytes together using
their distinct sessions. Each group retains its own version 1 format.
Failure in any group requires clearing the whole view at that revision.
A single available sidebar or address control suffices. Windows Startup
retains its disabled fallback values. On delivery failure or teardown
retire the binding and clear the entire root. A later successful read
uses a higher revision.

Resolve events immediately with fresh facts. An exact version, window,
session and revision prefix consumes the entire presentation before
validation. This includes malformed payloads, stale evidence, denied
access and failed writes. Foreign or old prefixes leave the replacement
intact. Apply typed startup, sidebar and Mac switcher effects immediately
through the original owner. A Windows switcher success already committed
through its existing transaction. Never write it again. Refresh all three
groups after consumption. Check `activeRevision` after dispatch. A nil
result with the original revision still active means a foreign or old
callback was ignored. Losing the active revision means refresh or clear
even when the action was rejected or the write threw. Do not parse the
wire prefix again in the host.

## Provenance

Reviewed 31 December 2026 UTC against Aven `80902854` and its existing
[Startup](../../core/Sources/AvenCoreDesktopBridge/DesktopStartupSettings.swift),
[sidebar](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarSettings.swift)
and [switcher](../../core/Sources/AvenCoreDesktopBridge/DesktopTabSwitcherSettings.swift)
owners. [Synthetic tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGeneralSettingsTests.swift)
cover coordinated revision recovery, cross-group retirement, stale
prefixes, malformed events, changed evidence and a disposable Windows
workspace. This does not mount a native pane or alter any shipping route.

## Integrated checks · 1 January 2027

The [Settings exchange](../../tools/eidos-settings-check/main.swift)
uses the [shared General pane](../../platforms/desktop/settings-view/src/general.rs)
and the same coordinator on both paths. A search from Links must reveal
Tab switcher once in the mounted groups. Mac exposes both sidebar controls.
The synthetic Windows child exposes only the address switch. Selecting
Gallery changes the model once and preserves other preferences. Windows
also checks the stored workspace. A stale menu and stale event must leave
revision 2 active. Loss of admission clears the groups at revision 3.
Revision 4 restores them with Gallery selected.

The [native Mac journey](../../tools/eidos-settings-probe/native/MacGeneralSearch.md)
separately exercises the menu, focus, visible heading, Gallery change
and return to Links. Headless checks use Eidos #51, native Mac checks
use #53. Neither is a browser cutover or live Windows validation.

## Optional Default browser group · QUI-648

The [four-group exchange](../../platforms/desktop/settings-view/examples/search_exchange.rs)
publishes Startup, [Default browser](default-owner.md), the available
sidebar or address group and Tab switcher in that order. The first paired
run caught the Default browser heading being created before Startup.
Publishing in the same order as the mount restores the intended sequence.
The search match moves to index 3. After recovery both owners accept one
Make Default request and reject replays. The Windows fixture still reports
HTTP only on the subsequent frame. No system chooser is invoked.
