# Hidden Windows sidebar and address settings · QUI-646

[SidebarSettingsHost.cpp](SidebarSettingsHost.cpp) pairs the
[synthetic factory](../SidebarSettingsProbe.h) with the
[shared General group](../../../../platforms/desktop/settings-view/src/sidebar.rs).
It uses the [existing hidden host](../../../eidos-find-probe/native/WinFixture.h)
and fixed synthetic window and session identities. It has no browser,
workspace or preference writer.

The 480 × 300 root must start blank. Each ASCII step is a separate revision.
The host checks the heading, ordered visible labels, automation names,
enabled state, checked value and closed menu with Left and Right in order.

| Step | Heading | Position | Show full URL | Expected change suffix |
| --- | --- | --- | --- | --- |
| 1 | Sidebar and address bar | Left | Off | `1\|position\|right` |
| 2 | None | Absent | Absent | None |
| 3 | Address bar | Absent | Off | `3\|fullURL\|1` |
| 4 | Sidebar | Right | Absent | `4\|position\|left` |
| 5 | Sidebar and address bar | Left | On | None |
| Empty bytes | None | Absent | Absent | None |

The host changes the native ComboBox selection or toggles the native
automation peer. Each edit must deliver one deferred event with the exact
version, window, session and suffix. Consumed controls must disable.
Further changes to consumed and detached controls must produce no events.
The probe checks the empty tree again after the final dispatcher turn.

## Build evidence · 31 December 2026 UTC

The Mac [cross-build](README.md#cross-build) used the Windows ARM64
console target and a fixed `.local/sidebar-win` slot. The source follows
[Startup](StartupHost.cpp) and [Switcher](SwitcherHost.cpp) at Aven
`54ea4de7`. The header came from the separate factory checkout.
The builder checked its digest and the archive before and after linking.

| Input | Revision or SHA-256 |
| --- | --- |
| Host | `e4aac2ff17f11e6b30b0944e84320d6ac14eb027` |
| Factory | `fac4e90f0fdfd2b713633f902edc50a7b2cbe99f` |
| Eidos #53 | `677b43421431fb3484bc84537938eb72dab2ed70` |
| Header | `20a8e8dd494372186ee18d8cd05363cb89b1ddb64f5f79cff9b9bbd81f8e2e7e` |
| Archive | `dc909734741c605e3190b2194f86e85815dd27f128834d6f669d2adaf0725c5a` |
| SidebarSettingsHost.exe | `fa252873d8d3e3b0c587101c5599533bf6326332fe5d7996b5323470415fff65` |

**Build only.** Windows guest access paused during QUI-642. No native
actions, accessibility behavior, focus or teardown have been verified.
