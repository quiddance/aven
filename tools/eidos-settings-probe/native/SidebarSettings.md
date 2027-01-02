# QUI-646 · AppKit sidebar and address controls

[SidebarSettingsHost.swift](SidebarSettingsHost.swift) checks the inactive
[synthetic factory](SidebarSettingsProbe.h) in a 480 × 300 AppKit window.
Reviewed 1 January 2027 against Aven `54ea4de7`, including AvenUI
SettingsWindow.swift and settings-view/src/sidebar.rs. The live Mac pane
offers both controls. Partial groups exercise the independent capabilities
used by Windows.

| ASCII step | Heading | Position | Show full URL | Expected suffix |
| --- | --- | --- | --- | --- |
| 1 | Sidebar and address bar | Left | Off | `position\|right` |
| 2 | Absent | Absent | Absent | None |
| 3 | Address bar | Absent | Off | `fullURL\|1` |
| 4 | Sidebar | Right | Absent | `position\|left` |
| 5 | Sidebar and address bar | Left | On | None |

Start empty. Verify visible labels, heading roles on macOS 26, accessible
control names, menu options, values and availability. Send the native menu
item or switch action to its original target. Require one exact
`1|WINDOW|SESSION|STEP|` event with the listed suffix, then disabled controls.
Retry competing and retained actions across replacements, empty teardown
and host close. No preferences are read or written.

Build on the Mac for arm64 with Eidos #53
`677b43421431fb3484bc84537938eb72dab2ed70`. Compile the matching Apple
backend including NativeScrollViewport.swift, excluding main.swift.
Import SidebarSettingsProbe.h against that SDK's eidos_ui.h and link
EidosHost, the synthetic Rust archive, AppKit and CoreText. Ad hoc sign
and verify the executable. Run only with `--guest-sidebar` in a disposable
VirtualMac with a dedicated key window. This checks direct target dispatch.
Physical input, VoiceOver, persistence and live browser routing remain
unverified.

## Evidence · 1 January 2027

Two launches passed on macOS 26.6.2 with separate temporary homes in
one hidden aven-test session, graphics, clipboard and audio disabled.
Guest copy and transfer retired, guest stopped. SHA-256 receipts follow.

| Input or artifact | Digest |
| --- | --- |
| SidebarSettingsProbe.h | `20a8e8dd494372186ee18d8cd05363cb89b1ddb64f5f79cff9b9bbd81f8e2e7e` |
| libaven_settings_probe.a | `2e85faee27daa868afc669aa9e8ecb4e28dde46ef317104cc8b7cebb17dfc697` |
| Signed SidebarSettingsHost | `fc066adc036ffdb83e66e7768db0807cffad880153adbd07447c2aa8a6224fbf` |

## Repeat on the current desktop SDK · 1 January 2027

Both launches also passed on Aven `9d481cfe` with Eidos
`b27be02597a8a21a4121d8069963acea2cf392b8`. The Mac-built ARM64
archive was `528f54a636098ae48e547fbcc1462e02a3304f81f777cebda49d3b08da8aaa1f`
and the signed executable was
`5cf29801f870c2f800ce88f383fce1d8794a2354e28a2736cb9cbed2bdfeb0a1`
(SHA-256). The isolated guest used separate homes and reported both
passes and copy removal before shutdown. The matching
[Windows runs](windows/sidebar-settings.md) exercised the same five
steps. Neither host changed browser preferences.
