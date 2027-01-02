# Mac Find text color and overlay order · QUI-631

**Magnifier first matched all 20 fresh states and 18 of 20 retained
states.** Only the retained 360-point long-count panels differed from
main. The remaining 33 pixels differed by one channel level. This is
a diagnostic result, with no baseline promotion or shipping changes.

| Mode | Fresh different pixels | Fresh exact states | Retained different pixels | Retained exact states |
| --- | ---: | ---: | ---: | ---: |
| both (QUI-616 D control) | 822 | 0 | 401 | 2 |
| ink | 408 | 0 | 401 | 2 |
| icon-first | 0 | 20 | 33 | 18 |
| field-first | 408 | 0 | 401 | 2 |

- All 40 D images matched #46. Switching to control text color resolved
  exactly 414 pixels across four unfocused panels, 135 per light panel
  and 72 per dark panel. No focused or retained image changed.
- Separating the magnifier from the other templates with the field
  still first changed zero pixels. With the same number of layers,
  moving the magnifier below the field resolved 408 fresh and 368
  retained pixels. Of these 776 pixels, 774 were in the visible
  magnifier columns 12–27 and two in the following gap.
- These steps introduced no differences, changed no still-different
  pixels and left alpha unchanged. Each side repeated exactly and
  every second cross-comparison agreed with the first. Only the
  icon-first fresh report exited 0. All other diagnostic reports
  exited 1. The largest absolute channel difference was 2 for the
  other fresh comparisons and 1 for all retained comparisons.

## Remaining difference

In raw zero-based coordinates the six light pixels span x = 66–78,
y = 17–24 and the 27 dark pixels span x = 63–80, y = 16–24.
All three RGB channels moved together, up one level at 15 pixels
and down one at 18. These coordinates straddle the narrow field's
right edge. The 360 long field measured (35, 12, 34, 16). Both
collapsed 276 long states matched. Test the interaction of the
field's trailing edge and the leading count glyphs with the same
order and count data next. Position alone cannot assign the cause
to either layer.

All four modes had identical field placements before and after each
capture and across modes. Each mode verified 76 visible magnifier
tint overrides and four clipped cases over the two runs. The three
button mirrors remained visible. The synthetic controls retain the
selection and focus checks but omit the separate button action tests,
which run on the ordinary build.

## Reproduction and limits

