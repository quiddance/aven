# Hidden WinUI download rows · QUI-586

[DownloadHost.cpp](DownloadHost.cpp) mounts one fresh 360 × 400 DIP root
per choice in a hidden WinUI window. Each playback root receives the first line of
the [shared synthetic fixtures](../../../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl)
and then a zero-byte clear. The first five roots within each process invoke
Pause and Cancel on Example.txt, Resume and Cancel on Résumé.pdf and
Resume on Interrupted.zip. Completed and cancelled playback fixtures have no controls.

Each mount checks row titles and statuses in order, including the active
count and unknown size. The two progress bars are determinate with a unit
range. The measured 25% bar exposes its name outside Raw view. The paused
unknown bar has value 0.28 and Raw accessibility view. This is a stationary
decorative segment. It does not indicate 28% transfer completion.

The fixture checks button names, tooltips, font family, decorative glyph
codes and order. A native automation peer invokes each choice. All buttons
must become disabled immediately. The root clears before delivery of the
one expected callback with the original window, token, row and action.
The test checks the empty tree again before disposal. No browser, service,
download, file operation or native authorization runs. It cannot establish
visible layout, rendered font fidelity, screen reader behavior, animation,
keyboard interaction or live transfer behavior.

## Reproduction

Follow the [Settings cross-build](README.md#cross-build) using the archive
with both [download factories](../DownloadProbe.h), `.local/download-win`, `DownloadHost.cpp` and
`DownloadHost.exe`. Immediately before the two compile calls insert

```python
import subprocess

fixtures = root / "platforms/desktop/download-view/tests/fixtures"
subprocess.run([sys.executable, "-B", source.parent / "download_frames.py", fixtures, out], check=True)
includes.insert(0, out)
```

Stage the executable with the same 53 verified app-local runtime files
and the [approved icon font and license](../../../../assets/icons/README.md)
as AvenIcons.ttf and AvenIcons-LICENSE.txt. In the isolated ARM64 guest
launch without arguments, activation or console. Expect exit 0, empty
stdout, the dispatcher startup line and both results on stderr.

```text
WinUI STA ready
PASS: WinUI Library Reveal, scoped delivery and clear
PASS: WinUI download rows, progress, scoped controls and clear
```

## Evidence · 31 December 2026

Based on Aven `d16efae1` [shared view](../../../../platforms/desktop/download-view/src/lib.rs),
its [owner contract](../../../../plans/eidos/download-owner.md), the WinFixture.h
hidden host and Eidos #30 Windows controls. The Mac cross-built source
`70f308a38d3ec52028239133dab6f1daa7a03d71` including factory `c1a1cc8f`
with Eidos `d84dfb3d28c3e7cc82c2e0981520506b98865706`.

| Input | SHA-256 |
| --- | --- |
| Synthetic JSONL | `8ed6e92b6ad7db87633d084bde22b7be5ade59f46af47b7425db8dc2ca8eb246` |
| Windows archive | `c31906f334c34518f9671dc49c935e628278bdab093a4852b903e2e0284af6e5` |
| DownloadHost.exe | `9278618bdae55fb76a6e7cb644a27906adb39f1c6f6ac16e7f5e29abbf157880` |

Two separate guest runs verified the executable, runtime, font and license,
emitted PASS, returned zero and produced no stdout. The runner checked
process exit and retired both temporary guest copies and the host transfer.

## Library Reveal · QUI-851

On 2 January 2027 UTC, two hidden ARM64 guest runs of Aven `13a93130`
with Eidos `20a9906b` passed the sequence above. The sixth root
receives the [Reveal marker](../../README.md#download-protocol)
instead of the JSONL line. Check Show Row 0 in File Explorer and
Actions for Row 0 in order with their tooltips and decorative glyphs.
Invoke Reveal and require both controls to disable before clear.
Only the scoped Reveal proposal can arrive. No menu is presented.

Probe SHA-256 `abbeddc2777af41810b464c6d90204f5a993f35c210c5b4eba22c2056933edf2`.
Archive SHA-256 `73acc3dd4c8a9cce1ba6da5c27783f4f928e6263f06764ebd312280419650c66`.

## Library results · QUI-857

On 2 January 2027 UTC, two hidden Windows ARM64 runs of `5a620a63`
with Eidos `20a9906b` passed. The [two Library roots](../../README.md#download-protocol)
use the same verified runtime, font and license as playback and Reveal.
Check the input value, Filter Downloads, Clear Search visibility,
level-two Today heading and polite empty title. Require the same field
and filter across the change to No Matches. Both roots must withdraw
all controls without sending actions. Each run also prints the following line.

```text
PASS: WinUI Library filter, day, empty states and clear
```

Probe SHA-256 `17b3b9efe2a9197cf873b0e64a47e54984a9ca5a56e030f228c9d742ec2df5f9`.
Archive SHA-256 `68e3ae7051379dc1076b7d70fe0e4eed08f2d3997889d88fad5aeba19a069161`.
