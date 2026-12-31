# Mac Find count drawing · QUI-597

**All 40 states still fail strict comparison against main.** With the same Eidos #38 SDK, opting into SwiftUI count drawing reduced the number of different pixels in all 28 populated panels. The 12 empty panels stayed byte-identical between candidates. Keep the option available for the inactive pilot. Neither build qualifies for promotion.

| Plan | Ordinary rendering | SwiftUI count | Resolved | Newly different | Still different and changed |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fresh | 10,678 | 9,703 | 994 | 19 | 0 |
| Retained | 10,317 | 8,192 | 2,144 | 19 | 3 |
| Total | 20,995 | 17,895 | 3,138 | 38 | 3 |

Each plan had 254,400 pixels. Both builds repeated exactly against themselves, and both cross-build passes reproduced every frame result. All four paired reports exited 1 with maximum absolute channel difference 2 on an 8-bit scale. The 38 new differences were one step darker on RGB with unchanged alpha. Of those, 35 were on light reference values of 253–255, one on 232 and two on dark 40. Six altered pixels across both plans lay in the trailing 108 columns. The prior shadow experiment suggests that composition can affect pixels beyond the text. The paired checks alone cannot attribute each residual to a layer.

To reproduce the transition counts, verify the same reference frame hash in each report. At every RGBA position where the two candidates differ, count a resolution when the SwiftUI candidate equals main, a new difference when the control equals main, and otherwise a changed residual. Count every pixel exactly once per state without resampling.

## Changed pixels per panel, control → SwiftUI

| Plan | State | Light 360 | Light 276 | Dark 360 | Dark 276 |
| --- | --- | ---: | ---: | ---: | ---: |
| fresh | empty | 659 → 659 | 659 → 659 | 21 → 21 | 21 → 21 |
| fresh | matching | 971 → 903 | 1093 → 1026 | 96 → 53 | 96 → 53 |
| fresh | absent | 980 → 886 | 1119 → 1027 | 107 → 44 | 107 → 44 |
| fresh | unfocused | 1036 → 968 | 1142 → 1074 | 154 → 111 | 154 → 111 |
| fresh | selected | 927 → 859 | 1053 → 987 | 139 → 96 | 144 → 101 |
| retained | initial | 659 → 659 | 659 → 659 | 21 → 21 | 21 → 21 |
| retained | short | 959 → 891 | 959 → 891 | 91 → 48 | 91 → 48 |
| retained | long | 1509 → 1065 | 1030 → 593 | 432 → 73 | 352 → 3 |
| retained | cleared | 659 → 659 | 659 → 659 | 21 → 21 | 21 → 21 |
| retained | no-match | 980 → 886 | 980 → 886 | 107 → 44 | 107 → 44 |

The 20 fresh control captures also matched the earlier [populated shadow experiment](shadow-diagnostic.md) mounted original frames byte for byte. This separates the new count experiment from the SDK change since QUI-585.

## Method and provenance

