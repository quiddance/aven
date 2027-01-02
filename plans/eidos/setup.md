# Getting Started blocking choices · QUI-877

The [setup view](../../platforms/desktop/settings-view/src/setup.rs) is an
inactive preview of the blocking choices. It uses the same
[preference group and switch](../../platforms/desktop/settings-view/src/preferences.rs)
as [Privacy](../../platforms/desktop/settings-view/src/protection.rs).
Mount it with a fresh setup session and its own draft owner. It has no
Settings pane, diagnostic control or effect handler. The host supplies both
values independently. Changing one sends only its proposed new value.
The owner must validate the session and revision before updating the draft.

The [setup owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupBlocking.swift)
checks the current opening, target profiles, step, capability and draft
before accepting a proposed change. It shares the single-use delivery
logic with Settings. The [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProtectionPresentationTests.swift)
exercise revocation and disabled controls.

The version 1 object carries window and session UUIDs, a positive revision,
style (`mac` or `windows`), and Boolean `ads`, `trackers` and `enabled`.
The group accepts at most 4,096 bytes. A change emits
`1|WINDOW|SESSION|REVISION|setupAds|0` or the equivalent with
`setupTrackers` and the requested 0 or 1. Both switches wait for a fresh
frame after a change. A missing, stale, malformed or foreign frame withdraws
the controls. Drop the group on exit.

- Mac shows **Built-in protection**, the two illustrated choices and their
  short explanations. **About blocking** expands locally to explain filter
  lists, site exceptions and when choices save. It retains expansion across
  draft refreshes, without sending an intent. The native choice region
  always allows both switches, so a disabled Mac frame is invalid.
- Windows shows **Choose what to block**, the explanation about profiles and
  site exceptions and the diagnostic preferences notice. A build without
  blocking shows the supplied values disabled with the availability notice.

The preview excludes the surrounding wizard, artwork panel, navigation,
imports, saving, telemetry and live blocking changes. It uses stock controls
without custom motion or focus requests. Eidos `20a9906b` has no switch
accessibility hint setter. Mac details remain separate text.

The owner supplies the measured choice row width as a reactive signal,
including row padding and excluding the surrounding margins and card
border. Windows uses one grid column below 420 units and places the switch
8 units below its label, aligned left. At 420 units and above the same switch
moves to the right of the label. Resizing leaves the draft and current grant
intact. Themed card brushes, native focus, screen reader output and visual
parity remain unverified.

Review on 2 January 2027 UTC used Aven `c5e7bf46` for
[Mac setup](../../platforms/macos/Sources/AvenUI/BrowserMigrationSetup.swift),
[Mac colors](../../platforms/macos/Sources/AvenUI/OnboardingStyle.swift),
[Windows setup](../../platforms/windows/WinUI/Onboarding.h),
[Windows rows](../../platforms/windows/WinUI/SettingsStyle.h) and
[Aven Interface Icons](../../platforms/desktop/icons/aven_font_icons.h).
[Headless tests](../../platforms/desktop/settings-view/tests/support/setup.rs)
cover switch values, availability, retirement and disclosure. The Windows
layout test keeps the window at 740 units while the row resizes through
400, 419, 420 and 421 units, then returns to 419.
The [paired exchange](../../platforms/desktop/settings-view/examples/search_exchange.rs)
requests each change in turn and checks the owner's refreshed values.
