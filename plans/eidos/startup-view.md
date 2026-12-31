# General → Startup · QUI-633

The inactive [Startup group](../../platforms/desktop/settings-view/src/startup.rs)
presents “Restore browsing windows when Aven opens” and “Warn before
quitting” in that order. Each switch carries the full accessible name.
The adjacent visible label is decorative. The owner supplies the two
values and each control’s availability independently. The view never
reads or writes preferences and does not infer defaults.

Mount `aven_settings_view::startup::Startup` once per Settings opening
with independently supplied canonical window and session UUIDs. Pass
the expected positive revision and complete object bytes to `apply`.

```json
{"version":1,"window":"AAAAAAAA-BBBB-CCCC-DDDD-000000000001","session":"AAAAAAAA-BBBB-CCCC-DDDD-000000000002","revision":1,"restore":true,"warn":true,"canRestore":true,"canWarn":true}
```

Only an actual change to an available switch emits
`1|WINDOW|SESSION|revision|field|value` in UTF-8 without a newline.
The field is `restore` or `warn`. The new value is `0` or `1`.
Both controls disable after one change. The owner rechecks admission
and supplies a higher revision whether it accepts or rejects the change.
A fresh revision replaces the controls. A clear, malformed frame, scope
mismatch or replay revokes the presentation. The 4096-byte frame limit,
revision checks and callback lifetime are shared with the
[Tab switcher](tab-switcher-view.md) in the private
[preference group](../../platforms/desktop/settings-view/src/preferences.rs).
Drop the mount on close. Use a new session on reopening.

## Verification

From `platforms/desktop/settings-view`,
run `cargo test --offline --locked`. The [Startup tests](../../platforms/desktop/settings-view/tests/startup.rs)
inspect Eidos switch commands and dispatch checked-state changes for
both directions, independent denial, replay, replacement and teardown.

Run `cargo run --offline --locked --example startup_exchange` for the
synthetic Mac peer or append `-- --windows` for Windows. Send window and
session on separate lines, then three LF-terminated JSON frames. Start
with both switches on and available. Apply the emitted Restore-off intent
in memory for revision 2 and the Warn-off intent for revision 3. Both
remain available on Mac. Windows disables only Restore in frame 3.
The peer checks the disabled event on Windows, clears the group and
returns `cleared`. Only this stdio exchange adds line endings.

Sources reviewed 31 December 2026 were Aven `ea7379df`
[General settings](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift#L380),
[SettingsToggle](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift#L719),
[Startup behavior](../../docs/UI_BEHAVIOR.md#L2885) and
[Eidos #43 switch handling](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/crates/eidos/src/lib.rs#L988-L1034).
These checks are headless. Native appearance, spoken output and live
persistence remain outside their scope.
