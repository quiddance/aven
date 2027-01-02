# Mac Find comparison refresh · QUI-585

On 31 December 2026 both strict [paired checks](../../tools/desktop_snapshots.py) exited 1. All 40 states differed from main. Each build repeated exactly in both plans. The second cross-build comparison reproduced every per-frame result, including bounding boxes and hashes. Every frame had maximum absolute channel delta 2 on an 8-bit scale. No mask, tolerance or promotion was applied.

| Plan | Exact matches | Changed pixels | Total pixels |
| --- | ---: | ---: | ---: |
| Fresh | 0/20 | 11,182 | 254,400 |
| Retained | 0/20 | 10,826 | 254,400 |

## Changed pixels per frame

| Plan | State | Light 360 | Light 276 | Dark 360 | Dark 276 |
| --- | --- | ---: | ---: | ---: | ---: |
| fresh | empty | 709 | 709 | 23 | 23 |
| fresh | matching | 1017 | 1139 | 98 | 98 |
| fresh | absent | 1029 | 1168 | 109 | 109 |
| fresh | unfocused | 1084 | 1190 | 156 | 156 |
| fresh | selected | 976 | 1102 | 141 | 146 |
| retained | initial | 709 | 709 | 23 | 23 |
| retained | short | 1008 | 1008 | 93 | 93 |
| retained | long | 1557 | 1077 | 434 | 352 |
| retained | cleared | 709 | 709 | 23 | 23 |
| retained | no-match | 1029 | 1029 | 109 | 109 |

## Scope and inputs

Used the [Mac collector procedure](../../tools/eidos-find-probe/visual/macos/README.md) with the #23 structured count and overflow flags enabled for [Eidos #30](https://github.com/quiddance/eidos/tree/d84dfb3d28c3e7cc82c2e0981520506b98865706). The [linker](../../tools/eidos-find-probe/visual/macos/build.py) pin is the only candidate change from Aven `7ebc2e15`. Assertions and E2E sources were unchanged. The reference was built from a separate clean main checkout with the pinned release archive from Custos `b0ffc57d7b1a659e912b1fc13515b89aa83adf62`. Both collectors were linked and signature-checked on the Apple Silicon host. The combined archive used the documented four Mac comparison features.

The hidden Tart guest ran macOS 26.6.2 at 100% scale with en-US, normal contrast and normal motion. Graphics, clipboard and audio sharing were disabled. Each plan used isolated synthetic home directories and ran reference, candidate, candidate repeat and reference repeat. Reviewed the guest-generated plan and first reference hashes against the host copies before checking. The 160 raw panels, eight manifests, two requirements files and reports remain private. Guest staging was retired and the guest stopped.

This checks synthetic panel pixels and the collectors’ existing interaction assertions. It does not establish the cause of differences, native browser parity, accessibility behavior or compatibility on other OS versions.

## Receipts

| Input | Revision or SHA-256 |
| --- | --- |
| Main | `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` |
| Candidate | `42825e627157d9ac9b93cccbde548ba9d401a34e` |
| FindReference | `fbaf06bd548dc7db169822b29b1762d4b90dfb14ede7bff2b4ff593ff8591c0d` |
| FindMounted | `01550c9c26cf5ac5f39cfcaabf48048f1ec44c4c1faf0eb59c0e679251a62bd6` |
| Combined archive | `31c65629b5ff9420701b528acc898b891078596f557cdb05cdc6007ec727741e` |
| libcustos.a | `d598d7f5bcf9ecfc9fad22cf9314a4e78a9542dd1293d494175f30c23fc9b7c2` |
| libEidosHost.a | `f536aaea0d3a4f45af950755402c1217a30e61005ec91976b61897a063bfa883` |
| EidosHost.swiftmodule | `4b387f5bb24270c09cb6195068f12d4cd2aae3cd6bd2e1e08c1077af455a29d8` |
| eidos_ui.h | `2cff9e64391092c2fa499b911a8e17e366da616b8d24402e41fc63b8915c33f2` |
| fresh required.json | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| fresh ref1/manifest.json | `7181f5877a073b16b30c4aba5fa4f68b3d01e734b260bcd390df362e93597fb7` |
| fresh paired-report.json | `4b45a076024aad0ec4a6e04c8249f59c1761ddd7bf5c3e8a0974ae79e706fe48` |
| retained required.json | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |
| retained ref1/manifest.json | `3cb14da81db68a2446bcbcdab0971a927597d6a6ae2a2717d0883827ca82712d` |
| retained paired-report.json | `f0525ff393788bec3c5c12ad0e79e47280b1bc192b7cdaa1123ac62d2185db0e` |
