# Mac Find tint and field composition · QUI-616

**The combined #46 diagnostic reduced differences from 2,217 to 1,223
pixels across 40 states. Only the two retained 276-point long states
matched main.** All eight strict paired reports exited 1. Every side
repeated byte for byte, and every second cross-check agreed with its
first. Maximum channel delta was 2 of 255 except in the combined retained
plan, where it was 1. This remains a failed visual comparison.

A single binary supplied the separate-template control A, tint-only B,
isolated-field C and combined D.

| Plan | Transition | Before | After | Resolved | Introduced | Changed residuals |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Fresh | A → B | 1,493 | 1,325 | 194 | 26 | 28 |
| Fresh | C → D | 990 | 822 | 194 | 26 | 28 |
| Fresh | A → C | 1,493 | 990 | 504 | 1 | 0 |
| Fresh | B → D | 1,325 | 822 | 504 | 1 | 0 |
| Fresh | A → D | 1,493 | 822 | 698 | 27 | 28 |
| Retained | A → B | 724 | 580 | 171 | 27 | 27 |
| Retained | C → D | 545 | 401 | 171 | 27 | 27 |
| Retained | A → C | 724 | 545 | 194 | 15 | 0 |
| Retained | B → D | 580 | 401 | 194 | 15 | 0 |
| Retained | A → D | 724 | 401 | 365 | 42 | 27 |

Tint changed 473 pixels, all at visible magnifier columns 12–27.
Field isolation changed 714 pixels outside those columns or with
the magnifier clipped. Neither switch changed alpha. At 1×, D retained
774 differences in the magnifier columns across both plans, two in the
gap and 447 in columns 37–127. Location does not identify the responsible
layer.

Isolation changed five fresh panels, all 276 points wide (light matching,
absent, unfocused and selected, plus dark selected). It changed only the
four long panels in the retained plan. The dark 360 long panel regressed
from 45 differences to 50 with isolation alone, resolving eight and
introducing 13. The light 360 long panel went from 212 to 39.

## Method and provenance

