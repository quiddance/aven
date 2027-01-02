# Windows Find in an attached popup · QUI-642

The [reference ink study](windows-find-ink.md) isolated differences in
when an already mounted empty editor receives its first text. The
[retained control](windows-find-focus.md) kept its text across theme changes.
Both removed the native panel from its popup. This opt-in diagnostic asks
whether those observations transfer to the actual popup attachment.

## Setup

Use the [QUI-619 Mac cross-build](windows-find-focus.md) with the same five
features, locked offline Windows ARM64 archive, [Eidos #54](https://github.com/quiddance/eidos/pull/54), debug info off
and incremental compilation disabled. Add `--attached` to the
[builder](../../tools/eidos-find-probe/visual/windows/build.py). Only this
build generates a [separate client](../../tools/eidos-find-probe/visual/windows/attached.py)
from the digest-pinned collector. Require `--eidos 54` for this variant.
It accepts `--environment` and the
following two setups with `-main` or `-candidate` appended.

| Setup | First light | Dark | Return to light |
| --- | --- | --- | --- |
| `--popup` | Seed alpha | Retain alpha | Retain alpha |
| `--popup-query` | Empty | First alpha immediately after palette change | End |

The [attachment helper](../../tools/eidos-find-probe/visual/windows/Attached.h)
uses [PageFindBar.Show](../../platforms/windows/WinUI/PageFindBar.h)
with focus off and inert search and dismiss callbacks. The candidate
attaches the existing shared panel to an equivalently configured popup.
Both check the popup child, owner XamlRoot, offsets and unconstrained
attachment. Popup content lives outside the parent panel's visual tree.
The bitmap remains the full 360 by 48 panel. Neither path changes its
popup theme to force a match. The fixture observes actual editor and
surface themes, foreground ARGB and cumulative completed commit requests
before and after capture. It checks editor identity and TextChanged counts.
Retained transitions issue no snapshot or query write. Both cases keep
the existing post-write dispatch and two layout, commit and 100 ms cycles.
No additional wait separates a palette change from the first query.

Use [collect.py](../../tools/eidos-find-probe/visual/windows/collect.py)
with `--setup popup` or `--setup popup-query` for the plan and matching
streams. Require two runs per side and the existing strict paired comparison
with a pinned native manifest. Keep all pixels. No current plan, reference,
threshold or baseline is superseded.

## Evidence and limits · 31 December 2026 UTC

The Mac host built the probe against the following reviewed inputs. The
builder verified the Windows reference files against fetched main. Six
synthetic packager tests passed under Python 3.14, including rejection of
reordered, mislabeled, short and trailing input. The system Python lacked
the existing suites' strict zip support.

| Input | Revision or SHA-256 |
| --- | --- |
| Aven | `d8f3f69e6421f16a4f3be5a1560af4e7ccce42da` |
| Fetched main | `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` |
| Eidos #43 | `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac` |
| Combined archive | `f5acd281f43b514641c589055d80d969ffca3709b71f65ba0f65dd98109e95c6` |
| Generated client | `f03bbdc4ac0ba7092546935447d49e0a769bca7e1705b5f4bb8bbd13624f218c` |
| FindCapture.exe | `461f092f3862944bda047575d1380b2027d5423f6cf3a75d4dfa359b5d9a489a` |
| Popup plan | `7773f81101d4abee2879e5dde113ddfc04366eb680ad77fb0128793d86ec0aec` |
| First-query plan | `f00282439ec352e3fa65a27a36e5c7bd416f898fa88440125a493a77f01825e8` |

The isolated Windows ARM64 guest passed the idle, SDR and environment
checks. The hidden environment run verified 53 runtime files, font,
license and executable and retired its staging copy. Its environment
bytes matched QUI-619. The process-scoped visibility and activation
observers supplement the collector's existing hidden-window guard.
They cannot prevent a window from appearing before an event is delivered.

**No paired result.** The first native `--popup-main` run failed to
return within the 15-second fixture watchdog and 25-second launcher
bounds. No complete capture was available. All further captures stopped.
The failure does not establish whether a visibility guard fired, whether
the popup attached, or how either path paints text. Preserve the detached
results and defer another popup run pending review of the failure.

The host received no diagnostic stream for the popup attempt. The guest
launcher starts asynchronous binary stdout and stderr reads before it
waits. Neither read completed back to the host. The staged executable
matched its expected hash, and the process image, arguments and start
time identified the native popup invocation. This establishes process
creation only. It does not establish that WinUI launched or that the
watchdog ran. The environment run is the only complete receipt.

After the launcher process disappeared, Windows still listed the exact
probe process with one thread. The first query-only helper rejected the
timestamp because it compared .NET ticks directly to Windows FILETIME.
After epoch conversion, a separate Mac-built ARM64 console check verified
the same image path and creation time on one limited-query handle.
`GetExitCodeProcess` returned a code other than `STILL_ACTIVE`, while
`WaitForSingleObject(handle, 0)` returned `WAIT_TIMEOUT`. Helper status
46 records that combination only. The probe's numeric exit code is
unknown. Termination could not be confirmed. The guest slot and transfer
remain reserved. No forced termination, reset or further popup run was
attempted.

The follow-up generator constructs the process window observers directly
after the fixture watchdog so their setup and teardown fall inside its
lifetime. A generation test checks this order. This source change has
only been checked offline. It was absent from the executable above and
does not establish a cause or fix for the incomplete run.

## Pending recheck on Eidos #54

The [upstream fixture watchdog](https://github.com/quiddance/eidos/pull/54)
at 3fb963d01a3226ce0b810bd7fc9478896ff8c691 now covers observer
construction and retirement. The generated fixture uses the SDK failure
helper, including status 126 for a visibility violation. Timeout is 124
and watchdog failure is 125. The original collector source is unchanged.
On 1 January 2027 the updated client passed a Mac-hosted Windows ARM64
syntax check and the stream and builder tests passed. The change has
not been run in a guest. It does not resolve the earlier incomplete run.

Before relaunching, establish termination of the earlier invocation
and verify the staging slot. Rebuild with the new pin. Bound the launcher
independently using the original process handle and bounded stream reads.
Keep the guest and launcher logs for diagnosis. Stop on any guard failure.
