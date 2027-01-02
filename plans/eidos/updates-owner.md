# QUI-657 · General Settings Updates

On 31 December 2026 UTC the inactive projection was checked against Aven
`9ab42b6c`, [Mac General](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift),
[BrowserUpdates](../../platforms/macos/Sources/AvenUI/BrowserUpdates.swift),
[Windows General](../../platforms/windows/WinUI/GeneralSettings.h) and
[Windows update behavior](../../docs/UI_BEHAVIOR.md#windows-app-updates--15-december-2026).

Supply optional [DesktopUpdateSettings](../../core/Sources/AvenCoreDesktopBridge/DesktopUpdateSettings.swift)
facts to [General](../../core/Sources/AvenCoreDesktopBridge/DesktopGeneralSettings.swift)
on presentation and again at dispatch. Pass nil when absent, including
when any Windows update callback is missing. Only supply user-facing
status from the live owner, never diagnostic output. A NUL or more than
4096 UTF-8 bytes rejects the frame. No status is logged.

The optional v1 JSON object carries window, session and revision, boolean
`automatic`, `canAutomatic`, `canPerform`, and strings `action` and `status`.
Mac exposes only the enabled **Download updates automatically** toggle
with action `none`, no status text and canPerform false. Windows shows
**Check for Updates** (`check`) or **Restart to Update** (`restart`) when
staged. Unreadable values clear the toggle and staged state, disable both
actions and show the waiting fallback. A readable empty status follows
the native check capability fallback.

After the exact General session prefix, accept only `automatic|0`,
`automatic|1`, `updates|check` or `updates|restart` for an enabled change.
Current requests consume all groups even on rejection. Revalidate even
the raw status bytes and capabilities for competing groups.
[DesktopGeneralSettingsTests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGeneralSettingsTests.swift)
covers synthetic facts, fallbacks, revocation and replay. The owner only
returns typed update requests. No live updater, preferences, restart,
status announcements or native UI were exercised.

On 31 December 2026 UTC the [paired Swift driver](../../tools/eidos-settings-check/main.swift)
and [Rust peer](../../platforms/desktop/settings-view/examples/search_exchange.rs)
exchanged all six static groups with Eidos #58. The Mac peer only
offers the automatic switch. The Windows peer verified the separate
Check for Updates and Restart to Update requests on two presentations.
Replay of the previous action after the status changed had no effect.
Both peers verified unrelated workspace preferences remained unchanged.
The update payload alone allows up to 32 KiB of encoded JSON because
one UTF-8 byte can require a six-byte escape. Swift tests cover a
4,096-byte control string. Rust checks escaped text independently.
