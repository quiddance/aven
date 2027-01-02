# Shortcuts in Settings · QUI-731

On 1 January 2027 the reference at Aven `18d7100f` was the
[Mac pane](../../platforms/macos/Sources/AvenUI/ShortcutSettings.swift),
[Mac keyboard layout](../../platforms/macos/Sources/AvenKit/Shortcuts.swift),
[Windows pane](../../platforms/windows/WinUI/ShortcutSettings.h) and
[Windows catalog](../../core/Sources/AvenCoreDesktopBridge/DesktopShortcuts.swift).
The isolated component uses Eidos `b27be025`.

## Data and actions

Mount the [shared pane](../../platforms/desktop/settings-view/src/shortcuts.rs)
through [SettingsPanes](../../platforms/desktop/settings-view/src/panes.rs).
The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopShortcutPresentation.swift)
uses [AvenCore matching](../../core/Sources/AvenCore/SettingsPresentation.swift)
for command names, categories and displayed bindings. Mac supplies effective
bindings and displayed keys from the current keyboard layout. Windows uses
the existing desktop shortcut controller. Exclude numbered protected Spaces
before filtering. Keep the numbers assigned to all remaining Spaces.

Show each available command once in its category. When the filtered list is
empty, show **No matching shortcuts**. Record, reset and disable use indexes
in that exact list. Reset requires a customized row. Reset All depends on the
entire catalog even while filtered. It requests confirmation. No input from
the view can directly update a binding. Verify scope, access, query, source
revision and the current catalog before accepting an action. Refresh the
view after a request. Changing sections retires the previous controls.

## Checks and limits

The [Swift peer](../../tools/eidos-settings-check/main.swift) and
[Rust peer](../../platforms/desktop/settings-view/examples/search_exchange.rs)
use one disposable Settings window per layout. Exercise an assigned New Tab
shortcut, the disabled override, both reset requests and an empty result.
Reject retired actions after refresh and return to General. No key capture,
live preferences, dialogs or OS registrations are involved.

This slice covers the list and requests. Interactive search entry, native
recording, conflict feedback, confirmation, focus, accessibility, animations,
reduced motion and comparison with main still need verification.

## Native controls · QUI-732

On 1 January 2027 both [AppKit](../../tools/eidos-settings-probe/native/ShortcutHost.swift)
and [WinUI](../../tools/eidos-settings-probe/native/windows/ShortcutHost.cpp)
passed twice against the [same synthetic journey](../../tools/eidos-settings-probe/src/links.rs)
at Aven `e77f3acf`, Eidos `b27be025`. Build on the Mac and use only an
isolated Mac guest with the icon font and `--guest-workspace`, or a hidden
Windows ARM64 host with the icon font and app-local runtime.

Start with Shortcuts selected, New Tab assigned and Reset unavailable.
Request recording, disable the binding, verify the unassigned label, reset
it and request confirmation for Reset All. Select General and invoke the
retired shortcut again. Verify that the old control issues no action.
The Mac check uses a key window inside the guest. Windows verifies visible
ancestors within the hidden root and counts native button clicks, including
one on the detached control. Neither run verifies physical input, pixels or
the effects beyond these requests.

QUI-748 extends this same check through [Privacy and Diagnostics](settings-panes.md#native-privacy-checks--qui-748) after verifying the return to General.
