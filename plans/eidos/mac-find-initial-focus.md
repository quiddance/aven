# Isolated Mac Find initial focus · QUI-635

**Two independent guest sessions each passed both strict plans.** Every
side repeated exactly and every second cross-comparison agreed with the
first. Each session's 160 raw files matched the corresponding completed
#49 plans, including both references and both candidates.

| Session | Fresh exact | Retained exact | Changed pixels | Maximum delta | Strict exits |
| --- | ---: | ---: | ---: | ---: | --- |
| First | 20/20 | 20/20 | 0 | 0 | 0, 0 |
| Second | 20/20 | 20/20 | 0 | 0 | 0, 0 |

The earlier editor timeouts did not recur. These results apply to the
opt-in diagnostic only. Two sessions cannot rule out intermittent
failure. The previous failed #49 attempts remain recorded separately.

## Focus observations

Each session mounted 40 fresh candidate panels and eight retained
candidate panels across repeats. The collector logged only the phase
and the SDK's text-free focus diagnostics. All 96 requests were armed
at preparation and remained pending immediately after assigning the
hosting view as window content. At that point neither embedded sibling
reported a window yet. At the activation checkpoint both reported
the same active key window for every mount.

| Session | Armed at activation | Accepted at activation | Waited for activation | Waited for attachment | Accepted after checks |
| --- | ---: | ---: | ---: | ---: | ---: |
| First | 44 | 4 | 0 | 0 | 48 |
| Second | 44 | 4 | 2 | 0 | 48 |

The wait columns are flags on accepted mounts, not additional requests.
The two waits confirm the activation branch ran. The attachment wait
branch was not observed. All final readings showed editor ownership,
selection requested, no pending request and no cancellation. Existing
guards independently checked editor identity, unmarked text and actual
selection. Both sessions recorded identical field placements over 80
candidate captures, with 76 visible tint overrides and four fully clipped
magnifiers each.

## Procedure and provenance

1 January 2027. The [previous experiment](mac-find-retained-order.md)
failed to complete both plans in either guest session. This diagnostic
uses the same stack with field below the embedded surface. No changes to
SwiftUI layer order, control text color, selection inheritance, dynamic
tint, panel shadow, refresh, timing or geometry checks.

Build the [Mac collector](../../tools/eidos-find-probe/visual/macos/FindCapture.swift)
at Aven `867126a017eea615a0dc56d63bc8ba6882cc9f33` with
[Eidos #52](https://github.com/quiddance/eidos/blob/dc2bf2e6f597f4e6baba2b611804eeb566628351/scripts/TemplateProbe.md)
`dc2bf2e6f597f4e6baba2b611804eeb566628351`, a direct child of #49.
Use the [QUI-631 procedure](mac-find-order.md) with `--eidos 52`,
`--template-probe` and `AVEN_TEMPLATE_MODE=stack-field-focus`.
Only this mode opts into `waitForInitialFocus: true` on the tracked
isolated input. It holds an existing focus request for both siblings to
share an active key window. The collector neither issues a replacement
request nor extends the shared five-second deadline.

For each independent hidden Tart aven-test session, disable audio and
clipboard sharing and run the same two signed binaries in separate
temporary homes. Each plan captures main, candidate, candidate repeat
and main repeat. Pin that plan's first main manifest in the unmodified
strict checker. Verify required plans and main image bytes against
QUI-585 at main `f7c1719f5ca0eaa73bad3e78508799debf6a30ec`.
No masks, threshold changes, baseline promotion, E2E or browser launch.
This diagnostic does not exercise physical input, assistive technology
or the ordinary build.

Guest stages and temporary homes, host transfers and generated builds
were retired after verification. Both owned guest sessions stopped.
Free space in KiB went from 9,975,564 to 8,572,748 on the shared host
and from 12,928,900 to 12,898,092 across guest sessions.
The receipt prefix `first-` identifies session one.

## SHA-256 receipts

| Build | Artifact | Digest |
| --- | --- | --- |
| probe | EidosHost archive | `72432da0fc92cf71e2eed44c82a84362f1391b432fdc928ced5814f2ee947a17` |
| probe | Swift module | `0b4f76d1d347f5b96eb16ebee3ec589fc7d8d92e4cf61a9a700b002b5eba79c5` |
| probe | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| probe | Combined Rust archive | `b1d36417808a2d7ad5eaa8f2167bd72e7484a914c875650de7887d666e02f676` |
| probe | FindReference | `141e4028a9f6f2b59f122dccb3069a94a0681936375b5c8f0bcd209f7bdfbc24` |
| probe | FindMounted | `056b884a9d93576e1bd7560b9575a24a746c468b61c70acc514a4dd6ac4950d5` |
| All | Fresh required plan | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| All | Retained required plan | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |

| Mode | Plan | First main manifest | Strict paired report |
| --- | --- | --- | --- |
| first-stack-field-focus | fresh | `104d27b650124ab8d6d0ebcd7e8f9c5149462303467173d906825bcac2548262` | `5cc4354860150d9ad3c9b66eefdf83cfa05792ac89edccb024382ba99b9a9f41` |
| first-stack-field-focus | retained | `000edaebf83851df05d832af408e06894098410ace5cdf0987623d70bb8f248e` | `f2baf4e2f4dfd132d9d81d39e5f980b98bb867e94baf3a9afda537ca38eac7cb` |
| stack-field-focus | fresh | `6aaa0f2ef137c430deb7d842f5a0312e01029f421c70148c6c7dc14920e17f33` | `a419ce17eaa811c3238b7273c5efaac7bdbe9a23c5a31d8554f00caafca879a2` |
| stack-field-focus | retained | `0b8f3a8529d36826dc187959d1510791b603a2101fc2970e977334bba6586087` | `2bf5fcc2e1a13eabadff55c3b5c8cf15acb455f836c3719a3dcf0794290562b2` |

Guest log SHA-256 values in session order

- `2af3cb66b72dfc9622ed3c4ded21a473caf3c5e8bdbaffc496e453e9bdd0dd66`
- `f2ba3c374ac9713289458690f0884b05b856d8583e603d38954f07cb93ab0601`
