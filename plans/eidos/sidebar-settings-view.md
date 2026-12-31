# General sidebar and address settings · QUI-644

Mount [SidebarSettings](../../platforms/desktop/settings-view/src/sidebar.rs)
once with the independently known window and session UUIDs. Pass a fresh
positive revision and the matching v1 frame to `apply`. The owner decides
which controls exist. Omit unavailable keys. Explicit null, no controls,
an unknown position, a wrong scope or revision, and malformed data revoke
the group. Clear with a new revision and no bytes.

| Present keys | Level-two heading | Controls in order |
| --- | --- | --- |
| position, fullURL | Sidebar and address bar | Sidebar position, Show full URL in the address bar |
| position | Sidebar | Sidebar position |
| fullURL | Address bar | Show full URL in the address bar |

The menu maps Left and Right to `left` and `right`. The switch takes a
boolean. The first emitted change consumes both controls. Append
`position|left`, `position|right`, `fullURL|0` or `fullURL|1` to
`1|WINDOW|SESSION|revision|`. Revalidate with the owner and replace the
frame after acceptance or rejection. A current heading can be revealed
once without consuming the edit or requesting focus. A pending menu
change blocks reveal even before its observer runs.

## Evidence and limits

Reviewed Aven b63ed372 on 1 January 2027. AvenUI SettingsWindow.swift
and WinUI SettingsWindow.h supply the titles, menu order and supported
control combinations. When neither is supported the inactive group omits
even the heading. The shared preference binding reuses the Tab switcher
choice and Startup switch behavior with Eidos #51
`48b8fda22c4e113a6c24d08e711a4e8a2d8cb0c2`.
[Headless tests](../../platforms/desktop/settings-view/tests/sidebar.rs)
cover partial groups, scoped changes, stale input, malformed frames and
one-shot heading requests. Native rendering, localization, persistence
and live routing remain outside this slice.
