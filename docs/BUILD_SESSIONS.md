# Disposable build sessions

Use the session runner for trusted local Aven checks on the Mac build host. It needs Python 3.10 or newer, Git, `du`, `lsof` and the suite's existing dependencies. Run it from the worktree you want to test.

```sh
make build-status
make build-test
make build-test SUITE=modules
python3 tools/build_sessions.py run cargo check --locked --tests --manifest-path modules/Cargo.toml
python3 tools/build_sessions.py run swift test --filter 'ModuleSettingsTests|ModuleRegistryTests'
make build-audit
make build-clean
```

| Suite | Scope |
| --- | --- |
| `sync` (default) | Rust sync provider tests |
| `modules` | Rust module workspace with its sibling Eidos checkout |
| `module-host` | Example bundle, AvenUI build and focused module tests. The library expires at exit |
| `adblock` | Locked filter tests. Engine preparation also runs its test step in a session |
| `folio` | Pinned native SDK and offscreen editor tests with `python3.14` (override with `PYTHON`). Local `tools/folio_build.py --test` routes here automatically |
| `folio-sibling` | Existing sibling checks in `tools/folio-eidos/check.sh`, including the GPU package. Preserve the host's UI test restrictions |
| `desktop` | Migration-only component runner. Requires its reviewed non-window suite, clean pinned siblings, prebuilt Custos, cached dependencies and the Windows ARM64 Rust target |

During migration, invoke the manager from its own checkout and supply the absolute path of the trusted migration worktree in the same clone. Once the manager is in that branch, use `make build-test SUITE=desktop` there.

```sh
python3 tools/build_sessions.py test --suite desktop --source "$MIGRATION_WORKTREE"
```

The adapter selects the runner's normal scratch layout in the private session. It leaves the migration checkout's older integration caches intact. Recheck the runner's path handling and test list when upgrading it. The Windows checks compile on the Mac. They do not exercise the guest.

### Host guard

Install once per Mac user for one primary Aven clone and all its linked worktrees, including future worktrees. Use zsh, Git, Python 3.14, `du` and `lsof`. Keep the real developer tools on PATH. Contributors using Codex should enable both controls. Other contributors only need the shell step.

#### Install from reviewed main

Start at the root of a clean checkout of the reviewed revision on `origin/main`. A stale task branch can use the installed guard once setup is complete. Fetching main does not switch your checkout.

```sh
git fetch origin main
git status --short
git log -1 --oneline HEAD
git rev-parse origin/main
```

Confirm the checkout is clean and the commit is the one you reviewed. Inspect [the installer](../tools/install_build_guard.py), [dispatcher](../tools/build_guard.py) and [shell setup](../tools/build_guard.zsh). Then run the following in the same checkout.

```sh
python3.14 tools/install_build_guard.py --revision "$(git rev-parse HEAD)"
guard="$HOME/.local/share/aven-build-guard"
cat "$guard/checkout" "$guard/revision"
source "$guard/tools/build_guard.zsh"
```

The installer checks ancestry against fetched main, copies files from the commit and generates wrappers plus a Codex configuration example. It refuses an occupied destination. Verify the recorded primary checkout and revision. The installation leaves your startup files, agent settings, toolchains and other worktrees unchanged.

#### Enable zsh

Add this line once at the end of `~/.zshenv` for non-interactive shells and again at the end of `~/.zprofile` if login setup changes PATH. If `~/.zshrc` resets PATH, add it there after those changes. Use your zsh configuration directory if you set `ZDOTDIR`.

```sh
[[ ! -r "$HOME/.local/share/aven-build-guard/tools/build_guard.zsh" ]] || source "$HOME/.local/share/aven-build-guard/tools/build_guard.zsh"
```

Open a new terminal. From the Aven root, check each shell and an unrelated directory.

```sh
zsh -c 'command -v cargo swift make aven-build'
zsh -lc 'command -v cargo swift make aven-build'
zsh -ic 'command -v cargo swift make aven-build'
make build-status
(cd / && command -v cargo swift make)
```

Inside Aven, all four commands should resolve under `~/.local/share/aven-build-guard/bin`. Outside Aven, the private directory should be absent. Enter the intended worktree with `cd` before using a manifest or package path. A caller starting outside Aven does not have the scoped shell wrappers. Restart long-lived terminals and editor tasks after enabling them.

#### Enable the Codex hook

Inspect `cat "$HOME/.local/share/aven-build-guard/hooks.json"`. It contains one `Bash` command for `PreToolUse`. In `$CODEX_HOME/hooks.json` (default `~/.codex/hooks.json`), append that single object to `hooks.PreToolUse`. Preserve all existing entries. If the file is absent, use the generated file as the full configuration. Keep the command pointed at the private installed executable, never a task checkout.

