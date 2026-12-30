# Native Find presentation experiment · QUI-546

This is an isolated consumer of [Eidos #6](https://github.com/quiddance/eidos/pull/6)
at `a8287b78e5b639d8b67dd1257a959d22d3ccca06`. The native program calls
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

## What was checked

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
  text. **Accessibility remains open.** The exposed text cell had no label
  in four traversals. This was referred to Eidos. VoiceOver was not tested.
- The hidden Windows guest verified plain editor padding, font and frame,
  result text and automation names, quiet snapshots and button dimensions.
  DirectWrite found three distinct glyphs in the supplied file. XAML had
  the expected family, glyph strings and sizes. Actual pixel rendering and
  font fallback still need a visible, isolated comparison.

QUI-547 covers decorative artwork, system colors, placeholder tint and
single-line ellipsis with Eidos. The standalone magnifier is absent here.
Narrow widths, large counts, contrast, panel background and shadow, button
states, shortcut hints, transitions, physical input, assistive technology
and the Chromium journey remain unqualified. No shipping pin or browser
implementation changed.
