# Mac Find after Eidos #39 · QUI-607

**Both renderers still fail all 40 strict comparisons against main.** All 320 raw images match the corresponding [Eidos #38 run](mac-find-count.md) byte for byte, including both repeats of both builds. The AppKit suggestions update produced no observed Find pixel change in this matrix. The opt-in SwiftUI count still reduces the total by 3,100 pixels.

| Drawing | Plan | Different states | Different pixels of 254,400 | Maximum channel difference of 255 |
| --- | --- | ---: | ---: | ---: |
| Ordinary | Fresh | 20/20 | 10,678 | 2 |
| Ordinary | Retained | 20/20 | 10,317 | 2 |
| SwiftUI count | Fresh | 20/20 | 9,703 | 2 |
| SwiftUI count | Retained | 20/20 | 8,192 | 2 |

All four reports exited 1. Main and candidate both repeated exactly against themselves. The second cross-comparison reproduced every per-frame result. The [per-panel counts](mac-find-count.md#changed-pixels-per-panel-control--swiftui) remain applicable.

## Method and scope

On 31 December 2026, used [the Mac Find collector](../../tools/eidos-find-probe/visual/macos/README.md), [Aven’s original Find bar](../../platforms/macos/Sources/AvenUI/PageFindBar.swift) and [Eidos #39](https://github.com/quiddance/eidos/tree/8c2ce745cb25b685e86217a3e2dfe5d936819929). The only collector change at Aven `43dfab8b4b0f5243679f0424133ba2f735cb9edc` adds the exact SDK pin to the build script with the existing structured counts and measured overflow checks. Use `--eidos 39` and the matching AppKit host, header and Rust SDK for both runs. Keep the four documented combined archive features for ordinary drawing. Append `,macos-swiftui-count` for the second build.

Linked on Apple Silicon using [QUI-585](mac-find-refresh.md) reference inputs at clean main `f7c1719f5ca0eaa73bad3e78508799debf6a30ec`. The Find comparison uses a separate main source tree. The shipping Mac source, package and icon inputs matched main. Both signed executables ran only in the isolated Tart guest with graphics, clipboard sharing and audio disabled. Each plan used new disposable homes in main, candidate, candidate repeat, main repeat order. Only the synthetic collectors became key. No personal browser, live Chromium, system assistive technology or other platform was exercised.

Used the unchanged strict paired checker with the first main manifest digest independently taken from guest output. Verified both required plans and every main raw image against QUI-585. Checked the corresponding [QUI-597](mac-find-count.md) report hashes before comparing the raw images by plan, role, repeat and frame. No tolerance, mask, E2E or baseline change. No failures promoted.

Both guest sessions stopped after staging removal. Available guest space in KiB changed from 13,085,344 to 13,068,680 and from 13,073,648 to 13,053,436. Host availability changed from 19,782,248 to 19,119,628 KiB amid concurrent work. The two builds reused one slot. Both signed pairs, temporary caches, combined build output and the shared AppKit module were retired after use. Synthetic captures, manifests and reports were retained as evidence.

## SHA-256 receipts

| Input | Digest |
| --- | --- |
| EidosHost archive | `2fedb2b8681290d0e55cb0db8920b53c47d5d4391d6b1d5f394c73f8a83478e2` |
| EidosHost Swift module | `909e65853a69fe09bc48e5d93569bb9a11a13647ea2cd93f5d1a1cdc32c6c056` |
| Eidos C header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| Ordinary combined archive | `f0fd1529e3c4bc62abb3182e6be1b3ba73ba969bab99a25e12674b153d7c08ea` |
| Ordinary FindReference | `7a8c951bbcf9be5a5ed717f37ffb21963f8c4f5e2be8a15d88532d5e5d2564a0` |
| Ordinary FindMounted | `708548f5380c84a3534fb8b158926ff240a4913e5ad23c38f6d030b3690d067f` |
| SwiftUI count combined archive | `daf9f93e566d3201fa6f198c4f6f8ad2fc80ebeb3ef7fb532fb12b33e9754549` |
| SwiftUI count FindReference | `3f92751d95580c5b4b7e18296dab9528d497358209c46b4e545044bbd6e11b1f` |
| SwiftUI count FindMounted | `5fce00f6af0d871552719b36d77d87bc32afc50571d578cd0712cc1566e76b38` |
| Fresh required plan | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| Retained required plan | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |

| Drawing | Plan | First main manifest | Strict paired report |
| --- | --- | --- | --- |
| Ordinary | fresh | `4642b9fd36297da6a6596a29363c47c38a43f035643d905500bc64cd6a07ba56` | `1c5f9da72ab09863853406f661847fe6f1dc63b141c6504e5e18de8a39c198ac` |
| Ordinary | retained | `853be55f4ecfdf34e8a1bb6baee5db89d731068f130791291cf78bb0a29f945d` | `c0daff834855fee84e7aef9ebc8a07f974c3145ea665877105df155dc702441a` |
| SwiftUI count | fresh | `5c032b23f5101b66cf8cae4653155296f12fe438fde9b34d6fe7ec9f77992152` | `570b8454205b542bd0a17743fa859b62e809f568135a5dbf16385ad3628d4c21` |
| SwiftUI count | retained | `865fca7dc228c6361d585a57272ecc97b731979fdafca857ac7a7d0e1736c5b6` | `26f3f1cbb8d6609ed23d697f8644813948f167b141b5c1e83db087369d1cabac` |
