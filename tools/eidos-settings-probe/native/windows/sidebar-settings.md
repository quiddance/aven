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

That build was compile-only. Windows guest access paused during QUI-642.

## Guest verification · 1 January 2027 UTC

The Mac host linked the Windows ARM64 console probe from the following
inputs. It checked the pinned archive and backend before and after linking.

| Input | Revision or SHA-256 |
| --- | --- |
| Aven host and factory | `9d481cfe2d44bccd042f53c11779218b609beb7a` |
| Eidos #58 | `b27be02597a8a21a4121d8069963acea2cf392b8` |
| Archive | `1b41a1e542e0104c8e88bda17a45f7da5b2ca5c47a29df4b18436373324489e5` |
| SidebarSettingsHost.exe | `a6d27d78054f3084c27ebc7630a091125d645a7181ce68a080940f9a4ca7c9a4` |

Before each launch the driver held the guest test mutex and confirmed
that FindCapture and the other probes were absent. The original QUI-642
slot remained untouched. Both hidden runs verified 53 app-local runtime
files, the icon font, its license and the executable. Both passed all five
steps and the final clear above, emitted the expected success line on
stderr after dispatcher shutdown, left stdout empty and exited with
status 0. The driver confirmed process exit before retiring each guest
copy and removed the host transfer after both runs.

These checks cover native control state, automation names, deferred
events and retirement in the synthetic fixture. They leave keyboard
focus, popup interaction, Narrator, visual parity and live preference
changes unverified.
