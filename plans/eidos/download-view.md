# QUI-584 · Download rows

[DownloadView](../../platforms/desktop/download-view/src/lib.rs) is an
inactive presentation of synthetic rows. It has no file, profile, browser,
engine or network access. It does not implement selection, menus, file
activation, preview, search, history, thumbnails or the aggregate indicator.

## Owner contract

Mount once per window and host. Only accept trusted Swift projections
matching the [Windows and Mac examples](../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl)
at `6a5955c0`. The owner controls eligibility, ordering, formatted display
strings and the list of available actions. It must exclude private records,
paths and URLs. Never log frames or intents. Each complete v1 JSON object
is at most 1 MiB. Use canonical uppercase UUIDs and unique row identities.
All text must be nonblank without control characters. Supply a fraction
in [0, 1] only for measured running rows. Omit it for unknown or inactive
transfers. An empty actions array presents no controls.

Supply a positive increasing revision and positive selection lifetime outside
the frame. Increase the lifetime on selection replacement and after a
zero-byte clear. Keep row identities stable within a selection. Rejection
removes the rows and revokes the prior actions. Use a new revision and
fresh token on retry. A row with unchanged title and identity retains its
progress control while running. Every revision replaces the clickable nodes
so a queued click cannot act on a new token. The first choice disables all
controls for that revision before handing the host the revision, lifetime and
ASCII `1|WINDOW|TOKEN|ROW|ACTION` with action `pause`, `resume` or `cancel`.
Swift must revalidate the current scope and record before acting.
Refresh or clear after every attempt, including delivery failures,
rejections and no-ops. A paused transfer might produce no new event.
At execution, verify the panel is still open and the foreground owner
can act on it. Check held presses and focus during rapid updates. Drop the
mount on teardown. Swift must never reuse a token. Rust retains only the latest token to
detect consecutive reuse. Older frames are rejected by revision, and Swift
checks the active token and stamp before returning any target. This bounds
memory during frequent updates. The stream check submits 36,000 refreshes,
equivalent to one hour at the Windows 100 ms update interval.

## Source and verification

Reviewed Aven `d00acba1` on 31 December 2026. Both hosts show title and
secondary status above running progress, with controls to the right.

- [Mac](../../platforms/macos/Sources/AvenUI/DownloadViews.swift) shows a
  single playback action on hover. Feed native hover changes with the current
  lifetime and row ID, or clear hover on exit. The existing interrupted,
  resumable case uses a play icon and resume intent but can say “Pause
  Download” because the label depends on paused state. Preserve that
  discrepancy for owner review. Use the regular row title style here.
- [WinUI](../../platforms/windows/WinUI/DownloadViews.h) places playback
  before optional Cancel. Unknown progress is decorative and animates
  only when Pause is present and the host animation signal permits.
  When animation stops, the decorative control holds a 28% segment.
  This visual placeholder never becomes a measured value in the model.
  Measured progress remains accessible. The host supplies the current
  motion setting, including changes while mounted.

Verify the existing [Aven catalog](../../assets/icons/catalog.json) before
mounting. Register Mac play.fill and pause.fill templates. Windows uses
the existing [shared font](../../platforms/windows/WinUI/SidebarStyle.h)
aliases E768, E769 and E711. Drop the host if these become unavailable.
No new assets or fallback icons. Use the clean sibling
[Eidos #30](https://github.com/quiddance/eidos/tree/d84dfb3d28c3e7cc82c2e0981520506b98865706)
for native progress options.

[Eight headless tests](../../platforms/desktop/download-view/tests/controls.rs)
cover both layouts, motion changes, known and unknown progress, stale and
disabled clicks, refresh, replacement, replay, missing resources, malformed
input and retirement. These commands passed from the crate on the Mac host.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```

## Isolated native checks · QUI-586

On 31 December 2026, the [named factory](../../tools/eidos-settings-probe/README.md#download-protocol)
at `c1a1cc8f` passed ten archive tests including two download tests.
The Mac host built both ARM64 consumers against Eidos #30. Neither
consumer connects to a browser, download manager or file action.

- The [Mac guest](../../tools/eidos-settings-probe/native/Download.md)
  showed one playback control in the simulated hover state. Its play
  image, Pause tooltip and Pause Download name preserved the discrepancy.
  Only one scoped resume survived clear, duplicate and detached clicks.
- Two [Windows guest runs](../../tools/eidos-settings-probe/native/windows/download.md)
  each checked five named choices, ordering, tooltips, glyph properties,
  a measured 25% value and a stationary decorative segment for unknown
  size. Each choice disabled the controls and delivered its original
  scoped reply after clear.

These checks exercise control properties and synthetic invocation.
Compare pixels against main and verify compact rows, actual pointer
tracking, focus through refresh, native motion, assistive announcements
and live authorization before activation.
