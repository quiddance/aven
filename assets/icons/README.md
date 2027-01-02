# Aven interface icons

Aven's browser controls share **Phosphor** and original Aven artwork across
macOS, Windows and Linux. The Phosphor artwork comes from `@phosphor-icons/react` **2.1.10**, under the
[MIT license](LICENSE). Source: <https://github.com/phosphor-icons/react>.
The package was already used by the Aven website. Artwork and license were
reviewed on 24 November 2026; no Apple SF Symbols were exported.

`catalog.json` maps 191 Aven symbol identifiers to 165 Phosphor families and three original Aven drawings.
Identifiers are compatibility keys, including the names already saved in Spaces;
they do not identify Apple artwork. The `windows` table also preserves existing
WinUI glyph setters. `sidebar.right` mirrors the licensed sidebar paths so its
meaning follows the dock. Emoji, website favicons, file thumbnails, the Aven logo
and operating-system controls are outside this set.

## Sources and generated formats

- `svg/` contains 495 Phosphor source SVGs in regular, bold and fill weights,
  serialized from the official package's path definitions, and three fill-only
  Aven SVGs. `sources.json` records SHA-256
  identities. All drawings have a 256-unit square canvas and nonzero fill.
- `AvenIcons.ttf` is a derived, subsetted TrueType font named **Aven Interface
  Icons**. It contains the shared artwork, including compatibility character codes
  for Windows. It contains no Segoe or SF Symbols outlines.
- `platforms/desktop/icons/aven_font_icons.h` maps the catalog's names to regular
  and bold font glyphs. Filled aliases retain their filled artwork in both cases.
- `platforms/macos/Sources/AvenKit/Resources/AvenIcons.json` contains the same
  vector commands for SwiftUI and AppKit. The adjacent license ships in AvenKit's
  resource bundle.
- `platforms/desktop/icons/aven_vector_icons.h` contains static Chromium vector
  icons; `aven_icons.h` supplies portable paths for the Linux CEF prototype.
  Each desktop package must ship `AvenIcons-LICENSE.txt` beside its runtime.

## Page connection icons

On 21 December 2026 Nick chose option A in the Aven Page Actions icon study
(`connections.png` and `connections-light.png`). The old checked shield and
open lock were also used for VPN. [Secure](svg/ConnectionSecure-fill.svg)
and [insecure](svg/ConnectionInsecure-fill.svg) are original Aven drawings
of a closed padlock with a keyhole and a diagonally slashed padlock.
They follow the repository’s [artwork terms](../../README.md#license-and-source-materials).
The Phosphor license in this directory applies to the Phosphor artwork.

The study reviewed [Tabler Lock](https://tabler.io/icons/icon/lock),
[Tabler Lock Off](https://tabler.io/icons/icon/lock-off) and
[Lucide Lock Keyhole Open](https://lucide.dev/icons/lock-keyhole-open)
as examples of lock metaphors. The selected paths were drawn independently
on a 24-unit grid and converted to 256-unit filled outlines with nonzero
winding. No third-party paths were imported for these two icons.
The catalog’s `originals` table lists their available weights. The generator
appends them after the upstream families to preserve existing glyph codes.
Page Actions on macOS uses the two new keys. VPN keeps its checked shield.

## Aven Armour

On 2 January 2027 the maintainer approved Ribbon B.03 for Aven Armour
(QUI-900). The [cobalt master](../aven-icon/armour.svg) adapts the
first-party [blue Fold](https://www.figma.com/design/3z7OVdsJLBXCqqCyCvLYuq?node-id=3-58)
from the Aven press kit and Aven Web `2517bb2a` (`press-aven-fold-blue-344d2ba33a1e.svg`).
The shield and legs share one gradient. Only the upper fold casts a shadow.
The [press sheet](https://www.figma.com/design/3z7OVdsJLBXCqqCyCvLYuq?node-id=103-2)
contains the cobalt, ink and white versions. Aven's [artwork terms](../../README.md#license-and-source-materials)
apply to these drawings.

The [interface SVG](svg/ProtectionArmour-fill.svg) uses the first path of
the master at quarter scale, without the shadow. Use `aven.armour` in both
weights. Keep `shield.lefthalf.filled`, `lock.shield` and warning symbols
independent of Armour. The [setup raster](../aven-icon/onboarding-provenance.json)
uses a transparent 1024 px square export of the cobalt master.

## Regeneration

Normal app builds use checked-in assets and need no icon tooling or network.
After updating reviewed source SVGs or mappings, run:

```sh
python3 -m venv .local/icon-tools
.local/icon-tools/bin/pip install fonttools==4.60.1
.local/icon-tools/bin/python tools/build_icons.py
.local/icon-tools/bin/python tools/build_icons.py --check
.local/icon-tools/bin/python -m unittest discover -s tools/tests -p test_icons.py
```

The generator validates the selected SVG subset and produces deterministic
paths, font and attribution. Keep source names, mappings and license in review.
Do not export system symbols or add unreviewed third-party artwork. Native
rendering tests also live in `AvenIconTests.swift` and
`platforms/windows/Tests/shared_icons.cpp`.

## Space presets and import aliases

The catalog also owns 84 named Space presets and reviewed semantic aliases for imported Arc icon names and Zen selectable resource names. Emoji are preserved separately. The generator emits `core/Sources/AvenCore/SpaceIconPresets.swift` and `platforms/desktop/icons/space_icons.h`, consumed by the Mac, Windows and Linux editors. Named identifiers stay stable across platforms. Added drawings use the same MIT-licensed 2.1.10 package; source hashes remain in `sources.json`. Mapping provenance and Dia’s missing-export-metadata limit are in `docs/BROWSER_IMPORT.md`.
