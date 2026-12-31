# QUI-649 · Toolbar on the AppKit desktop root

On 1 January 2027 the [desktop guest probe](DesktopHost.swift) at Aven
`c5877dee` used Eidos #53 `677b43421431fb3484bc84537938eb72dab2ed70`
with the [synthetic desktop factory](DesktopProbe.h). Build DesktopHost
on the Mac for arm64 against the matching EidosHost module, eidos_ui.h,
DesktopProbe.h and the settings probe archive. Sign and verify on the host.
Run only in the isolated Mac guest with immutable copies of the fixture
files from desktop-view and toolbar-view under tests/fixtures.

```sh
./DesktopHost window-v1.jsonl window-events-v1.jsonl
./DesktopHost window-v1.jsonl window-events-v1.jsonl --guest-toolbar toolbar-v1.jsonl
```

The second command uses aven_desktop_toolbar_probe_create on each root.
Insert the first two toolbar frames into the corresponding desktop content,
changing only toolbar window identities. Both frames retain page lifetime
one and include navigation. Require the six original desktop events and
one additional scoped toolbar envelope per revision. Address edit wins
over Back on the first revision. Back wins over address edit on the second.
Verify retained controls, updated Find count and original queued scopes.
The null third frame removes controls and disconnects old buttons.
The peer still dispatches independently after the first root closes.

Both modes passed twice in alternating order on macOS 26.6.2, using separate
temporary homes, no graphics, clipboard or audio. The probe created no
windows. It checks native control identity and direct action dispatch.
Physical input, layout parity, browser navigation and OS routing remain
outside this exercise. The shared PASS line is unchanged. The guest copy
was retired and the owned guest stopped.

| Artifact | SHA-256 |
| --- | --- |
| window-v1.jsonl | `8de549b295fe2bdad480552d76805b9f8f4108c3fe6e6e8ba523ee0e0024d228` |
| window-events-v1.jsonl | `47c4bdadcd6014100a02f4662a97b0b7f2f7807770343cceb52f194bb4f35e56` |
| toolbar-v1.jsonl | `dcea871a2284e3f2bc89f0d3a0c33f847100e5e46f2f83d1bc7d264397d0ccbd` |
| DesktopProbe.h | `a7ef4be3bb575affef2752c442a26aa7c1af91e8ef1baba9d96b8ebd6f1b200d` |
| libaven_settings_probe.a | `c4acbd84b19ffd0d98a95452a7964039aee68043b0c5c28abfe982834e3b4617` |
| Signed DesktopHost | `e227e4a5520674a363a0dd8716088ef9977d7e5d8629395f7456caff75acb3c7` |

## Recheck with the page replacement guard

At Aven `3cd14fedaba12afa9ad9810e4038eae2cda35345`, the same AppKit
source, Eidos #53 and three unchanged fixtures passed again on macOS
26.6.2. Both modes ran twice in alternating order with fresh homes in
a separate hidden guest session with audio and clipboard disabled.
The guest copy was retired and the owned guest stopped. These fixtures
retain page lifetime one. They verify the existing refresh and clear
journeys with the new guard linked. Page replacement itself is covered
separately by the desktop-view host tests.

| Artifact | SHA-256 |
| --- | --- |
| libaven_settings_probe.a | `9e573cd8af46a088dab6985000aee746d542499a5e7c14731701c9e1afe13647` |
| Signed DesktopHost | `33eaf435820c8a8b881d960a8532e77e8eb9962c13fd8a6971487df35fd3248a` |
