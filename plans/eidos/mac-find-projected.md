# QUI-658 · Mac Find with projected input

This isolated collector requires a clean local Eidos checkout at
`1480c27978bf5123f335c45a55200d7fb4dd0450`. This prerequisite is
unpublished. The default desktop suite remains on its own SDK pin.

## Method · 1 January 2027

Use the [Mac collector](../../tools/eidos-find-probe/visual/macos/README.md)
and the [initial focus comparison](mac-find-initial-focus.md) reference
inputs. Build the ordinary arm64 EidosHost Swift module and static archive
without `EIDOS_COMPOSITION_PROBE`. Build the locked debug combined Rust
archive with the following features.

```text
aven-find-probe/apple-submit-selection,aven-find-probe/button-feedback,aven-find-probe/windows-accelerator,localized-counts,macos-swiftui-count
```

Select `--eidos mac-composition` in the guarded Mac build. Omit
`--template-probe` and leave `AVEN_TEMPLATE_MODE` unset. Only the
candidate uses the projected input. Following the SDK's
`scripts/CompositionConsumer.swift`, the mounted panel draws the
magnifier with dynamic tint, projects the existing query field using
control text color, embeds the surface with its SwiftUI count and draws
the remaining templates above it. The ordinary API supplies no historical
focus trace. The collector still checks actual focus, editor identity,
marked text, selection, alignment, color and template placement.

Run both fresh and retained plans in each of two independent hidden
aven-test sessions with audio and clipboard sharing disabled. Use fresh
homes for main, candidate, candidate repeat and main repeat. Require
the original plans and main pixels from QUI-585. Pin each first main
manifest in the strict paired checker and compare all four sets of raw
frames with QUI-635. No baseline promotion or production routing.
