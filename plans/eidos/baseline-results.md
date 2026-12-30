# First reference run · QUI-508

**Incomplete.** Results on 30 December 2026 from unmodified Aven application sources and [smoke runner](../../tools/smoke.py) at `298ad260`. The migration worktree at `2a8ad69e` differed only in documentation. The next main revision `ec115296` changed only Intel CI documentation. These observations cover the reference, before Eidos migration. See [execution instructions](baselines.md).

## macOS

Apple silicon host, macOS 26.5, Python 3.14, Chromium 159.0.8154.113. The signed build receipt's source tree was `4085fead613676c6e8fba5bc8eee4940997a7a1f`. Compared the Mac application, engine inputs, shared core, modules, assets, network, package manifest, smoke source and fixtures against the reference. No differences in those inputs. Used the standard isolated staging slot under the engine operation lock with independent copies, checked relocated artifact digests and signature before launch. Each run used disposable data. No user profile or installed executable was used for E2E.

Each passing invocation reported the expected Chromium version, `passed=true`, the hidden-window protocol and the expected [check names](baseline-smoke.md). Counts include repeated checks across invocations. Elapsed seconds include launch and teardown.

| Selector with explicit headless mode | Result | Checks | Seconds |
| --- | --- | ---: | ---: |
| `--arc-import-only` | Passed | 6 | 173.05 |
| `--cosmetic-only` | Passed with Lorica controls | 8 | 8.67 |
| `--folio-only` | Passed | 11 | 3.59 |
| `--full-page-only` | Passed | 4 | 3.14 |
| `--glance-colors-only` | Passed | 2 | 2.67 |
| `--history-only` | Passed | 16 | 12.64 |
| `--module-settings-only` | Blocked before app launch. Requires the [example module build](../../modules/README.md#try-the-example). | 0 | 0.06 |
| `--pdf-only` | Passed | 7 | 8.66 |

The default suite ran in a hidden Tart guest on macOS 26.6.2 in an Aqua session with virtual media. Guest policy rejected the first development provisioning profile at launch. The app exited with signal 9 before reporting any checks.

A second isolated copy used a development profile covering the guest. Verified the same UI digest and signed entitlements, then checked the signature. The default suite remains **failed**. It completed 77 of 111 checks through `tab-media-lifecycle` and stopped when the picture-in-picture fixture did not start video. Its title stayed at `pip-ready`. The two targeted runs used separate disposable data. Both passed, so the failure in the full sequence remains unexplained. Keep the remaining guest routes open.

| Guest run with updated profile | Result | Checks completed | Seconds |
| --- | --- | ---: | ---: |
| Default | Failed at video startup | 77 | 117.18 |
| `--pip-only` | Passed | 19 | 64.39 |
| `--meeting-pip-only` | Passed | 10 | 79.65 |

Retired all three owned copies under the lock after process and path checks. Host free space was 156.07 → 156.03 GiB for local runs, 157.52 → 156.58 GiB for the first guest run and 157.32 → 152.97 GiB across the subsequent guest runs. The guest reported 14 GiB free initially and 13 GiB after the focused checks. Confirmed guest cleanup and returned it to its stopped state. Free space readings include unrelated activity.

## Windows

The available ARM64 build record points to `c3325cde`. Changes since then include shared Folio behavior, Picture in Picture and Windows playback. No Windows browser run counts against this reference yet. Re-stage the exact sources with the host toolchain, rebuild the desktop bridge and WinUI, verify the ABI, capture a matching stage receipt and run in the Windows guest. Keep the [physical tab drag prerequisites](baselines.md#dispatch-gaps) open.

The following host component tests compile selected Windows source with synthetic peers. These are separate from the Windows E2E suites.

```sh
PYTHONPATH=.:platforms/windows/Tests python3.14 -B -m unittest -v command_bar_motion_test split_visual_test local_form_test
```

On the unchanged reference 14 tests passed. The local form relayout fixture failed to compile because its peer lacked the release selection used by `CanUsePageHistory`. The production view already has that member. QUI-540 adds it to the peer and checks both focus and history across selection. The same command passed all 15 cases on the corrected peer after synchronization. The original failure remains the reference observation. This result does not establish Windows browser coverage.
