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

On the Mac build host, install one immutable copy from a reviewed commit on fetched main. It uses Git’s worktree registry at invocation time. A new checkout needs no copied configuration. Run from the reviewed source with Python 3.14. The installer stages files in `~/.local/share/aven-build-guard`. It refuses an occupied destination and never edits startup files.

```sh
python3.14 tools/install_build_guard.py --revision "$(git rev-parse HEAD)"
source "$HOME/.local/share/aven-build-guard/tools/build_guard.zsh"
command -v cargo swift
make build-status
```

For persistent use, source the installed file at the end of the user's zsh startup configuration after PATH initialization. The directory-change hook adds the private bin directory inside the registered clone and removes it on exit. Verify both login and non-login shells. The separately installed `hook` executable accepts Codex Bash PreToolUse events. Register it as a command with the Bash matcher. Review the exact definition in Codex before trusting it. It only emits denials. Never change trust state from a script. To retire an installation, wait for active work, remove its startup and hook entries, open a fresh shell and verify normal tool resolution before removing that exact installation.

| Command in an Aven checkout | Local policy |
| --- | --- |
| `cargo test`, `cargo check`, `cargo build`, `swift build`, focused `swift test` | Preserve the working directory and run in a disposable session, including calls from subdirectories. No product survives command exit |
| `aven-build status`, `test`, `audit`, `clean` | Use the installed supervisor even in an older checkout. The same Make targets work at the checkout root |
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
