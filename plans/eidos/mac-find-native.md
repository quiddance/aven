# Native Mac Find controls · QUI-627

**The ordinary AppKit controls can match SwiftUI here.** The six shadowed
SwiftUI controls matched the corresponding [QUI-616 main](mac-find-composition.md)
panels byte for byte. Substituting a template NSImageView with
`NSColor(Color.primary.opacity(0.8))` or an NSTextField with the measured
SwiftUI attributes preserved all 12 panel images, with and without shadow.

## Field isolation

The plain native control used AppKit's 13-point system font and label
color. In every final field variant the active editor received the
original selected text attributes. Changing only the font to SwiftUI's
observed font did not affect any pixels. Changing only the field's ink
to SwiftUI's observed control text color eliminated every unfocused
difference. Matching and selected states already agreed.

| Unfocused panel | System font and label | SwiftUI font only | SwiftUI ink only | Both |
| --- | ---: | ---: | ---: | ---: |
| Light, shadow | 135 | 135 | 0 | 0 |
| Light, flat | 115 | 115 | 0 | 0 |
| Dark, shadow | 72 | 72 | 0 | 0 |
| Dark, flat | 69 | 69 | 0 | 0 |

These differences stayed within the field, with maximum channel delta
2 of 255. With shadow the label-color variant reproduced every pixel of
the six QUI-616 D panels outside the magnifier. The initial run using
unmatched selection attributes also differed at 342 light and 407 dark
selected pixels, with maxima 53 and 24. That run is excluded from the
matrix. Selection styling matters independently of unfocused text.

## Magnifier isolation and next test

Both the SwiftUI tint and dynamic AppKit label color with alpha multiplied
by 0.8 under the supplied drawing appearance resolved to black in light
mode and white in dark, each at alpha 0.677647. Both matched all originals.
Eager label tint resolution outside that appearance stayed black in dark
mode, changing 78 pixels per dark panel with maximum channel delta 151
with shadow and 152 without. This failed control differs from the much
smaller QUI-616 residuals. Keep dynamic tint and test the overlay's layer
ordering versus placing the image directly in the row. Test control text
color independently on the full field matrix, keeping selection inheritance.

## Scope and reproduction

31 December 2026. [NativeFind.swift](../../tools/eidos-find-probe/visual/macos/NativeFind.swift)
isolates the [PageFindBar](../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
template, plain field, count, panel and shadow at Aven `509689c3`.
Static 24-point trailing glyph slots replace interactive buttons. The
sample uses one 276 × 40 panel at 1×, the existing multilingual query,
1 of 2, a caret at zero, full selection and then resignation. Require a
single editable control at (35, 12, 89, 16), identical active editor
bounds, zero text container origin and two points of fragment padding.
No positional adjustments. Validate key window, focus, UTF-16 selection,
unmarked text and geometry before and after the existing
[Frame.capture](../../tools/eidos-find-probe/visual/macos/Frames.swift)
at 120 ms or later.

Build on macOS with Swift 5, arm64-apple-macosx14.0 and `-Onone`.
Compile NativeFind.swift, Frames.swift and AvenUI/AvenIcon.swift with
the verified main Swift module maps and AvenKit catalog and resource
accessor objects used by the [Mac collector](../../tools/eidos-find-probe/visual/macos/README.md).
Only the Aven icon JSON and license accompany the signed executable
under Aven_AvenKit.bundle/Resources. No Eidos or browser executable.
Run `NativeFind --guest-native-find a` then `b` with separate temporary
homes on the hidden, muted, clipboard-isolated Tart guest. Compare each
raw file against its repeat, then against the same theme, shadow and
state in the original variant, counting unequal four-byte sRGB pixels.
The output is diagnostic only. It does not replace the strict plans,
qualify other panel sizes or establish live editing or IME parity.

## Receipts

macOS 26.6.2. All 96 final panels repeated exactly. Host outputs,
transfers and guest workspaces retired. Guest stopped. Free space in KiB
before and after the investigation on the shared host was 9,416,268 and
11,987,904. Final guest readings were 12,954,392 and 12,935,636.

| Artifact | SHA-256 |
| --- | --- |
| Initial selection diagnostic | `87eb625d5ac7d2d4c92ae25c7d150cdc6414bd03155733a95afebe0a9a3af7e9` |
| Matched attributes before dynamic tint | `0108d65932e2f0b5fc44e6f5ef2ebafd21acecd7d933961aafa312fc583504c3` |
| Final signed diagnostic | `1c56074bbfe0babd0e6c5d307bc298ef89a2cf9e78e10bb705acdfbfcd3b0287` |
| AvenIcons.json | `da4741824494ed58c8d2bf88a9f406321cc3f2730f040ab234940950157b303a` |
| Final guest transfer of both sets | `37a3a1d470f5f0f80dc1992b569406d2eddb8d973caf8f8d62297ba20eca8898` |
