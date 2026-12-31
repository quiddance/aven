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
