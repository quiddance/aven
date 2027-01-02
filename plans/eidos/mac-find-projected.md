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

## Results · 1 January 2027

Both independent sessions passed every check. Each session had 20 exact
fresh and 20 exact retained frames. Both sides repeated exactly, including
the second cross-comparison. No pixels changed and the maximum channel
delta was zero. All 160 raw files per session also matched QUI-635.
The field aligned on all 80 candidate captures per session, including
76 tinted magnifiers and four fully clipped cases.

Aven main `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` and candidate
`378f264cc4b2e67df6c5873332777543e5b0f507` were built on the host.
The offline Cargo build used two jobs, no incremental compilation and
no debug symbols. Both guest sessions stopped and temporary copies were
retired. These synthetic results do not cover live browser routing,
physical input, accessibility traversal or other SDK revisions.

### SHA-256 receipts

| Artifact | Digest |
| --- | --- |
| libEidosHost.a | `1e362e9bcd6d5c7c352a83aa9574e127ac4293651efd16bb9f90968e40943b6e` |
| EidosHost.swiftmodule | `1d64d7033afc3deeb70f0741c7270b07a38d53d702bd60e158e7f6e55fbf164b` |
| eidos_ui.h | `a0da6810a1b690b83bfe881d5861d31105aa3fc02eaecb7e54b26cd45fdcda58` |
| libaven_combined_probe.a | `6224ada9246e42aff1de0349ff602ee1aee7be59ed77de94aaa63f5479132c4b` |
| FindReference | `b2d909fe6d344a7d0b576fd132eb12a63e2058be466db045c85d87f0d31f01fb` |
| FindMounted | `25e7b10b37b2133fc00c79d9ef1a1ac9f17fcb281c67500d6a51ce2fdbf67779` |

| Session | Plan | First main manifest | Strict report |
| --- | --- | --- | --- |
| first | fresh | `dd931ae512b9b7b1b2e94c28942c02bd070e1fdc0209c7d9ce917a9821555708` | `5558a7182dde99bbca95abd26cf298014e7d8501101458b2245832b8e7d9d3ab` |
| first | retained | `4b5dc55c59e5aeb29bf57d9a01f48f00ad8eb4906657afa4049833b83a1b3b15` | `a5fa0932baba9984167a46a75c6ce483c60f9cbc1c7e6f663cdcde47945e150c` |
| second | fresh | `f9b19ce6783678bb16537a7dde3379324b99a5054e0271b6031e674f99537b34` | `ffedf2c1f802c1385db51d4f6b542ed403a26243fa749a97985aa65a3185c31c` |
| second | retained | `110686309eb2b7426671475571ff238791d504f3ddfc2ceac457f6dd2197f5d8` | `d515719f07de087d914906c5ffb616decc830318f87ff116fa5b9b7a871f3df5` |

## Public Mac field candidate · QUI-755

On 1 January 2027 UTC, [Eidos #61](https://github.com/quiddance/eidos/pull/61)
at `f5a4bf3bf48de78ecbab3ba01a651f9bea5aad5f` passed the same fresh and
retained Find plans against main `dbcc41058644399a277b1ed6dd0a672e1af7a5a9`.
Use Aven collector `bea2b27126a01705d69f4b852147522af629fa1c` and the
five features above with `--eidos 61`. The ordinary host uses the
projected field, layered artwork and SwiftUI count. Omit all template
diagnostic options. The reference reused the clean main build inputs
from [QUI-751](desktop-snapshots.md#ordinary-find-controls-on-eidos-58--qui-751)
and was relinked for this collector.

Each of two separate hidden macOS 26.6.2 ARM64 guest sessions used
100% scale, en-US, normal contrast and motion. Both sessions returned
20/20 fresh and 20/20 retained exact matches, with zero pixel differences
for each cross comparison and each repeat. All 320 raw captures also
matched their corresponding QUI-751 native references byte for byte.
Both sessions stopped and retired the temporary copies.

This result qualifies the combination above for the tested panels.
The ordinary #58 failures stand. No pinned dependency, snapshot, threshold,
production route or E2E changed. Physical input, real browser focus changes,
accessibility, transitions and the Windows differences remain open.

| Input | SHA-256 |
| --- | --- |
| Relinked native reference | `6687eaf1d05a1c90dfe96ac1b0e8a13c39998822a9497c80ba5e86f6392da201` |
| Projected candidate | `ca60409e72f75112d7ae0c60fc4903854828ba2fb6b5ebab2453fc7042590394` |
| First fresh reference manifest | `7eb95bc7b61c2783ac0d368623995da9228320aa20f5d9dd3563291ea4b739ff` |
| First retained reference manifest | `d88f3d581ae5902ca3a6eca75e7cf0a0d11a69c39e887243aec3a10d45ded731` |
| Second fresh reference manifest | `1866c4aae421ceba873d06f11c5c3e2da39bb4c64afe8f077236d87ecd6e969a` |
| Second retained reference manifest | `7e344217281058322e96809e8eccd5af7304d4605bdcc83461bb8b7aeae048de` |

## Current main and merged Eidos source · QUI-755

On 2 January 2027 two independent hidden Mac sessions compared main
`618b8344def7f90cd7be7226a0ccc1ff1b4c07ba` with draft
`511a9ee0a12ff6be8c5609630dbc00743bc9b6ad`. Rebuild the native
reference and projected candidate with the public field configuration
above. The tested `f5a4bf3b` and [merged #61](https://github.com/quiddance/eidos/pull/61)
at `ce3c7a2b74a62684559bd1bfd017007b98723668` have the same source tree
`de22e62261e55e0ea5f976e6a7014bcd4bc12308`.

Each session compared 20 fresh and 20 retained states, in the order
main, candidate, candidate repeat, main repeat. Both cross comparisons
and both repeat comparisons matched exactly in each plan. Zero pixels
changed and the maximum channel delta was zero. All 320 raw frames
matched their counterparts from the prior public field run. The original
plans and baseline policy are unchanged. The guest copies were retired
and both sessions stopped. This covers synthetic Find panels only. The
browser host, physical input, screen readers and transitions need their
own checks.

| Artifact | SHA-256 |
| --- | --- |
| FindReference | `d6d884f461b072fc53a57c2f05e98e1a24759fd376834a6734c014c3a37cec3e` |
| FindMounted | `e05a8387f9a7a38c8ff423059122e59e400d03f349358b693bd4546348f8d536` |
| First fresh report | `7b6bbfd40e7c193369791ae6ee0265697c319d08f64005a3cb640e2fd1c519f1` |
| First retained report | `8a940783deeb23e2764327735f6042faa5beab42a5f0487145c446dc07b26644` |
| Second fresh report | `bab6716f82983664824312663c5c4d4b8eb45b7a6c2fc3a371143d43d695b7af` |
| Second retained report | `cd9991569ac22ef8115fd6471d60a5a4764da09d099300ef58e9bc59bea0a5d3` |
