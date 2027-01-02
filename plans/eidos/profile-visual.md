# Profiles header comparison · QUI-764

On 1 January 2027 the [Mac](../../tools/eidos-settings-probe/visual/macos/README.md)
and [Windows](../../tools/eidos-settings-probe/visual/windows/README.md)
collectors exercised the closed [shared picker](profile-picker.md). Both
use the same [synthetic input](../../tools/eidos-settings-probe/src/profile_capture.rs)
and the regular Eidos control. Only use disposable guests. Keep raw pixels
and delta images private. Never use a profile, capture the desktop, or
accept a partial run.

The reference was Aven main dbcc41058644399a277b1ed6dd0a672e1af7a5a9.
The profile controls and assets did not change through 430a5862. The Mac
reference remains pinned to its original SwiftPM build. Later main changes
to Folio and the Dock icon have not been tested by these captures.
The candidate used Eidos b27be02597a8a21a4121d8069963acea2cf392b8.

## Results

Each side ran twice in each guest. The eight frames per side cover light
and dark, 560 and 460 units of content width, Work with two Spaces and
Personal with none. Each repeat was byte-identical to its first run.
All sixteen cross-build pairs differed on both passes. No masks, rescaling,
new baselines or tolerances were applied.

| Host | Candidate revision | Exact pairs | Visible differences |
| --- | --- | ---: | --- |
| Mac | 159369fffacfa8cad47ed66bf790af71f983444a | 0/8 | Missing grouped background and profile artwork, larger controls, different placement and caption |
| Windows | 02d7f16c1fffce2b894e9452676fd0db045fd9a6 | 0/8 | Missing artwork, stretched selector, reduced count spacing and label stays beside narrow picker |

Both names and counts were visible and correct. Windows used the full common
section margins after the initial edge overdraw exceeded the test viewport.
Those failed attempts were discarded. Verify the entire frame, including
the margins, and both repeats with [paired comparison](desktop-snapshots.md).
Earlier isolated interaction passes do not clear the visual gate. QUI-766
tracks layout follow-up. The framework team was consulted on optional choice
artwork and compact sizing.

## Capture identities

- Mac reference executable `4fcf79d3522f8b97e8bde470d7ff12cc1e628b7b5da97f1c21006919d1976f55`
- Mac mounted executable `91ede02146cba64d6165a3d1598acbb5ec64c02966e1085cf35d3175b58281b9`
- Mac first reference manifest `82f911bc5453b5199f7d72703e97940d73faff4b0a4169fd0f6445907004df60`
- Windows dual-role executable `d141a500699fa21fc846a7f89cd8ec80730a6c1ca68b06f533a1f053c9c466c2`
- Windows reference stream `589fabc8b922aa44cfdf43328587815d3b2a409fc77d7e7bfbb2cde7142e4d2b`
- Windows candidate stream `7ce72d4816e7e7c2f568a6dd1b288eb77e8d4da4c6e9398791388dbe084acd20`

These captures exclude open menus, input routing, focus transitions,
assistive technology, animation and full-window placement. Those checks
remain necessary before switching users.

## Layout follow-up · QUI-766

On 1 January 2027 UTC, both guests repeated the same eight cases at
`d5f8a13cf34a3d393cff2011edbf1450c0828298` against main
`430a586276f1b90307ed8b6689ffbeac2e9a637b`. Both new references matched
the original frame bytes. All repeat pairs matched within each build.
**None of the eight candidate frames on either platform matched main.**

- Windows changed pixels fell from 104,493 to 3,048 across the eight
  frames. The narrow layout moves the caption above the controls. Every
  remaining difference is confined to the selected artwork and text.
- Mac now shows the group and insets. The missing artwork, larger native
  controls, taller group and fill differences remain visible. Changed
  pixels increased from 250,158 to 269,072. Of those, 155,044 differ by
  only one channel level at most. The sum of absolute channel differences
  fell from 15,201,060 to 12,011,598. No difference is exempted.

The [layout notes](profile-picker.md#responsive-header--qui-766) describe
which native rules were retained. These results do not authorize routing.

- Mac reference manifest `3af850c13361fff222bf1751208e54759ffe7c131e529b7277fe9a689831ef98`
- Mac candidate manifest `e273851d3b1b0c04136ddf4b8d3dd46e919104ef316ff45aa837ec574920392f`
- Windows reference manifest `da0d1cf2af4a6690a77890f4da62537401951f667a065aa8064e197fab7d51ce`
- Windows candidate manifest `d26287161f9ac9ae3116f0a8c49f6b6283410ddfa365d3cbb93007eefe9cae93`
