# Mac Find template composition · QUI-611

**Separating decorative templates removed 16,691 of 18,908 differing pixels on balance (88.3%). All 40 states still fail.** Both modes used the same probe-enabled executable and SwiftUI count. All four strict reports exited 1 with maximum channel difference 2 of 255. Each side repeated exactly and each second cross-comparison reproduced its first result. No tolerance, mask, shadow, layout, timing, E2E or baseline changes. No promotion.

| Plan | Grouped differences | Separate differences | Resolved | Introduced | Changed but still different |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fresh | 10,207 | 1,493 | 8,762 | 48 | 10 |
| Retained | 8,701 | 724 | 8,013 | 36 | 9 |
| Both | 18,908 | 2,217 | 16,775 | 84 | 19 |

Each plan contains 254,400 pixels. With matching main frame hashes, classify every changed four-byte pixel by whether the separate version equals main, the grouped version equals main, or neither does. Alpha stayed identical between modes. The grouped build itself differs from the [#39 SwiftUI count run](mac-find-search-sdk.md) in 39 of 40 candidate states, so the comparison above uses the same-binary grouped control.

## Where differences remain

No separate-mode residual lies beyond column 127 (zero-based). The [Mac template row](../../platforms/desktop/find-ui/src/presentation.rs) gives the 16-point magnifier 12 points of leading padding and a nine-point gap before the plain 13-point editor. [PageFindBar](../../platforms/macos/Sources/AvenUI/PageFindBar.swift) uses a primary foreground at 0.8 opacity and a plain SwiftUI text field. The candidate uses an AppKit template with view opacity 0.8 and native input content bounds.

- At 1× without horizontal overflow, 1,086 differences fall in magnifier columns 12–27, two in the gap, and 1,118 in columns 37–127 from the field origin toward the count. The empty and cleared panels differ only in columns 13–25.
- In the two 276-point long states, 54 points of trailing-aligned overflow shift the magnifier outside the visible region and move the field origin to −17. The remaining 11 differences are in columns 0–8.

These are spatial observations. They do not establish which layer contributed each pixel. Test the magnifier’s tint and opacity composition independently of field rendering next. The probe does not establish final compositing passes, support arbitrary overlapping content, qualify assistive technology or provide a production rendering path.

## Native checks

The first attempt required four projections even when the magnifier was clipped. That run stopped at light 276 long with three projections. The final guard independently checks native visibility and requires all three button glyphs. Both completed modes checked 80 captured panels plus 14 action-check states. The separate mode verified four projections 88 times and three six times, exclusively at 276 long. Grouped mode had zero projections every time. Close and Next action checks passed in both modes.

## Independent check without the probe

With both diagnostic flags omitted, the final #40 build matched all 160 corresponding #39 SwiftUI-count images exactly. Fresh had 9,703 different pixels and retained had 8,192. Each report exited 1 with maximum delta 2 and exact repeats. Both action checks passed. The grouped drift therefore appears only in the instrumented comparison here. The diagnostic build changes both native drawing instrumentation and SwiftUI structure, so this experiment cannot separate their individual effects.

The ordinary build used EidosHost archive `f48db3e8b5635cd1377754d4a31ce6fe3e24b535d9bd6966606f2ae33e1482af`, Swift module `431dcd5e548cbb12b3c37eff50598b29fc3441ba448ddf923f68a303a5600d61`, reference executable `d8bcad736f2e63300f7ea19859403119010348570390460df9ee8f9150018c59` and mounted executable `01b8a11f8681066fabcada7e293e8fda8520e99acf4c965a7687ae368899fbd4` (SHA-256). The table below calls this mode plain.

## Setup

On 31 December 2026, used the [Eidos #40 test-only template API](https://github.com/quiddance/eidos/blob/a05b906196130580cda02382a66ad4b467626508/scripts/TemplateProbe.md), [Aven Find collector](../../tools/eidos-find-probe/visual/macos/FindCapture.swift), the [QUI-585 main reference](mac-find-refresh.md) and [QUI-607 SwiftUI count experiment](mac-find-search-sdk.md). The input was Aven `0ba74d34` plus the inactive collector at `afc5ef53a5ddd4e7d14c2329b4f212f124c5c094`. The main reference was `f7c1719f5ca0eaa73bad3e78508799debf6a30ec`.

Follow the [Mac build procedure](../../tools/eidos-find-probe/visual/macos/README.md) with the same clean Eidos `a05b906196130580cda02382a66ad4b467626508` throughout. Use the four documented combined features plus `macos-swiftui-count`. Pass `--eidos 40` to the linker. First link the normal host and collectors. Then rebuild the AppKit host including TemplateProbe.swift and TemplateOverlay.swift with `-D EIDOS_COMPOSITION_PROBE` and pass `--template-probe` to the collector linker with the new host and module digests. The normal and diagnostic links used the same Rust archive. Each mounted binary had one strong definition each of `aven_find_presented_create` and `eidos_ui_snapshot`.

Use the same signed diagnostic binaries twice. Set `AVEN_TEMPLATE_MODE=grouped` to omit the overlay or `AVEN_TEMPLATE_MODE=separate` to mount it directly on the embedded surface inside the existing chrome. The host refreshes the probe between layout and the existing settle period. Checks count expected templates, actual projections and visible external template views. Each mirror must share the native image, window, converted frame, tint and enabled state, reject hit testing and focus, and be excluded as an accessibility element. The original Find label, selection, button and image checks remain active.

Run only in a disposable Tart guest with graphics, clipboard and audio sharing off. Use separate temporary homes for main, candidate, candidate repeat and main repeat for each plan. Verify required plans and every main image against QUI-585, then use the first main manifest SHA-256 from guest output for the unmodified strict paired checker. The separate `--guest-close-check` and `--guest-button-check` exercise actions outside the frame comparison.

All four guest sessions stopped after staging removal. Available guest KiB changed from 13,058,320 to 13,040,292 on the interrupted attempt, 13,056,072 to 13,031,308 for separate, 13,044,324 to 13,024,764 for grouped and 13,069,008 to 13,033,364 for plain. Shared host availability changed from 16,255,304 to 17,826,556 KiB amid concurrent work. The single build slot was retired. Private evidence retains the failed log, 480 synthetic frames, manifests and six reports.

## SHA-256 receipts

| Artifact | Digest |
| --- | --- |
| Diagnostic EidosHost archive | `1df2abc10999073704040a1eefd5acda77e72c234b60ffe722dd4e841e023ce8` |
| Diagnostic Swift module | `30f9c37e08d7502301eb1d0d588b8d175b04cff41acbab6f2184ff9cfa9045da` |
| Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| Combined Rust archive | `3f8bf2f0ba8f9eea23da2785b5b77c948be233faaf7015aca2409ae4009b918e` |
| FindReference | `32d686e35250664eb70a92d45c3c062d3769429e5d3ded798b787c8f562e92cd` |
| FindMounted | `f7cef4765686431b95ac80ef417a32ae861385944083795bfee4b441c2524bdc` |
| Fresh required plan | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| Retained required plan | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |

| Mode | Plan | First main manifest | Strict paired report |
| --- | --- | --- | --- |
| grouped | fresh | `fb4a570d3c3aff0cdeb6a78da7e435e970f42028f05be3c003ccc509a2b5e838` | `bf4bcdd8bdb4b55f9454df01741455052cefa7eabf383739345090dbf2fc2428` |
| grouped | retained | `9f72eb00953a1071e99855ae441df75b913f2f455f2d3dc58998aa820e0e1a9a` | `0da86c194731dd311df6a3e90f5a64126bd2c059066340be5eca693f1115b3c9` |
| separate | fresh | `10404982ee56c3ae68ab516d1e6ae8f7acb0b6eca2c0b824eaa44b7b1994f1d8` | `8dcd565c04811ea451d1e55c94c698b3f04d20b12e306f5e9696f58c89e443e3` |
| separate | retained | `ca5acd944a31a59b71dcd6e0bea534057230a42692f6fd4a705a21baa9a4f908` | `c65b54b0f62b8c392a6e059c35e396aafd7cb21936c39b40a1d23df3f674e1ee` |
| plain | fresh | `be7f1f75f3ec7b2fac3f9d01507d76587eda6912417cef48b899fe4f5ac92390` | `8dd0a86ff754bf039d76b80f64daca40e8e07973b22df5f8a3ec455136cd1f96` |
| plain | retained | `d2316be355bbcbf3416b05ae406c089cc40542c4a480be4f57f460719a8612f2` | `5327ae8327723108bc9080217a3fa30f72926e4e51e46f91355d0a291ff5ecd2` |
