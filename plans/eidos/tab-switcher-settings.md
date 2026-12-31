# General tab switcher settings · QUI-625

The [shared owner](../../core/Sources/AvenCoreDesktopBridge/DesktopTabSwitcherSettings.swift)
projects only layout, count and scope into the [three menus](tab-switcher-view.md).
Use one binding for the lifetime of the associated Settings navigation
and its owning regular window. Admission belongs to the host. Retire
on dismissal, lost admission or failed delivery. Recreate the binding
when its owner changes. Neither browser calls this pilot by default.

- Present only the current General section. A locked profile, another pane
  or an unavailable owner cannot issue a frame. Supply the window and the
  binding's fresh session independently to the Rust view.
- On the owner loop pass the emitted bytes unchanged with fresh host and
  admission facts. An event addressed to the current presentation consumes
  it before validation and storage. A different window, session or revision
  cannot consume the current presentation. Reject duplicate changes,
  unsupported keys, malformed values and stale protection or workspace state.
- On Mac bind a separate source UUID to the live store and profile lifetime.
  Supply a fresh MacSnapshot at presentation and resolution with that UUID,
  the exact navigation scope (including window), a source revision and
  the current tab switcher preferences. Advance the revision on relevant
  changes even if the value later returns to its original state. Refresh
  navigation on admission changes and recreate the binding when the source
  changes. Never open a DesktopWorkspace for the live Mac store.
- Resolve Mac edits on the owner loop. Apply the returned typed value
  immediately to the same store through
  [AvenStore.updatePreferences](../../platforms/macos/Sources/AvenKit/SettingsStore.swift#L49-L59)
  without suspending. Change only tabSwitcher. Discard the result if that
  synchronous guarantee cannot be met. The bridge does not write on Mac.
- Windows keeps the [workspace transaction](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift)
  with revalidation of access and workspace revisions and expected values.
  Propagate persistence errors. On either platform refresh from the owner
  or unmount after success, rejection or failure.

## Verification · QUI-636

Reviewed 31 December 2026 UTC against Aven d9267899, following the
[Startup owner](../../core/Sources/AvenCoreDesktopBridge/DesktopStartupSettings.swift)
and [shared preference effect](../../core/Sources/AvenCore/PreferenceEffects.swift).
This updates the original QUI-625 evidence at d125bb4a. The
[component check](component-check.md) pairs the same Rust view with
the [Swift peer](../../tools/eidos-switcher-check/main.swift) twice.
With no flags it changes an in-memory Workspace through the same effect
as AvenStore. With `--windows` it checks both the live and saved disposable
workspace without acquiring a second lease. Both select Gallery, seven
tabs and Current Space, preserve unrelated preferences and reject replay.

The six [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTabSwitcherSettingsTests.swift)
also check mismatched sources, windows and revisions, same-valued navigation
refresh, invalid events, denial and cross-platform owner misuse. These
checks leave real Mac store integration, persistence and menu appearance
unverified.