31 December 2026 – 1 January 2027. The
[standalone native comparison](mac-find-native.md) motivated this
[QUI-616 follow-up](mac-find-composition.md). Aven `230592fe` plus
[collector](../../tools/eidos-find-probe/visual/macos/FindCapture.swift)
revision `249159ce83377e2b0dcea3200420bcd0da2db73d`.
Main `f7c1719f5ca0eaa73bad3e78508799debf6a30ec`.
[Eidos #49](https://github.com/quiddance/eidos/blob/9fa663ccb6de04ea0e7721f664c6a8294d2a5bda/scripts/TemplateProbe.md)
`9fa663ccb6de04ea0e7721f664c6a8294d2a5bda`.

Follow the [Mac procedure](../../tools/eidos-find-probe/visual/macos/README.md).
Build the combined debug ARM64 archive offline and locked with
`aven-find-probe/apple-submit-selection,aven-find-probe/button-feedback,aven-find-probe/windows-accelerator,localized-counts,macos-swiftui-count`.
Use `--eidos 49`, compiling EidosHost with `-D EIDOS_COMPOSITION_PROBE`
and linking with `--template-probe` for the four diagnostic modes only.
The ordinary build omits both flags and the environment variable.
All diagnostic modes use the same signed executable, tracked isolated
field, inherited selection foreground, dynamic magnifier tint and shadow.
Read each overlay sequence from bottom to top.

| AVEN_TEMPLATE_MODE | Field color | Overlays |
| --- | --- | --- |
| both | Label | Field, all templates |
| ink | Control text | Field, all templates |
| icon-first | Control text | Magnifier, field, remaining templates |
| field-first | Control text | Field, magnifier, remaining templates |

Require the identical field and native editor across retained changes.
Check key window, focus, unmarked text, geometry, actual selection,
selection foreground inheritance and SDK control-color state. Check each
visible glyph and tint before accepting a frame. A fully clipped
magnifier has no mirror or override. No SwiftUI-primary override.
Use a fresh fixture per mode, appearance and width, retaining only
within the prescribed journey. Capture main, candidate, candidate repeat
and main repeat in separate temporary homes per plan in hidden Tart
aven-test with audio and clipboard sharing off. Check required plans and
main pixels against QUI-585. Pin the first main manifest per plan in the
unchanged strict paired checker. No changed thresholds, masking, baseline
promotion, browser launch or E2E. This diagnostic does not qualify real
input, accessibility or a production renderer.

## Ordinary build and cleanup

All 160 ordinary images, including references and repeats, matched the
ordinary #46 run exactly. Both reports exited 1 with maximum delta 2
and 20 differing states each. Fresh differed at 9,703 pixels and retained
at 8,192. Next and Close action checks passed. The diagnostic gain does
not carry over when the probe flags are absent.

Host executables, compilation scratch, guest stages and transfers were
retired and the guest stopped. Only evidence and receipts remain.
Free KiB on the shared host went from 9,794,684 to 11,101,324 over the
investigation and from 9,633,848 to 11,101,324 during final cleanup.
Guest readings went from 12,980,212 to 12,965,952.

## SHA-256 receipts

| Build | Artifact | Digest |
| --- | --- | --- |
| probe | EidosHost archive | `b10507b336b9bcb87111dbf97affeb9e6bcb3ce58e263a50cc5dc32363add7b1` |
| probe | Swift module | `9057fda58df222270aa47db47f96c6ddc8948943c157078df55c586f20c30eb5` |
| probe | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| probe | Combined Rust archive | `8a2beb197d93563806ba880cfbfeaee813d94cbe77ede9869f83b6a7cb2f96f4` |
| probe | FindReference | `dee4841430e46c5292f3dd47f2602714aea2f520122921480501d0f7591dc96c` |
| probe | FindMounted | `38ccedbd6ef15bba47faa0a3a29417977efdb25c7844746186cc47bf68e19454` |
| plain | EidosHost archive | `907d7af927d25ef5564f62dbfe7ee74993d84d00e5cd8d21ae5fbde8618fabfa` |
| plain | Swift module | `9b46fa39d55fa888334a7cd02b620df848b11db05938f0159001b68f0a8dc5e7` |
| plain | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| plain | Combined Rust archive | `8a2beb197d93563806ba880cfbfeaee813d94cbe77ede9869f83b6a7cb2f96f4` |
| plain | FindReference | `67c58ed4bdaa57292d0e5cd5a71143de10542c9838a203b4ae650a1f5bce83ff` |
| plain | FindMounted | `5d85459891fd7cb7af2e325cc3a493121f47a39b73396fea18b7422de1601337` |
| All | Fresh required plan | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| All | Retained required plan | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |

| Mode | Plan | First main manifest | Strict paired report |
| --- | --- | --- | --- |
| both | fresh | `fa7dda2b33c6cebb9452aff96931165b18304d00e4b9c8dcb73a9ffa0b8d9cbe` | `176236d902c6305ddfc1f4ea6aea66bc4589289f7187d1bdeb46594cb7dbd2a5` |
| both | retained | `80471099b46baa0917217e8d4b6a3e548c707f3312b67aba4dd00da48d0f8a87` | `79cfd3ef087edc052d352f0b7b14b080d87bea037727a10ee369e07a5e052141` |
| ink | fresh | `fa7dda2b33c6cebb9452aff96931165b18304d00e4b9c8dcb73a9ffa0b8d9cbe` | `7e3a0c1ffa2ef95f7f08dd3d66f43a5ffab46fa9360d5f080f97781c89a8f9e4` |
| ink | retained | `80471099b46baa0917217e8d4b6a3e548c707f3312b67aba4dd00da48d0f8a87` | `79cfd3ef087edc052d352f0b7b14b080d87bea037727a10ee369e07a5e052141` |
| icon-first | fresh | `fa7dda2b33c6cebb9452aff96931165b18304d00e4b9c8dcb73a9ffa0b8d9cbe` | `854543fb9e7597021ed7400c164f281245cd5f400295a1da9acdc50452537959` |
| icon-first | retained | `80471099b46baa0917217e8d4b6a3e548c707f3312b67aba4dd00da48d0f8a87` | `2aec4b61e47e63cd4ec7109a9cc571ae0eaa7d3b4db2949dcade53b7c4da40c5` |
| field-first | fresh | `fa7dda2b33c6cebb9452aff96931165b18304d00e4b9c8dcb73a9ffa0b8d9cbe` | `7e3a0c1ffa2ef95f7f08dd3d66f43a5ffab46fa9360d5f080f97781c89a8f9e4` |
| field-first | retained | `80471099b46baa0917217e8d4b6a3e548c707f3312b67aba4dd00da48d0f8a87` | `79cfd3ef087edc052d352f0b7b14b080d87bea037727a10ee369e07a5e052141` |
| plain | fresh | `f3188db230e3a7f7b321d7aa663d2fd0f82b4afc728843fb66059300ed247fb5` | `a26fdd7b5bbf565249c72a9925ca98b7d8b7c083c96fea56e73117c20a68fe1a` |
| plain | retained | `869b7c62e837397f339f6db059dde86699da7a47ac74109a2356bf520dfcebb7` | `2a61620f3d480add5aa2cb211754e3731efa5886a4bd1d12ddd0ad4b7bab3e7e` |
