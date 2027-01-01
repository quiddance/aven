# Application icon presets · QUI-768

[DesktopIconPresets](../../core/Sources/AvenCoreDesktopBridge/DesktopIconPresets.swift)
is an inactive Settings owner. It proposes changes only. No path, artwork,
custom design, account or workspace identifier crosses this boundary.
Applying an icon to windows or the Dock, changing a preference, reporting
errors and rolling back a partial change remain native responsibilities.

## Admission and delivery

Use one owner per Settings window. Require an admitted, current App Icon
or Dock Icon pane. Mac supplies the original store identity, navigation
scope, current preferences and a revision that changes with the source.
Windows uses the live regular workspace and its access revision. Missing
access, unsupported hosts, malformed preferences, and saved designs
(including inactive ones) require the native route. Keep Customize and
the saved-design editor on that route. Mac must have the four approved
preset previews or their native artwork fallback before opting in.

The v1 JSON frame carries the Settings window UUID, session UUID, positive
delivery revision, style (`mac` or `windows`), `enabled`, `choices`,
`canApply`, and optional `current` and `preview`. Choices are ordered
`{preset, artwork}` pairs from AvenCore's four presets. On Windows a
missing ICO removes the choice. Missing preview artwork leaves the
choice available. A failed read omits both preset values and disables
editing. A readable saved choice can still identify a missing ICO.
Read-only frames retain the summary.

Responses start with `1|WINDOW|SESSION|REVISION|`. The first matching
response consumes that frame, even for an invalid suffix.

- `select|PRESET` uses the exact lowercase preset key. Mac immediately
  proposes Apply with the expected and requested values. Windows holds
  the preview in memory. Publish a fresh frame to show it.
- Windows `reset|1` previews Ivory when available. Windows `apply|1`
  proposes the currently displayed preview if its ICO is available.
  Applying the current choice again is valid.
- Call `retire()` on dismissal or Escape. Leaving the section, losing
  access, or changing the source or available choices discards the preview.
  After an Apply proposal read the authoritative result again.

## Basis and checks

Reviewed Aven `c5f8a3cd` on 2 January 2027 UTC, including
[AppIconPreset](../../core/Sources/AvenCore/AppIconDesign.swift),
[BrowserPreferences](../../core/Sources/AvenCore/Preferences.swift),
[Mac IconSettings](../../platforms/macos/Sources/AvenUI/IconSettings.swift),
[Windows ApplicationIconSettings](../../platforms/windows/WinUI/ApplicationIconSettings.h)
and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopIconPresetsTests.swift)
use synthetic preferences and disposable workspaces to check ordering,
single-use actions, revocation, missing choices, unreadable state and native
fallback. They do not exercise actual icon assets, OS effects or persistence.
