# Native Find presentation experiment · QUI-546

This is an isolated consumer of [Eidos #13](https://github.com/quiddance/eidos/pull/13)
at `c4344fbdeff5697b25dbb7041574ff8ac2db67b7`. The native program calls
`aven_find_presented_create`. Both factories use the same Rust editor,
signals, snapshot handling and intents. The [protocol](../README.md) accepts
an optional UTF-8 `spoken_count` alongside `count`. Omitting it clears the
custom label on the presented row. The host supplies localized text.

## Reproduce in disposable guests

Build the [Rust archives](../README.md) and [native hosts](../native/README.md)
on macOS with the same checkout, ABI headers and toolchains. Build and run
the original consumers first. Never launch these fixtures on the desktop.
Stage [AvenIcons.ttf](../../../assets/icons/AvenIcons.ttf) and its
[license](../../../assets/icons/LICENSE) next to each test executable,
keeping the base filenames. Use only the package-local copy on Windows and
process-scoped registration on macOS. Check signatures on Mac and verify
input and executable digests after transfer. Remove the disposable copies
only after each process exits.

For [AppKit](FindPresentation.swift), from the Aven root, run

```sh
out="$PWD/.local/mac-native"
lib="$PWD/.local/find-target/aarch64-apple-darwin/debug/libaven_find_probe.a"
xcrun swiftc -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$out" \
  tools/eidos-find-probe/presentation/FindPresentation.swift \
  "$out/libEidosHost.a" "$lib" -framework AppKit -o "$out/FindPresentation"
```

Run `./FindPresentation --guest-presentation` only in the hidden guest's
Aqua session. It opens and activates its own test window. Check each
`exposedLabel` independently of the control assertions. An absent or
different label blocks accessibility sign-off even if the process exits 0.

For [WinUI](FindPresentation.cpp), use the native host Python build example
with `tools/eidos-find-probe/presentation/FindPresentation.cpp` as the source
and `FindPresentation.exe` as the output. Keep the SDK, backend and library
unchanged. Stage the same app-local runtime. Run the executable with no
console or visible window. The fixture uses native properties, automation
peers and DirectWrite. It sends no keyboard or pointer input. Require exit
0 and the success line from each guest.

## Initial observations with Eidos #6 at `a8287b78`

On 31 December 2026 the references were Aven `260db9e6` on
[Mac](../../../platforms/macos/Sources/AvenUI/PageFindBar.swift) and
[Windows](../../../platforms/windows/WinUI/PageFindBar.h). The three
buttons use the [licensed Aven catalog](../../../assets/icons/README.md)
and its regular glyph aliases. The original attempt on both ARM64 guests
failed the button checks. The Mac guest reported 32-point squares despite
explicit width and height. Eidos applies a default minimum to content
buttons. Explicit 24-unit minima restored both native sizes. A Rust layout
test checks the three frames.

- The AppKit guest resolved the staged font and all three intended glyphs.
  The plain 13-point editor retained focus, Unicode selection and caret
  position across count-only changes. The 12-point medium digits had equal
  widths. The spoken label on the control changed independently of visible
  text. The exposed text cell had no label
  in four traversals. This was referred to Eidos. VoiceOver was not tested.
- The hidden Windows guest verified plain editor padding, font and frame,
  result text and automation names, quiet snapshots and button dimensions.
  DirectWrite found three distinct glyphs in the supplied file. XAML had
  the expected family, glyph strings and sizes. Actual pixel rendering and
  font fallback still need a visible, isolated comparison.

## Accessibility and compact counts · QUI-547

With Aven base `3ce77ed9` and Eidos #7 at `524012f7` on 31 December 2026,
the same two native presentation checks passed. Neither original fixture
changed. The [Rust view](../src/presentation.rs) adds the magnifier from
the [Aven catalog](../../../assets/icons/catalog.json) as decorative text.
On Windows it requests character ellipsis and secondary placeholder colors.

Build [the additional AppKit check](FindAccessibility.swift) with the same
command above, replacing both occurrences of `FindPresentation` with
`FindAccessibility`. Run `./FindAccessibility --guest-accessibility` in the
same isolated Aqua setup. Require exit 0 and the success line. In the guest,
four labels matched on the exposed cell, including a spoken-only update.
Clearing the override restored the initial label and preserved editor focus.
The visible glyph matched the regular Aven magnifier. Neither it nor its
cell appeared in the exposed tree. The control rejected keyboard focus.

A separate temporary WinUI diagnostic verified the following in a hidden
ARM64 guest. To repeat it, inspect the mounted controls after applying a
snapshot with a nonempty query, count `123456789 of 987654321` and spoken
name `Match 123456789 of 987654321`. Resize, measure, arrange and update
the native layout at each width.

| Row width (DIP) | Count width (DIP) | Native observations |
| --- | --- | --- |
| 240 | 40 | One line, character ellipsis, trimmed, full automation name |
| 360 | 96 | One line, character ellipsis, trimmed, full automation name |

The 14-DIP magnifier used UI Automation's raw view and was outside Tab
navigation. All three editor placeholder brushes resolved to the system's
secondary text resource. This does not prove equality to the
[browser palette](../../../platforms/windows/WinUI/SidebarStyle.h#L282-L291).
Eidos was asked about supplying the application's exact color.

The full range of widths, contrast switching, panel background and shadow,
button feedback, shortcut hints, transitions, physical input, assistive
technologies and the Chromium journey remain unqualified. No shipping pin
or browser implementation changed.

## Explicit Windows placeholder colors · QUI-547

Aven `34664f2a` supplies the foreground in
[BrowserBackground.h](../../../platforms/windows/WinUI/BrowserBackground.h#L308-L311).
[SidebarStyle.h](../../../platforms/windows/WinUI/SidebarStyle.h#L282-L291)
applies 72% opacity for secondary text in standard contrast.
[PageFindBar.h](../../../platforms/windows/WinUI/PageFindBar.h#L62-L65)
uses that brush for the normal, pointer-over and focused placeholder.
With Eidos #8, the presented row requests the same explicit colors.
The field still uses an opaque primary color for typed text.

| Standard appearance | Text RGBA | Placeholder RGBA |
| --- | --- | --- |
| Light | `1A202BFF` | `1A202BB8` |
| Dark | `F5F7FAFF` | `F5F7FAB8` |

On 31 December 2026 the original hidden WinUI presentation check passed.
A temporary diagnostic changed only the test root's requested appearance
from light to dark and back. It checked the actual theme, the same editor
and the same three resource brushes after each change. All nine RGBA
comparisons matched the table and the typed text stayed opaque.
The AppKit presentation and accessibility checks passed unchanged.
These checks did not exercise actual pointer movement, live Windows focus,
system contrast transitions or pixel rendering.

## Mounted WinUI width boundary · QUI-547

Run the same hidden [WinUI executable](FindPresentation.cpp) without
arguments. After the original checks it mounts the same root in a 0.5 DIP
border, reads the actual inner width and passes that width and a 46 DIP
height to Eidos. Each snapshot carries the outer width separately. This
exercises the [Windows breakpoint](../../../platforms/windows/WinUI/PageFindBar.h#L163-L170)
even when the available inner width at 250 DIP is below 250.

Expect 30 diagnostic lines followed by the success line and exit 0.
For light and then dark appearance, each state visits 360 → 240 → 249 →
250 → 360 DIP. Only the test tree changes appearance.

| State | Expected mounted behavior |
| --- | --- |
| 0 | The editor contains 東京. The short count fits and its peer reports “Match 1 of 2”. |
| 1 | The same editor retains 東京. The long count trims with an ellipsis and its peer retains “Match 123456789 of 987654321”. |
| 2 | Clearing the editor collapses the count and disables both directions. Close stays enabled. |

Every step checks the decorative magnifier and all three named 24 DIP
buttons inside the row. Below 250 DIP, the count cap, button gap and
trailing inset are 40, 4 and 6 DIP. At 250 and above they are 96, 9 and
12 DIP. The long count must grow beyond 40 DIP on the wider layout.

The hidden Windows ARM64 guest passed the sequence on 31 December 2026
with Eidos #13. This checks mounted properties and automation peer names.
It leaves popup placement, keyboard and pointer interaction, screen reader
output, and rendered pixels to separate checks.
