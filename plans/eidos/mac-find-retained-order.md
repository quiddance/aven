# Mac Find field and count stacking · QUI-635

**Neither field-first stack session completed both plans.** Each plan
independently matched main exactly in one session and failed the initial
editor guard in the other. Keep the two sessions separate. This is a
rendering result with an unresolved startup failure.

| Session | Mode | Fresh | Retained |
| --- | --- | --- | --- |
| 1 | stack-count | 20 exact, exit 0 | 18 exact, 33 pixels different, exit 1 |
| 1 | stack-field | Initial editor timeout | 20 exact, exit 0 |
| 1 | icon-first | 20 exact, exit 0 | 18 exact, 33 pixels different, exit 1 |
| 2 | stack-field | 20 exact, exit 0 | Initial editor timeout |

Each completed strict report covers 20 states and 254,400 pixels.
Main and candidate each repeated exactly. The second cross-comparison
reproduced the first. The receipt label `initial-stack-field` denotes
session 1 and `stack-field` denotes session 2. No frames were taken
from a rejected plan.

## Measured differences

Both the same-binary overlay control and the stack with the embedded
surface first reproduced all 40 [QUI-631](mac-find-order.md) images
exactly. The two controls also produced identical strict paired reports.
Their only differences from main were on retained 360-point long-count
panels. The field was at (35, 12, 34, 16).

| Appearance | Unequal pixels | Zero-based x | Zero-based y | RGB +1 | RGB −1 |
| --- | ---: | --- | --- | ---: | ---: |
| Light | 6 | 66–78 | 17–24 | 1 | 5 |
| Dark | 27 | 63–80 | 16–24 | 14 | 13 |

Putting the field below the embedded surface resolved all 33. No new
pixels differed, alpha stayed equal, and both collapsed 276-point
long-count states remained exact. The result supports an effect of
relative drawing order in this fixture. It does not determine which
native layer produces each channel difference.

Both completed stack-field plans had the same measured placements as
their corresponding controls before and after capture. The retained
success verified 36 visible magnifier overrides and four clipped cases
across the two candidate runs. The fresh success verified 40 overrides.

## Initial editor failures

The first failure was light 360 empty. The second was light 360 initial.
Both followed completion of the plan's first main capture. Both occurred
on the first candidate panel at a fitted width of 360 points, before any
selection adjustment or pixel sample. The collector had passed key-window
and application activation checks and found a single query field in the
hosting view. It did not observe a first-responder text view containing
the expected empty text by the five-second deadline shared with activation.

The logs cannot distinguish focus loss, editor availability and unexpected
initial contents. They do not report how much of the deadline activation
used. Before another retry, trace activation, attachment, responder
ownership and the empty-value predicate without logging query text. No
forced focus, timing extension or fallback was applied.

| Rejected log | SHA-256 |
| --- | --- |
| Session 1 fresh | `532a0fc8a5d372f122ac87d64b56b7cddcd111c531ad683a0eff9eab7699214a` |
| Session 2 retained | `576ddb4bc2c4823735e31e650edfd69d1a8d8cb1995e76e06c5813e0cc360147` |

## Method

1 January 2027. Same [Mac collector](../../tools/eidos-find-probe/visual/macos/FindCapture.swift)
and [QUI-631 procedure](mac-find-order.md) with Aven
`87911f8e8c86d8000211cb21018ed123b051f8ca` against strict main
`f7c1719f5ca0eaa73bad3e78508799debf6a30ec`. Eidos #49
`9fa663ccb6de04ea0e7721f664c6a8294d2a5bda` supplied the opt-in
diagnostic templates and isolated input. Use the same probe-enabled
arm64 host, combined features and `--eidos 49 --template-probe`.
Only `AVEN_TEMPLATE_MODE` varies within this signed executable.

- `icon-first` repeats the QUI-631 overlay chain in the new binary.
- Both `stack-count` and `stack-field` use a SwiftUI ZStack at the fitted
  width and 40 points high. The magnifier is at z-index 0 and the
  remaining template partition at 3. Only indices 1 and 2 swap.
  In `stack-count` the embedded surface draws below the field.
  In `stack-field` the field draws below the embedded surface.
  The surface includes the count. This does not separately move a
  single text label.

Keep dynamic tint, control text color, inherited selection foreground,
alignment, focus checks, original panel shadow, clock and required
plans unchanged. Capture fresh and retained main, candidate, candidate
repeat and main repeat in distinct temporary homes inside hidden Tart
aven-test with audio and clipboard off. Verify the original main pixels
against QUI-585 and run the strict paired checker with the first main
manifest pinned for each plan. Use full unmasked four-byte pixel
comparisons with no thresholds. No baseline promotion, E2E or browser
launch. This experiment does not establish physical input, VoiceOver
or production rendering parity.

The guest stages and transfers were retired and both owned sessions
stopped. The failed logs and synthetic evidence remain. Host outputs
were retired after checking receipts, locks and open files. Free space
in KiB went from 10,618,912 to 10,776,380 on the shared host and from
12,976,824 to 12,942,964 across guest sessions.

## SHA-256 receipts

| Build | Artifact | Digest |
| --- | --- | --- |
| probe | EidosHost archive | `fe907b7168d9c0e9a10560530a17945793dc390e0b796abea62f8c7f35a23ede` |
| probe | Swift module | `9057fda58df222270aa47db47f96c6ddc8948943c157078df55c586f20c30eb5` |
| probe | Eidos header | `cc7023a27c1b20eae9f42d718c9daf6573de229efa9ad42f98cb2a727da38a1c` |
| probe | Combined Rust archive | `5808150715d43d63d9e0885a502e620f13899b0a99b63071567d1ad78bfcad88` |
| probe | FindReference | `334cb3a3b64b2626eba52644defe777ea8d327fc9538c77572a04beaa922c781` |
| probe | FindMounted | `88902d5a0565a7df35dc530bca2d991b362640bbdbc193b9c39160cce9241312` |
| All | Fresh required plan | `8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763` |
| All | Retained required plan | `fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734` |

| Mode | Plan | First main manifest | Strict paired report |
| --- | --- | --- | --- |
| icon-first | fresh | `942dcf64662f9ae0da6e4abe305b6cf2a9d7f7961a288da8ce4f377c45ca2f8e` | `7fc6245a1fdd09848769b0d382754ea34149e486343007fbf5b9d10df6020d72` |
| icon-first | retained | `5d140bdb421528306a981f4bbe864044bc578ee29e15f3a92d1e218775e8eed1` | `f7ff6fe646dbc28aa427d2287e73e35cb163c29429b9d3f3ba3114c0a4aa3c9a` |
| stack-count | fresh | `942dcf64662f9ae0da6e4abe305b6cf2a9d7f7961a288da8ce4f377c45ca2f8e` | `7fc6245a1fdd09848769b0d382754ea34149e486343007fbf5b9d10df6020d72` |
| stack-count | retained | `5d140bdb421528306a981f4bbe864044bc578ee29e15f3a92d1e218775e8eed1` | `f7ff6fe646dbc28aa427d2287e73e35cb163c29429b9d3f3ba3114c0a4aa3c9a` |
| initial-stack-field | retained | `5d140bdb421528306a981f4bbe864044bc578ee29e15f3a92d1e218775e8eed1` | `06b86d4c2e7d43343403aa736777ad41ea7673bbbc41df183608055ea64f695b` |
| stack-field | fresh | `b0592e07263ff4c8fb105e32ecd60d1aad4f3d787dc9dc5c7e7a7619a8a0b4ba` | `d9c7fb75df193470221c2c2d19873aba5769238740d6c24c8158ff0ea54ee43f` |
