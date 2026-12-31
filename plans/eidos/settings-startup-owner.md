# General Startup decisions · QUI-632

[DesktopStartupSettings](../../core/Sources/AvenCoreDesktopBridge/DesktopStartupSettings.swift)
is inactive. Create one binding for an owned regular Settings presentation.
Run it synchronously on the owning loop. Pass the current General scope,
host and fresh native admission to present. Read the same facts again at
invocation. Retire on loss of admission, closure or replacement, and remove
the controls when a read fails.

- On Mac use no DesktopWorkspace. Supply the live AvenStore restore value
  and resolved AppStorage warning. Both controls are normally enabled.
  Execute a restore decision through the store's existing preference update
  and a warning decision through the existing QuitWarning binding.
- On Windows bind the exact DesktopWorkspace. Supply successful native read
  flags for each preference, including setter availability. Missing restore
  displays off and missing warning displays on. Disable each unavailable
  control independently. Admission includes the existing pinned General
  owner, visibility and lifetime checks and, for changes, foreground status.
  Use the existing pinned setters with their readback and error handling.
  Restore stays on the shared updateBrowserPreferences path, including its
  navigation cleanup. Warning remains a workspace preference on Windows.

Version 1 frames carry window and fresh session UUIDs, a positive increasing
revision and four booleans (restore, warn, canRestore, canWarn). An exact
ASCII prefix of `1|WINDOW|SESSION|revision|` consumes that frame even on a
malformed suffix, denial or no-op. Only `restore|0`, `restore|1`, `warn|0`
and `warn|1` can return a typed change. Apply once immediately and refresh
from the owner after success or failure. Never queue the effect. Mac values
are observations, so the owner must retire across intervening context changes
even if values return to their previous state.

## Provenance

Reviewed Aven ea7379df on 2027-01-01. Mac AvenUI SettingsWindow.swift and
AvenPrompt.swift, AvenKit SettingsStore.swift, Windows WinUI GeneralSettings.h,
chromium/window.cc (ReadPinnedGeneral and ChangePinned methods), desktop
chromium/desktop.cc and application_quit.h establish storage and gates.
AvenCore Preferences.swift, Feedback.swift and PreferenceEffects.swift,
DesktopBrowserPreferences.swift and DesktopTabSwitcherSettings.swift supply
the shared conventions. DesktopStartupSettingsTests use synthetic values and
temporary workspaces. No real defaults, live routing, restart, quit,
native focus or persistence effects were exercised.