On 31 December 2026, used Aven `2b91da41`, [PageFindBar.swift](../../platforms/macos/Sources/AvenUI/PageFindBar.swift), [layer evidence](mac-find-layers.md) and the [Eidos #38 control contract](https://github.com/quiddance/eidos/blob/a05d7fe4ac248bbb7b75df258b34cb55c494c232/docs/controls.md). Aven `d8616bc1205c01ad7df0a91fc13ab98432a6a4e7` enables Eidos SwiftUI text drawing only when creating the existing inset-free count in the opt-in macOS desktop presentation. The default and plain presentation retain their previous renderer. The native label, font settings, spoken label, selection, layout and count formatter remain under their existing owners.

Reproduce both builds with the [Mac procedure](../../tools/eidos-find-probe/visual/macos/README.md), substituting clean Eidos `a05d7fe4ac248bbb7b75df258b34cb55c494c232` throughout and passing `--eidos 38`. Keep the four features listed in the combined archive command for the control. Add `,macos-swiftui-count` to that feature list for the treatment. Verify the reviewed module and archive digests separately. Preserve the grouped-count and measured-overflow checks for both. The fixed build slot must be released before its next use.

Used the same clean current main reference `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` and verified reference inputs from [QUI-585](mac-find-refresh.md). The two host links differ in executable identity. Both runs checked each main capture against the corresponding QUI-585 pixels. All compilation ran on Apple Silicon. The disposable macOS guest used Tart with graphics, clipboard sharing and audio disabled. Only the isolated synthetic collectors became key in the guest. Each group used separate homes and temp directories in main, candidate, candidate repeat, main repeat order. The unchanged checker used the guest's independently verified first main manifest hash. No baseline, masking, tolerance, required plan or E2E changes. No live browser, assistive technology or other OS validation.

## Build identities

| Artifact | SHA-256 |
| --- | --- |
| EidosHost archive | `a4dce20099d7f989f98793d97c4bda078b6192f601157fb377c2a80e1c86a11d` |
| EidosHost module | `4635d541ee0325920c72f8331a2bd97a6afc83b3a6d69c0fefb1d2f3153dca9b` |
| Eidos header | `36b719dbbaad3a336abf8c671470cb64df64d554da3a1aca655237061d6fb208` |
| Control combined archive | `df2c2030346482f83474c6e49a40b74339b4f6b2030437b920741e0b1631b28e` |
| Control main | `3ccb1a9da6cb78174db4c7081c3bf776390a742036418305e31f01608e49b685` |
| Control mounted | `23262fddba87f733c4ac1f54ce8d3f57de09b4476e3d50c3e0923992f245dab8` |
| SwiftUI combined archive | `eaa7b0fa059df4e5dd784dee2939d7c02bc6f071dc0e1d26909936125f87eaae` |
| SwiftUI main | `c05e3f7ca5b79c4c3036ac13370988924d5786f34e19c58456518ff21016a7bf` |
| SwiftUI mounted | `bb610c6c6fa226e848692f0946f3c4069fafd3b85690c34f867b7ee8a22212aa` |

| Build | Plan | Main manifest SHA-256 | Paired report SHA-256 |
| --- | --- | --- | --- |
| Control | fresh | `97ea91042e534b46313e61cb2824a25af9212433f2b2efafad7bc4169ccf9dc2` | `e5e3a3c539eb32af5432133dfbfea6fd19a38372f84d1a7b50758b0091229869` |
| Control | retained | `38e003f93e724a19e75a6fcc82afcdb7cc85f52ee73bfbfae03dd3afc182b87d` | `80cd9f035de2607371b95720ce8e31eeaf8ad6c0541d3c1f10c3188eb33913ff` |
| SwiftUI | fresh | `e6e7492f7097e4be68a6064ccc4e68bfc621d3a275da703fc29e661577983dd7` | `e6215db734166b8b50ef42a687280b201d885b1843ee38f5c4d3c977f7d7f6af` |
| SwiftUI | retained | `d199ec318fb1a192c6c599e91f2b3e42fa12ed8b85241987cfb3368fda54cfbf` | `a0abcb66f2b812480aed4ac442bd2b54fa63b9c11b69b5def9253bb75271146e` |

The five default and seven all-feature Find component tests passed. The new headless case checks the single creation command on the count, its retained identity and both spoken-label updates. Clippy, format checks and Windows ARM64 test compilation passed. Both required plan hashes match QUI-585. All 160 main frames from the two experiments matched its main captures. Private evidence includes 320 raw frames in all, with manifests and paired reports.

Disposable guest space was 13,142,880 → 13,120,920 KiB free for the control and 13,127,860 → 13,101,716 KiB for SwiftUI. Both runs retired their staging before stopping the guest. The Mac host reported 25 GiB free before the experiment and 22,206,820 → 24,719,216 KiB during final cleanup. The dedicated slot peaked below 3 GiB. No new intermediate builds remain.
