# Local command timing

Use a two-week sample to choose which local waits to investigate. The [collector](../tools/tool_timing.py) measures only commands you explicitly wrap. It requires Python 3.10 or newer, Git and a local macOS or Linux clone. Use the same Python interpreter throughout. No agent history, shell hook, background monitor or upload is involved.

## Take a sample

Check the sample with `python3 tools/tool_timing.py report`. Collection is off in a fresh clone. The maintainer can open a 14-day window with `python3 tools/tool_timing.py start`. Repeating the command leaves the deadline unchanged. Linked worktrees share the same window.

During an active window, wrap representative commands that you already need to run. Keep the original arguments, permissions and working directory. The wrapper passes stdin, stdout and stderr directly to the tool and sets `AVEN_TIMING_OFF=1` in the child to prevent nested measurement. If local storage fails, the command still runs once. Check the exit status as usual. Use the underlying command alone for sensitive work and commands that require direct execution.

```sh
python3 tools/tool_timing.py run search -- git grep -n -F 'def classify(' -- '*.py'
python3 tools/tool_timing.py run style -- make lint FILES="tools/tool_timing.py"
python3 tools/tool_timing.py run test -- python3 -B -m unittest discover -s tools/tests -p test_tool_timing.py
python3 tools/tool_timing.py report
```

Choose one family from `git`, `search`, `style`, `test`, `build`, `benchmark` and `other`. For a known retry, add `--retry` before the family. Only add `--cache cold` or `--cache warm` when you know the input state. For example, a repeat with unchanged inputs and retained build outputs can qualify as warm. Record a lock delay only when a tool separately measured it. For a reported 125 ms build lock wait, run `python3 tools/tool_timing.py lock build 125` once. Never infer lock time from low CPU usage.

## Read the totals

- `runs`, `failures` and `retries` count attempts, nonzero results and explicitly marked retries. A nonzero result can be expected, for example a search with no matches. Cache columns count attempts. Unknown observations stay separate.
- `wall_s` counts overlapping intervals once per row. Use the `all` row for total elapsed time across families. `sum_s` adds each wrapped duration, so it can exceed wall time. Times include the wrapper's accounting around execution. They exclude time between commands, model latency and approval waits.
- `cpu_s` adds user and system CPU time reported by the OS. `peak_MiB` is the largest reported child resource usage peak. Neither measures an entire host or guarantees coverage of detached helpers.
- `lock_ms` adds measured lock delays. A dash means there were no observations. These delays can overlap tool time. Do not add them to wall time.

Rank families by wall time and check frequency, retries and CPU before choosing an experiment. The sample represents participating commands only. Work in progress can leave provisional totals. If a wrapper dies or finishes past the cutoff, its own completion is absent. Time already counted through an overlapping command can remain in `wall_s`, which can then exceed `sum_s`.

## Opt out and retention

Use an unwrapped command or set `AVEN_TIMING_OFF=1` to bypass collection. To end the sample and erase its totals across all linked worktrees, run `python3 tools/tool_timing.py stop`. In-flight commands cannot restore an erased sample.

The primary clone's ignored `.local/tool-timing/` directory is private to the local account. It stores a start time, bounded numeric aggregates and monotonic timing markers for overlapping work. The empty guard file coordinates writers. Commands, arguments, output, paths, prompts, credentials, profiles and personal identifiers are excluded. Other tools can keep their own history. Never pass sensitive inputs to a benchmark or summary tool.

Collection stops after 14 days. Review the totals during the following seven days. The next collector access at or after day 21 removes expired totals. An idle clone has no scheduled deletion process. Use `stop` to remove the data immediately.

## Compare equivalent work

Install [Hyperfine](https://github.com/sharkdp/hyperfine) with `brew install hyperfine` on macOS. Run both original commands once with full output first. Compare exit codes and results on the same revision, toolchain, input set and cache state. Use only repeatable, side-effect-free operations. Keep warm-up outside the measured runs. For a cold comparison use a fresh disposable input directory for each run and follow [build cleanup](PLATFORM_DEVELOPMENT.md#build-cleanup). Leave shared caches and live applications untouched.

```sh
hyperfine --shell none --warmup 2 --runs 15 \
  "git grep -n -F 'def classify(' -- '*.py'" \
  "git grep -n -F --threads=1 'def classify(' -- '*.py'"
```

On 28 December 2026 at Aven `7204fcb1`, both commands returned the same match in `tools/ci_plan.py`. Hyperfine 2.0.0 measured warm means of 6.8 ± 0.3 ms with default threading and 6.9 ± 0.2 ms with one thread. The difference was smaller than the observed variation. Keep the default. Repeat any promising change under realistic load before adopting it.

Use `rtk git status` for a quick overview when RTK is available. Use the original commands for diffs, exact file lists, diagnostic output, test evidence, reviews, benchmark comparisons and release checks. Avoid automatic command rewriting.

The QUI-392 requirements and local measurements above informed the [implementation](../tools/tool_timing.py) and [tests](../tools/tests/test_tool_timing.py).