In Codex, open `/hooks`, inspect the new command and [review and trust the hook](https://developers.openai.com/codex/hooks/#review-and-trust-hooks). Start a fresh session and confirm it is enabled. Never script trust. Test the handler directly from an Aven checkout without running a compiler.

```sh
python3.14 -c 'import json,os; print(json.dumps(dict(tool_name="Bash", cwd=os.getcwd(), tool_input=dict(command="/usr/bin/swift test"))))' | "$HOME/.local/share/aven-build-guard/hook"
```

Expect `permissionDecision` to be `deny`. Repeating from outside the clone should print nothing. This checks the executable only. Confirm activation in `/hooks` separately. The hook only denies known bypasses. It never grants permissions or rewrites commands.

#### Update or remove

Wait for builds to finish and check `make build-status`. Unload [automatic refresh](#automatic-main-refresh-on-macos) if enabled. Disable the Aven hook and remove only its entry and the source lines above. In a fresh shell verify normal tool resolution. After checking `checkout` and `revision`, move only the private `aven-build-guard` directory aside. For updates, repeat the install and activation steps from the new reviewed commit, then retire the old copy after verification. Repeat setup if the primary checkout moves or the installed Python interpreter changes. Never remove build sessions or a worktree to uninstall the guard.

#### Chromium in older worktrees

Run `git fetch origin main` once per clone. `make chromium-pin` and `aven-build chromium-pin` print the same reviewed JSON across registered worktrees, even when their tracked files differ. The installed guard gives the reviewed QUI-898 engine scripts a temporary lock for `aven-build engine sync` or `aven-build engine build`. It removes the file after the command exits. An older or incompatible checkout can inspect the pin but must use current build tooling before compiling. Never run its old engine script directly. [Chromium updates](CHROMIUM_UPDATES.md#one-active-chromium-version) covers rollout, frozen preview qualification and explicit candidates.

#### Automatic main refresh on macOS

Optional, once per clone on a Mac with the [host guard](#host-guard). Use a trusted primary clone with the exact HTTPS origin `https://github.com/quiddance/aven.git`, noninteractive Git access and a recent Git. Install or update the guard from a reviewed commit containing [the refresh driver](../tools/refresh_chromium.py). Run the commands below in the same terminal. Check that the printed pin matches the expected version and review the generated plist before loading it.

```sh
guard="$HOME/.local/share/aven-build-guard"
label=dance.quid.aven.chromium-refresh
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
python3.14 -I -B -S "$guard/tools/refresh_chromium.py"
make chromium-pin
mkdir -p "$HOME/Library/LaunchAgents"
(umask 077 && set -C && python3.14 -I -B -S "$guard/tools/refresh_chromium.py" --plist > "$plist")
plutil -p "$plist"
```

Stop on any error, including an existing plist. Confirm the program uses the private installed copy. Then load the job and check its status after the first poll.

```sh
launchctl bootstrap "$domain" "$plist"
launchctl print "$domain/$label"
```

The job starts at login and checks main roughly every minute while awake. It runs independently of the terminal and Codex. A changed main downloads Aven Git objects, including unrelated merged changes. Only the shared `origin/main` ref advances, after a fast-forward check and validation of the Chromium lock. Linked worktrees see it on the next managed invocation. Branches, staged edits, `FETCH_HEAD`, tags, browser installs and Chromium binaries stay untouched. Explicit task-start and release fetches still apply.

A zero exit status means the check succeeded. Offline access, a busy or interrupted Chromium producer, changed history, an invalid lock or a concurrent fetch can defer the update. The job retries on the next interval. To diagnose repeated failures, rerun the driver above and check `make build-status`. Resolve interrupted builds under the normal recovery rules. Investigate unexpected history before updating manually.

Before changing or removing the guard, unload this job and remove its plist. Confirm the label and file match the installation first. These commands use the same shell variables as setup.

```sh
launchctl bootout "$domain/$label" && unlink "$plist"
```

The workflow implements the 2 January 2027 request for unattended updates in QUI-902. See [refresh tests](../tools/tests/test_refresh_chromium.py) for the Git behavior and [guard tests](../tools/tests/test_build_guard.py) for launch configuration.

#### What the guard covers

| Command in an Aven checkout | Local policy |
| --- | --- |
| `cargo test`, `cargo check`, `cargo build`, `swift build`, focused `swift test` | Preserve the working directory and run in a disposable session, including calls from subdirectories. No product survives command exit |
| `aven-build status`, `test`, `audit`, `clean` | Use the installed supervisor even in an older checkout. The same Make targets work at the checkout root. Integration suites refuse stale or changed adapters. Use a matching reviewed checkout |
| Custom target, scratch, release or unsupported build flags | Stop and select the product or integration adapter. To add a command, register the full lifetime through its last consumer |
| Local native build, staging or preview | Hold the Chromium lease. Direct Ninja, GN generation and dependency sync are blocked. Metadata queries remain available |

Do not set `AVEN_BUILD_SCRATCH`. Session-aware adapters check the live receipt, checkout, process group and filesystem identities. The module example expires after its last check. Use `--retain` only for a recorded active browser test or an isolated product verification job. Retained SDKs, preview products and delivered libraries follow the [platform retention rules](PLATFORM_DEVELOPMENT.md#build-cleanup). The Windows content-blocking fixtures keep their Rust library until the C++ test exits.

CI runs [the entry point check](../tools/check_build_policy.py) before planning work. It checks common literal command forms in tracked scripts and Makefiles. Review each registered adapter and its tests before changing the allowed counts. The check cannot infer arbitrary dynamically generated commands. Shell wrappers cover PATH lookups in activated shells. Codex also checks common bypasses such as explicit compiler paths and stale builders. Neither intercepts arbitrary OS process creation. Unrelated clones, isolated distribution workers and source kits retain their own rules. Editors and other shells must inherit the guarded PATH or use the supervisor explicitly.

### Ownership and budgets

- One exclusive session per clone covers its linked worktrees. A busy slot refuses a second build. Check status and wait for the owner. An independent clone has its own slot. Keep Chromium's global build lock, platform free-space floors and existing host and guest safeguards.
- The common checkout owns `.local/build-sessions`. Each session creates fresh Cargo, Swift, staging and temporary directories. All contents of those private directories are disposable. Never place source, user profiles, recovery data, release outputs or evidence there. Never point another process at the session. Use normal shared download caches. Reusing a mutable target across source checkouts can run stale tests even when jobs run sequentially.
- The runner reserves headroom for an 8 GiB session and 2 GiB free on the host. It samples allocated blocks during execution and checks again at exit. A threshold breach cancels the job. A fast write can overshoot before the next sample. These thresholds cover managed paths only. The suite timeout defaults to one hour. Use `test --timeout SECONDS` for a different limit.
- Routine Rust tests disable incremental output and dev/test debug symbols. Debug assertions remain enabled. The direct `run` entry supports Cargo tests, checks and dev builds, plus Swift builds and focused tests. Select only reviewed non-window cases on the host. Declare required outputs explicitly in the owning adapter. Never override the session paths. Build scripts can still write elsewhere. Review those writes before adopting a new suite.
- Use the existing product builders for an installation, a retained module library, debugger symbols or release products. The native SDK, pinned source and release archives retain their existing locations and locks. GitHub-hosted Folio jobs use the runner's disposable machine. This tool never removes a worktree, manages a guest installation or rotates the live app. Follow [platform cleanup](PLATFORM_DEVELOPMENT.md#build-cleanup) for those locations and any investigation requiring a retained build.

### Interrupted work

The runner records the owner, checkout, revision, tracked diff digest, session identities and process group before releasing the child. It keeps one last result including sampled size and free space. Record additional untracked inputs, relevant SDK identities and the actual test results in the task notes. Copy only necessary diagnostics outside scratch before ending an investigation.

The next session and `make build-clean` reconcile the pending receipt under the same lock. They check the process group, open files, filesystem identities and inventory before removing owned entries. They never adopt old directories discovered by the audit. An unknown directory, changed identity, open handle, foreign mount or incomplete local scan blocks reuse. Keep the blocker in the task notes, wait for the consumer or resolve the ownership discrepancy and rerun the check. Never delete the receipt to bypass a block.

`make build-audit` reports compiler markers and sizes across registered worktrees. It measures [Chromium engine roots and snapshots](CHROMIUM_UPDATES.md#one-active-chromium-version) separately. Use `make chromium-check` to compare the fetched pin with live Stable releases. Unmarked outputs, old temporary directories outside worktrees and unrelated clones require separate review. The numbers do not establish reclaimable space.

### Basis

The 2 January 2027 follow-up used Aven at `271a93bc`, the linked-checkout registry and a qualified Linux preview receipt. [Guard tests](../tools/tests/test_build_guard.py) cover cross-platform lease contention, stale paths, direct calls and disposable shell fixtures. The 2 January 2027 host audit and maintenance request led to this workflow. The Aven module fixture at `40c5a02f` with Eidos `20887b41` ran the wrong checkout's test after switching A to B and back in a shared Cargo target. Fresh targets restored the correct order. Compact dev settings reduced the test and library target from 1,047 to 219 MiB in that fixture. The migration pilot uses the component runner at `a7b2c476`. See the [implementation](../tools/build_sessions.py) and [regressions](../tools/tests/test_build_sessions.py).
