# Platform development

Each root agent owns one task at a time. Each task has its own worktree, branch and pull request. Different agents can work independently, including on changes that touch the same platforms.

## Start a task

1. Verify the preceding task’s PR has merged into `main` before picking up the next task. Other agents’ unrelated PRs do not block this check.
2. Fetch `origin/main`. Create a clean task worktree and branch from that commit. Preserve existing worktrees, local changes and published history.
3. Use `<platform>/<change-short-title>` for both the branch and the PR title. Choose the primary platform and a short, lowercase, hyphenated description. Omit the `codex/` prefix. A change driven by Windows can touch other clients and still use `windows/`. Use `shared/` for work such as a repository-wide policy change.
4. Verify the checkout, branch, status and base commit before editing. Use explicit working directories for build and test commands.

For example, start a Windows task from an existing Aven checkout with these commands.

```sh
git fetch origin main &&
git worktree add --no-track -b windows/command-bar-ranking ../aven-command-bar-ranking origin/main &&
cd ../aven-command-bar-ranking &&
git status --short --branch &&
git rev-parse HEAD origin/main
```

## Work across platforms

The primary platform identifies the task. It does not restrict which directories the agent may change. A Windows task can update AvenCore, WinUI, Linux keyboard dispatch and the macOS command bar in the same worktree and PR. Keep changes scoped to that task. Leave other agents’ worktrees and branches untouched.

Implement every shareable non-UI rule once in the shared layer. When a second client needs behavior implemented in an existing client, move that behavior to the shared layer and migrate the callers together. Keep UI and native input handling in the clients. Isolate OS and engine calls behind adapters. Cover the policy with shared tests and verify each affected integration.

## Review and merge

1. Review the diff against the base and run the applicable tests and scoped checks. Include behavior documentation and provenance with the implementation. Record what was verified, any missing target builds and the remaining live checks. Keep generated outputs, private data and unrelated edits out of the PR.
2. For a product feature, build a fresh target candidate and follow the isolation rules when presenting it for testing. Obtain user confirmation before committing and pushing the feature. Keep its parity gap open until confirmation and record remaining verification limits. Documentation-only changes can proceed directly to the PR.
3. Commit and push the task branch. Open one PR targeting `main` with the exact branch name as its title. Keep fixes, review follow-ups and conflict resolution on the same PR. If `main` advanced, integrate overlapping changes in the task worktree and rerun affected checks. Never force-push over another agent’s work.
4. When implementation and local verification are complete, launch independent review agents at higher reasoning effort. Give them the task scope, base, exact PR revision and verification evidence. Ask them to review safety, regressions, cross-platform effects and missing coverage. Resolve findings and obtain safety confirmation for the final revision. If the PR changes, repeat the affected checks and review the new revision.
5. Once required checks pass, review agents confirm the final change is safe and any required feature confirmation is in, the root agent has standing permission to merge the PR. Verify the PR targets `main` and require the reviewed head SHA in the merge request. If it changes, stop the merge and review the new revision. Respect repository protections. No separate merge approval is needed.
6. Verify the PR’s merged state, target branch and resulting commit. Fetch `origin/main` and verify it contains that commit. For a squash merge, use the commit recorded by the merged PR. Record the PR and merge commit in the task handoff. Only then may this root agent begin the next task.

An open draft, a green build, a push or a closed PR without a merge leaves the task pending. Report the blocker and continue work on that task where possible. Do not start a second task to work around the merge requirement.

## Build and runtime boundaries

Source isolation does not isolate shared compiler resources. Continue serializing Chromium compilation across platforms and honoring the existing operation lease, producer retirement checks and input freezes. A worktree-local lock must not bypass the shared lock for a reused engine checkout or output directory.

Reuse the existing bounded platform build/staging locations and qualified caches. Explicitly identify the worktree source root, engine checkout, target SDK, output paths and VM source mapping before building. Never silently build from the common checkout when the requested changes live in a platform worktree. Do not clone the entire `.local` tree per feature, link mutable outputs between candidates, overwrite a running runtime or erase another platform's cache.

Creating a task worktree does not remap the existing `\\Mac\AvenSource` guest share or move build caches. Qualify the task worktree’s source and build mapping before a product build. Record the actual source commit and any uncommitted candidate inputs in its receipt. `make windows-run` launches the existing installed browser and is not proof that a worktree's changes were built or installed.

Build VM artifacts on the macOS host; use the guests for installation, execution and verification. Preserve the user's stable browser, its profile and the known working rollback throughout development. Replace or relaunch it only when the change is qualified and ready for the user's test, under the existing standing authorization. Worktree creation and documentation changes do not require a browser relaunch.

See [AGENTS.md](../AGENTS.md), [code style](CODE_STYLE.md), [Windows](../platforms/windows/README.md) and [Linux](../platforms/linux/README.md) for the existing verification, runtime and retention requirements.

## Provenance

The maintainer’s 22 December 2026 instructions replace the 11 December platform-branch workflow with one PR per task, coordinated cross-platform changes, higher-effort agent review and verified integration before the next task. The existing build, isolation and user confirmation requirements continue to apply.
