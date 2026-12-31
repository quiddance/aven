# QUI-594 · Mac Find layers

**The original comparison still fails in all 40 states.** The [QUI-585 captures](mac-find-refresh.md) contain 22,008 different pixels, 11,196 in the trailing 108 columns. The new offscreen controls reproduce the changed **and unchanged** pixels of substantial regions on both sides using just Aven templates, a count label and the panel chrome. They are diagnostics only. No approval, tolerance, mask, baseline or shipping change follows from these results.

## What changed the pixels

[LayerCheck](../../tools/eidos-find-probe/visual/macos/LayerCheck.swift) uses 360 × 40 panels at 1×. All rectangles below include the full height and exclude the upper x bound. Counts use exact straight sRGB RGBA inequality. The isolated controls omit the query editor, buttons, activation and focus. The four image positions follow the [GapCheck](../../tools/eidos-find-probe/visual/macos/GapCheck.swift) view geometry. A 12-point trailing inset, three 24-point button slots and three 9-point gaps put the count's trailing edge 111 points from the right.

| Light, templates only, trailing 108 columns | With shadow | Without shadow |
| --- | ---: | ---: |
| SwiftUI images vs separate native embeddings | 0 | 0 |
| Separate embeddings vs one native parent | 383 | 0 |
| Plain image views vs trivial view subclass in that parent | 0 | 0 |
| View subclass vs same layout with a trivial image cell subclass | 49 | 35 |
| SwiftUI images vs grouped custom cells | 432 | 35 |

All these dark comparisons gave zero in this strip. The group of ordinary image views reproduced the earlier populated mounted empty strip. Grouped custom cells reproduced the QUI-585 mounted empty strip. Earlier and QUI-585 fresh reference panels matched exactly. Mounted panels changed at 572 pixels, including 476 in the trailing 108 columns.

**Gap.** Grouping alone accounted for all 139 differing pixels in the light Next–Close gap [315,324). At (319,19), a blank panel, each individual action template and separate embeddings all returned white. The native group returned #fefefe with either cell. Removing the outer shadow returned every control to white there. The prior isolated host layer had zero alpha there. This isolates the embedding boundary under the parent shadow, without requiring painted button backgrounds. It does not establish a specific internal blur algorithm.

**Count.** Without the shadow, the standalone SwiftUI “1 of 2” and Core Text controls each exactly reproduced their respective [earlier unshadowed](shadow-diagnostic.md) panel in [198,252). SwiftUI Text and the same Text inside an NSHostingView matched. The Core Text line differed from Text by 68 light and 43 dark pixels. Three semantic label-color paths (attributed foreground, CGContext fill and NSColor.setFill) were byte-identical. The differences with a shadow were 70 and 43. Forcing only the diagnostic label alpha to one gave zero differences in light and 45 in dark without shadow, zero in both with shadow. This result depends on composition. It does not justify overriding semantic ink or prove which renderer rounds first.

**Combined.** In the right half of the 360-point matching panel, SwiftUI images and Text exactly reproduced main, and a shared native parent with custom image cells and Core Text exactly reproduced the candidate. The two controls differed by 711 light and 43 dark pixels. Separating the native elements and using standard image cells left 70 light and 43 dark differences, all outside the trailing 108 columns. This suggests two independent next checks with Eidos. Preserve ordinary image cells for decorative images where accessibility permits, and test native composition boundaries under the existing shadow. Changing just the fill API did not help. A single embedded Eidos root does not expose the separate SwiftUI boundaries used here.

Across both widths the corresponding empty or “1 of 2” controls reproduced both sides exactly in the trailing 108 columns of all 28 applicable pairs (7,520 differing pixels). Extending to the trailing 144 columns after inspection reproduced 8,624. At 180 columns only 16 pairs still matched both controls (5,066 differences). The other 12 narrow panels include more of the omitted editor. These counts overlap. The remaining 12 pairs have other count strings and no matching combined control. The magnifier also remains distinct, with 12 light and 11 dark differences in [12,28) between SwiftUI and separate native views without shadow. Query ink, alternate counts, other scales, actual browser composition, interaction and accessibility remain unverified.

## Reproduction and provenance

On 31 December 2026, used Aven `75adc8e8`, PageFindBar.swift, AvenIcon.swift, AvenIconCatalog.swift, FindCapture.swift, the QUI-548 shadow and gap evidence and the QUI-585 fresh and retained evidence. The independent trivial cell control tests a difference seen between the Apple NativeButtons.swift sources at Eidos `71ee9d56` and `d84dfb3d`. Measurement.swift informed the Core Text comparison. No Eidos code or browser process runs inside LayerCheck.

Compile only on the Mac host. Use the same verified SwiftPM AvenUI debug directory from the [reference recipe](../../tools/eidos-find-probe/visual/macos/README.md) at main `f7c1719f`. In zsh, set `debug` to that directory and `out` to an empty disposable host slot. Use the same Xcode toolchain as the reference.

```zsh
maps=("${(@f)$(python3 - "$debug/description.json" <<'PY'
import json, sys
commands = json.load(open(sys.argv[1]))["swiftCommands"]
flags = next(c["otherArguments"] for c in commands.values() if c["moduleName"] == "AvenUI")
for i, flag in enumerate(flags):
    if flag == "-Xcc":
        print(flag, flags[i + 1], sep="\n")
PY
)}")
xcrun swiftc -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" \
  -I "$debug/Modules" "${maps[@]}" -package-name aven \
  tools/eidos-find-probe/visual/macos/LayerCheck.swift platforms/macos/Sources/AvenUI/AvenIcon.swift \
  "$debug"/AvenKit.build/{AvenIconCatalog,resource_bundle_accessor}.swift.o -o "$out/LayerCheck"
codesign --force --sign - "$out/LayerCheck"
codesign --verify --strict "$out/LayerCheck"
```

Stage only this executable and AvenKit's Resources/AvenIcons.json under Aven_AvenKit.bundle/Resources beside it in the disposable macOS guest. Verify hashes and signature again. Run `LayerCheck --guest-layer-check "$controls/a"` and repeat into `"$controls/b"` with separate empty HOME, CFFIXED_USER_HOME and TMPDIR. Use the existing isolated Tart recipe with graphics, clipboard and audio disabled. Require prohibited activation policy, inactive process, invisible windows and no final key window. Never activate to satisfy a guard. The first prototype failed at a combined setter/state precondition before rendering. The final version reads and checks the existing policy without changing it.

On the host use Python 3.11+ with the two local evidence directories identified in the linked reports. The [reader](../../tools/eidos-find-probe/visual/macos/layer_report.py) checks both copies of all controls, verifies the pinned manifests and raw hashes, and reports full-height strips aligned to the trailing edge without resampling.

```sh
PYTHONPATH=. python3 -B tools/eidos-find-probe/visual/macos/layer_report.py "$controls" "$pairs585" "$shadow548/rerun"
```

The signed diagnostic was `b7c622cee8ec8811bcb0a5df54db96893557c658a7992ae57c49cf610490628c`, catalog `da4741824494ed58c8d2bf88a9f406321cc3f2730f040ab234940950157b303a`. On macOS 26.6.2 all 76 controls repeated exactly in four passes across two guest boots. Each staging copy was removed and the owned guest stopped. SHA-256 in reader order was `e3bae0b4a47002697760553459de0672171db73d3b8c9ff77fa2819979e76427`. The earlier 36- and 56-control runs each repeated exactly and every shared file matched this final set.
