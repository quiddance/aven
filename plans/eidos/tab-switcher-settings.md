# General tab switcher settings · QUI-625

The [shared owner](../../core/Sources/AvenCoreDesktopBridge/DesktopTabSwitcherSettings.swift)
projects only layout, count and scope into the [three menus](tab-switcher-view.md).
Use one binding for the lifetime of the associated Settings navigation
and its owning regular workspace. Admission belongs to the host. Retire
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
- Use the existing workspace transaction and preference validation. Preserve
  other preferences. On success, rejection or a thrown persistence error,
  request a fresh projection or unmount. Propagate storage errors to the
  host. Never treat the transient menu state as a saved choice.

Reviewed 31 December 2026 against Aven d125bb4a, the existing
[preference update](../../core/Sources/AvenCore/PreferenceEffects.swift),
[workspace bridge](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift)
and QUI-624. The [component check](component-check.md) pairs both host
configurations with the same Rust view. Each uses a disposable workspace,
chooses Gallery, seven tabs and Current Space, and rejects replay.
[Swift](../../tools/eidos-switcher-check/main.swift) checks the complete
in-memory preferences and reads the saved snapshot with AvenCore after
each edit without acquiring a second workspace lock. The independent
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTabSwitcherSettingsTests.swift)
also cover denied, stale, oversized and malformed events. These checks
do not establish live browser integration or native menu appearance.