31 December 2026. This extends [the QUI-611 experiment](mac-find-template.md)
with [Eidos #42](https://github.com/quiddance/eidos/blob/b0e549f39335dc87349f3d82fa170fb2559cf5ce/scripts/TemplateProbe.md),
[Eidos #44](https://github.com/quiddance/eidos/blob/0bca364248431ded15f368d778b409b3dcbd6e8e/scripts/TemplateProbe.md) and [Eidos #45](https://github.com/quiddance/eidos/pull/45).
The [Find collector](../../tools/eidos-find-probe/visual/macos/FindCapture.swift)
uses the [Mac procedure](../../tools/eidos-find-probe/visual/macos/README.md)
with the same four combined features plus `macos-swiftui-count`. Aven
`b19eb53c` supplies input sources, with the collector changes at `ad151b60`
for #42, `3c2d832e` and `3744d7bd` for #44, and `4879ae29` for #45. Main is
`f7c1719f5ca0eaa73bad3e78508799debf6a30ec`. Compile the corresponding
Apple SDK sources, including InputCompositionProbe, TemplateProbe and
TemplateOverlay, with `-D EIDOS_COMPOSITION_PROBE`. Link the collectors
with the matching `--eidos` value and `--template-probe`. Ordinary builds
omit both probe flags. Only the diagnostic binary reads `AVEN_TEMPLATE_MODE`.

| Cell | Mode | Magnifier opacity | Plain editor |
| --- | --- | --- | --- |
| A | separate | image view | host |
| B | tint | tint alpha | host |
| C | field | image view | isolated |
| D | both | tint alpha | isolated |

All four cells use the template overlay inside the same SwiftUI shadow.
The initial snapshot and fitted width precede window attachment in each cell.
Require all three button mirrors and a magnifier mirror when fully visible,
with one tint override only in B and D when the magnifier is visible.
The 276-point long state clips the magnifier entirely and serves as a
no-op control for tint. Check converted frames and actual tint, enabled
state, accessibility exclusion and hit testing. For isolation, locate the
single native field by ID under the outer hosting view. From #44, track
the original field across snapshots, refresh placement after sizing and
check alignment, converted frame and active UTF-16 selection as well as
the existing text, focus, selection and marked-text guards. The collector
does not repair focus. Keep the separate Next and Close action checks
on the ordinary field path.

Each plan has 20 states and 254,400 pixels. Use separate temporary homes
for main, candidate, candidate repeat and main repeat in a disposable
hidden Tart guest with clipboard and audio sharing off. Verify the required
plans and all main images against [QUI-585](mac-find-refresh.md). Pin the
guest's first main manifest hash for the unmodified strict paired checker.
Compare four-byte pixels with the same main reference. Resolved pixels now
equal main, introduced pixels previously equalled main, and changed residuals
differ in both versions and from one another. No threshold, mask, baseline
promotion, E2E or product change.

## Initial #42 observations

The static isolation attempt stopped at the editor guard on the first
light 360 empty panel. No isolated sample from that attempt was accepted.
The two completed cells repeated exactly, including the second cross-check.
A matched all 40 QUI-611 separate-template candidate images byte for byte.
B changed 473 pixels, all in magnifier columns 12–27, with no alpha
changes. Every state still differed from main with maximum channel delta 2.

| A → B | A differences | B differences | Resolved | Introduced | Changed residuals |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fresh | 1,493 | 1,325 | 194 | 26 | 28 |
| Retained | 724 | 580 | 171 | 27 | 27 |

## Rejected #44 field samples

A light 360 empty sample at `3c2d832e` passed unique field, active editor,
unmarked text and initial selection checks but failed field attachment or
alignment. The same check with bounds logging at `3744d7bd` confirmed an
attached, visible field outside the embedded root. In the 360 × 40 root,
original and tracked frames were both (35, 12, 216, 16) while the converted
native frame was (33, 12, 220, 16). This places each horizontal edge two
points farther out. No C or D image from either attempt qualified. No
layout adjustment or relaxed assertion was applied locally.

Eidos #45 `ecb3a1c90be0658161e18c5787e31fa78f794570` adjusts the
isolated field's native alignment. Its parent is the tested #44 revision.
The collector logic and assertions stayed identical to the second #44
attempt. The only collector change for #45 was the allowed SDK pin in
the linker. Rust incremental compilation was off for #45.

## Partial #45 isolation

The first isolated C run completed both fresh captures, then timed out
at the retained light 360 initial editor. It produced no paired report.
Rerunning the same signed binaries with separate plan exports preserved
each complete pair. A and B reproduced the #42 difference counts and
transition counts. C and D repeated exactly on the fresh plan, with
990 and 822 differing pixels respectively. All 20 fresh states differed
from main in each cell. The maximum channel delta was 2.

Both isolated retained attempts then stopped at light 276 long, after
the five light 360 states and two light 276 states. The root fitted
330 × 40. The A and B field collapsed to (37, 12, 0, 16). C and D still
reported (35, 12, 89, 16) for both tracked and actual field bounds and
failed the SDK alignment guard. No incomplete plan contributes counts.

## Collapsed input follow-up

[Eidos #46](https://github.com/quiddance/eidos/pull/46)
`ceb7f58ee5122bb400901ec3f8e30b71be22b748` follows #45 directly.
Aven `70faddc06825f975c2c300939ef7c4d1b0d9c4a5` adds its pin with
the same Swift collector, geometry and editor checks.
Both isolated cells completed both plans with exact repeats. The initial
editor timeout did not recur. That does not establish a general fix for
intermittent focus loss. The collapsed frame measured (37, 12, 0, 16)
before and after capture in both appearances and both runs. At y = 12
and height 16, the other fields started at x = 35 with widths 216, 173
and 34 for a 360-point panel and 132 and 89 for a 276-point panel.

These tests check existing synthetic editing and rendering states. They
do not qualify real IME, keyboard, focus transitions, pointer routing,
VoiceOver, appearance changes in live windows or a shipping composition.

Across all four #46 cells the 80 candidate frames per cell had identical
field placements before and after capture and across cells. A and B each
added 14 action-check states. B registered 88 tint overrides in 94 checks
and D registered 76 in 80. A and C registered none. The 40 A images match
QUI-611, both A and B match #42 and #45 and both isolated fresh sets
match #45, all byte for byte.

In the receipts, `first44` and `second44` share host inputs. The labels
`probe` and `plain` identify #46 with and without both diagnostic flags.
Unprefixed cell names in the report table use #46.

## Ordinary build and cleanup

With both flags omitted, all 160 corresponding images including repeats
and references matched the QUI-611 ordinary build byte for byte. Fresh
still differed from main at 9,703 pixels and retained at 8,192. Both
strict reports exited 1 with maximum delta 2. Next and Close checks
passed. The experiment gives no basis for changing the ordinary baseline.

Only synthetic evidence, scripts and receipts remain. Guest copies,
transfers and temporary homes were retired and the owned VM stopped.
Host binaries and build intermediates were retired after checks under
the operation locks. Free space in KiB was 16,809,400 on the host at
the outset, 9,957,672 before final cleanup and 11,069,888 afterward.
Guest readings were 13,034,352 initially and 12,928,408 after the
final disposal. Free space includes concurrent filesystem activity.

## SHA-256 receipts

| Build | Artifact | Digest |
| --- | --- | --- |
| sdk42 | EidosHost archive | `88254c6bf30506f53114f53debddb12c3d39c1ec16f09406d730b1c0505af12b` |
| sdk42 | Swift module | `65ba24e0f22e1769406c1f02bc879f6186153a54f16fbe2691fdd9e886192ee2` |
| sdk42 | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| sdk42 | Combined Rust archive | `9de2e65f0dabb8a77ef9f9e35d438288041d9f982c4d5d4fb0efb507ee32ef32` |
| sdk42 | FindReference | `aad8dbb27da54cdcabc25e6d116e8e0b24e88fecd91e4ca827db2c534dbcb386` |
| sdk42 | FindMounted | `d75546f83197a1acf280cd1055973e1916ec2b83a43e5e109633ea78a3fd761f` |
| first44 | EidosHost archive | `f5bc18353ad923a9789bdbe43605333a7ffc17cabbb136996fb2693b35ef8b50` |
| first44 | Swift module | `ea582cdf3ba7123dbe6a3bb5496f028454317957bc78b02eb49ce19cbe789a1d` |
| first44 | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| first44 | Combined Rust archive | `c07e15b8459d29356a41e07de0b76eb5569325466e4cd388838837d21f89ff90` |
| first44 | FindReference | `e5c50eb7b4b2072fbbebdce63782a4191644bc04a16640b468fce432cfa23c4d` |
| first44 | FindMounted | `74b8ffcd710ddc26037c6e5c239e023507ff04e0fd8c9494215fcb738e964de0` |
| second44 | FindReference | `4e172089c3f8b42bfa9ee2e5139c90ca9c1e99bfb0aa624a9f16e3efdf682dec` |
| second44 | FindMounted | `6979b21ff40bd202a58eb14c2f28ef1f9616396cfa58f0b2cc0f523e2980e44d` |
| sdk45 | EidosHost archive | `8df1c98053fd0eea372c4198d90ca49abb164b564733a9cf2f18ebb9901d6c27` |
| sdk45 | Swift module | `44af07d19b28c8040944a116e6e0ecbc633f317288c8c6ce09e7f0978230ebc3` |
| sdk45 | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| sdk45 | Combined Rust archive | `004cb31e8badff1fa0d3dbb6fed9fb2678a20535e7dcf60214e18cca770ab8a0` |
| sdk45 | FindReference | `f9f96996eedc433b6684e68443102bc8ec149c48529d662845ba1348b59733a6` |
| sdk45 | FindMounted | `1d338c19c722a50d570a76bbab7c5d8902fae21a5ff6dc3a2de0a36a91febd3f` |
| probe | EidosHost archive | `14a144e2cd4c290ce70eb1259f86ed82b794c11d193c7273245a60196f63f043` |
| probe | Swift module | `7477427430de8d1827ad37b402ef474ddabe0b56aa72c47efcfea242fea8c0c3` |
| probe | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| probe | Combined Rust archive | `7e3f1a12edccbd3b0f75f33814b44204ec3b1f1512622d7853f9771718357dd1` |
| probe | FindReference | `0955cf7f0398ed114fbe44f6bd8bd6aabb4586bbebc50ed65f63f505ef9bd90b` |
| probe | FindMounted | `3e3980fef61055892ea70ebada27adbc5800f2c09e64eb616630fb458d552c91` |
| plain | EidosHost archive | `e1b78f2b3bc509225b3580ebfb13dea410fc6335df5c3141feab2cfcae4e1c0c` |
| plain | Swift module | `9b46fa39d55fa888334a7cd02b620df848b11db05938f0159001b68f0a8dc5e7` |
| plain | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| plain | Combined Rust archive | `7e3f1a12edccbd3b0f75f33814b44204ec3b1f1512622d7853f9771718357dd1` |
| plain | FindReference | `3caade85e0511ef7e02e5eac30a91fbe6cddd32d1c02b20459dde879d075cfa9` |
| plain | FindMounted | `ab49e79bd5711485e7740fef41d7ecb1ce8febeac7cf2e5fdde40ab7de369521` |
| All | Fresh required plan | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| All | Retained required plan | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |

| Mode | Plan | First main manifest | Strict paired report |
| --- | --- | --- | --- |
| sdk42-separate | fresh | `09d2af14004db8a4942f067cf80c1d6b1cf0c99efa9c2036d6d49b93621a99f2` | `04fe35221ef50c07785e9853f5eac2b8d3081187b06ecd7243ff5ea04d4e0f74` |
| sdk42-separate | retained | `20ec5701ce28e4f144629057aef410c06c41f9e8cf226b9a361ced89c00915de` | `e7d2888ec9ba1e149c0353fcc5342bb3e933736f6afccaf4d8ec34824f5eebd0` |
| sdk42-tint | fresh | `09d2af14004db8a4942f067cf80c1d6b1cf0c99efa9c2036d6d49b93621a99f2` | `f993a6bb7cd0666c607c590a5c2b8ec8620b7670aa4d39424869eb495632db72` |
| sdk42-tint | retained | `20ec5701ce28e4f144629057aef410c06c41f9e8cf226b9a361ced89c00915de` | `2bb82889dddd3acd2e01c248d7f43f9afd35ed1154ccb3ac7486606ee6691d5b` |
| sdk45-separate | fresh | `c7ca2b6654b02d2d3247f93bed1b921b0e8e47256ad1137b66be38bdcd42a9a6` | `7acb47bd8ea6ab52b1a5510226a0f2b4b252ca7fe5d864a7e76ec175512dc569` |
| sdk45-separate | retained | `5e79020b2a676926d1252104ef0f76f955a41ac70a46db038b9ff7474ea5e8d9` | `15d23ac222cef31ea6288e359f51f67b798e1adb62ff759d5d04803d02f20ec6` |
| sdk45-tint | fresh | `c7ca2b6654b02d2d3247f93bed1b921b0e8e47256ad1137b66be38bdcd42a9a6` | `a76ecad66826d4a80ff4d2b48562e0802893ba826ab8bfd6abbf640c24bbd839` |
| sdk45-tint | retained | `5e79020b2a676926d1252104ef0f76f955a41ac70a46db038b9ff7474ea5e8d9` | `94c838a3a0519d47840b8aa0ff482a2eb8ef96141d701ddf831742b9cefbb73c` |
| sdk45-field | fresh | `c7ca2b6654b02d2d3247f93bed1b921b0e8e47256ad1137b66be38bdcd42a9a6` | `74e2314a1d3600205b9024aff4bfbb0985cbc05ef65b5c503ef201e75a8ecbb9` |
| sdk45-both | fresh | `c7ca2b6654b02d2d3247f93bed1b921b0e8e47256ad1137b66be38bdcd42a9a6` | `e2018c36f6be3ba64b8b63aca44ff9a4349c91bb6de506e5d97989e72bc80613` |
| separate | fresh | `c5943d633dfb66f499fe0190b02cb0d8b6c8280f2866265c80546e05331d69bd` | `23613749eea6aa0f3626ba217a00e20b2fc9c4ee8f42b4bf38c1f860791652cb` |
| separate | retained | `62c8478c779978a5fe1665529f1775881f627077a8e3301abefac904bc4ae52a` | `12af11a655fa60267163163db2fd8e9504e0d41c16481d515f4857ac9de3a0f1` |
| tint | fresh | `c5943d633dfb66f499fe0190b02cb0d8b6c8280f2866265c80546e05331d69bd` | `23f58b1ac437926f9a27023d3617cca69dd8c12f1f17a9b9f4641a229422ac4f` |
| tint | retained | `62c8478c779978a5fe1665529f1775881f627077a8e3301abefac904bc4ae52a` | `724c7a856f8794b7140646f092907fbdc6c08a99aa2765798832396daee155ef` |
| field | fresh | `c5943d633dfb66f499fe0190b02cb0d8b6c8280f2866265c80546e05331d69bd` | `a47e30866008d772df0c5d1b29bc0f02eead3f9d841d3e33cc682d01c14fd0c5` |
| field | retained | `62c8478c779978a5fe1665529f1775881f627077a8e3301abefac904bc4ae52a` | `abfb490e8d888042f33af7695da9c6d2d2ea67c1093577f572daac1140c6301e` |
| both | fresh | `c5943d633dfb66f499fe0190b02cb0d8b6c8280f2866265c80546e05331d69bd` | `9aae093e3fbeeea826bfcc31d0a829bed2d135e4da9567d8c99439ac40c842c6` |
| both | retained | `62c8478c779978a5fe1665529f1775881f627077a8e3301abefac904bc4ae52a` | `cb31b77534b5fa4f6c74c3e6f192119f6f8b3b96580bbddd3f24228621b6dc97` |
| plain | fresh | `bb6c52dfdcc002a5770b1a3f73f5832c3448878bca8cf9f173e2a120234a529a` | `b89552597bb8a73f789a6b3a1db6abab388e9c25a9059200e805a45adf5b6cf7` |
| plain | retained | `0f79c0224a584bdcb3478eac5d6df9598097e4eca070342b8e0c97e1bc5205e6` | `c031c7e1618cc556eb2066845dd99b3b3270e4520e650232065cd5c680ace831` |
