# Platform development

Each root agent works on one task at a time. Other agents can work on the same platforms in their own worktrees.

## Start a task

1. For a follow-up on your open PR, resume its worktree and branch. Skip branch creation. For a new task, first verify that your previous PR [merged into `main`](#review-and-merge). Other agents' PRs don't block you.
2. Fetch `origin/main`. Check the current rules with `git show origin/main:AGENTS.md` and `git show origin/main:docs/PLATFORM_DEVELOPMENT.md`.
3. Identify the primary platform. Before branching, verify the supplied Linear issue or search by feature, symptom and platform. Check completed work and follow-ups. Reuse a matching issue or create one with the expected behavior and verification steps in that platform's Aven project. Use the Quiddance team for repository-wide work.
4. Check parity for [new macOS features](#macos-feature-parity) and [bug fixes on any platform](#bug-fix-parity). Use the primary issue for the whole task.
5. For a new task, create a clean worktree from the fetched commit. Name the branch `<platform>/<TICKET>-<short-description>`. Use the primary platform or `shared` for repository-wide changes. Keep the Linear ID uppercase and everything else lowercase. Separate words with hyphens and omit the `codex/` prefix.
6. Verify the worktree path, branch, status and base commit before editing. Run builds and tests from that worktree. Preserve other checkouts, local edits and published history.

If you can't access Linear, use the supplied ID. If you don't have one, omit it from both branch and PR title. Continue the cross-platform checks and fixes. Record missing issues, links and updates in the handoff and complete them when access returns.

For example, the macOS capture task starts with these commands.

```sh
git fetch origin main &&
git worktree add --no-track -b macos/QUI-180-capture-activity ../aven-qui-180 origin/main &&
cd ../aven-qui-180 &&
git status --short --branch &&
git rev-parse HEAD origin/main
```

## macOS feature parity

Track each new macOS feature in every other Aven client project, even when work starts in shared code or a client lacks a capability.

1. At the start, check Windows, Linux and any new client projects, including mobile. Check completed work for gaps. Reuse an exact match or open an issue per target. Link each to the primary issue and describe the scope, expected behavior and open questions.
2. Update the descriptions through implementation and review. Include user feedback and review fixes. Replace outdated decisions and screenshots. Preserve each target's work and test evidence so the next developer can implement the feature from the issue alone.
3. Before merge, compare each issue with the reviewed build and [UI behavior guide](UI_BEHAVIOR.md). Link the reviewed revision and list remaining unknowns. Use `Refs` for outstanding parity issues. Keep each open until that client passes verification and the user confirms it.

### What each platform issue must contain

- **Decisions and design.** Record the final scope, rationale, layout, visual hierarchy, labels, icons, appearance variants and responsive behavior. Attach captioned screenshots of the relevant Aven states from an isolated test build with disposable data. Identify the build and state. Write requirements and acceptance criteria independently of screenshots. For a feature with no visible surface, say so.
- **Behavior.** Specify entry and exit, prerequisites, availability, defaults, input methods, shortcuts, focus, accessibility, persistence and side effects. For each state, give the triggering action, visible result and next state. Include loading, empty, error, cancellation, recovery and edge cases where applicable.
- **Motion.** For each transition, describe the trigger, start and end states, animated properties, ordering, delays, duration, easing or spring parameters, interruption, reversal and reduced-motion behavior. Identify instant changes explicitly. Label measured or implemented values by client.
- **Implementation.** Link the Aven source, tests and relevant documentation. Identify the shared rules and data flow, persistence, native UI and adapter responsibilities, dependencies, platform constraints, fallbacks and intentional differences. Distinguish confirmed decisions from proposed adaptations.
- **Verification.** Give reproducible steps, expected outcomes and acceptance criteria for the target. Separate macOS evidence from target results and list outstanding checks.

If you can't capture the UI in isolation, record the missing screenshot and blocker in the handoff. Add it when capture is available.

## Bug fix parity

For every fix request, inspect the shared code and each client's integration. Check the affected behavior, including native equivalents and partial ports. Search each project for matching fix and parity issues. Verify support in the client before relying on a ticket's status.

| What the other client supports | What to do |
| --- | --- |
| The behavior exists | Create a fix issue in that client's project or reuse an exact match. Link it to the primary issue. Fix all matching clients in one worktree and one PR. |
| The behavior is missing and a parity issue exists | Update its description with the steps, corrected behavior, edge cases and regression checks. Link it to the primary fix. Use `Refs` and keep the parity work open. |
| The behavior is missing and no parity issue exists | Record the gap on the primary issue. |
| Support is unclear | Check the client code and tests. Record any remaining uncertainty. A blocked test doesn't establish that the behavior is missing. |

Fix shared behavior once and update affected adapters together. Check the same scenario on every matching client. If a client already behaves correctly, record the passing check on its fix issue. Summarize results and blockers per client in the PR. Keep the PR open until it includes every needed fix.

## Sharing Aven work across platforms

Aven client teams may share task-relevant first-party work across macOS, Windows, Linux, mobile and other Aven clients. This includes Quiddance repositories that provide or consume the Aven component under discussion and their corresponding Quiddance Linear projects. The same authorization applies in both directions. A repository's presence in a local workspace alone does not establish that relationship.

- **Implementation and verification.** Share Aven-owned specifications, interface contracts, source changes, synthetic fixtures, test results and reviewed diagnostics with the teams working on that component. Prefer links to the owning revision over duplicating shared logic. Keep attribution, licenses and the original project's restrictions intact.
- **Screenshots.** Upload Aven captures from isolated builds with disposable, synthetic data to the relevant Linear issue. Reuse the same uploaded images in the related platform issues. Caption each with the source platform, build and state. A Mac capture illustrates the behavior and does not count as Windows or Linux verification. Write the requirements independently of the image.
- **Audience.** Check who can read the destination, including public repositories, public pull requests and guest-visible issues. Keep private material within its authorized audience. When a public repository needs to describe a private dependency, use a public-safe interface description or synthetic example. Never paste private attachments or signed download links into a public document.
- **Exclusions.** Keep real profiles, browsing history, account details, credentials, session data, private messages, signing material and restricted third-party content out of shared evidence. Inspect screenshots and logs before uploading. If a capture contains private data, reproduce it with synthetic inputs. A third-party reference image is outside this permission.

Routine sharing within these boundaries needs no additional per-platform approval. Existing feature confirmation, repository access controls, review, merge and release requirements still apply.

## Link the pull request

Title the PR `<type>(<platform>): <TICKET> <description>`. Match the branch’s platform and issue ID. Use `fix` for a bug fix, `feat` for new behavior or `chore` for maintenance, tooling and documentation. Describe the outcome in a short sentence starting with a verb. For example, the branch above uses `feat(macos): QUI-180 Show camera and microphone sessions in the sidebar`. If Linear is inaccessible and no ID is known, omit the ID here too.

Use one line per issue in the PR description. The [Linear GitHub integration](https://linear.app/docs/github) recognizes the primary ID in the branch and title.

- Use `Fixes QUI-180` for each issue the PR completes. Substitute the actual ID.
- Use `Refs` with the ID for partial work, pending verification or unconfirmed parity gaps.

Keep private ticket details out of public PRs. Check that each issue links to the PR. If a link is missing, verify the ID and integration, then add the PR URL if needed. After verifying the merge on `origin/main`, check each status and close completed work when authorized.

## Work across platforms

The primary platform identifies the task. It does not restrict which directories the agent may change. A Windows task can update AvenCore, WinUI, Linux keyboard dispatch and the macOS command bar in the same worktree and PR. Keep changes scoped to that task. Leave other agents’ worktrees and branches untouched.

Implement every shareable non-UI rule once in the shared layer. When a second client needs behavior implemented in an existing client, move that behavior to the shared layer and migrate the callers together. Keep UI and native input handling in the clients. Isolate OS and engine calls behind adapters. Cover the policy with shared tests and verify each affected integration.

## Review and merge

1. Review the diff against the base. Run relevant tests and [scoped checks](CODE_STYLE.md). Record provenance, behavior changes, missing builds and outstanding live checks. Include a [release fragment](RELEASING.md#contributing) unless the change qualifies as [documentation only](../CONTRIBUTING.md#documentation-only-changes). Exclude generated files, private data and unrelated edits.
2. If the change adds a product feature, build a fresh isolated candidate for testing. Get user confirmation before committing or pushing it, even when the PR also fixes a bug. Documentation-only changes can go straight to review.
3. Commit and push to the task branch. Open one [linked PR](#link-the-pull-request) against `main`. Keep follow-ups and conflict resolution on that PR. Integrate overlapping changes from `main` in the task worktree and rerun affected checks. Never force-push over another agent's work.
4. After local checks, give independent review agents the scope, base, exact head commit and test evidence. Ask them to review the diff at higher reasoning effort for safety, regressions, cross-platform effects and missing coverage. Resolve findings and obtain safety confirmations. Repeat affected checks and reviews whenever the head changes.
5. If the user puts the merge on hold, leave the PR open with auto-merge off until they lift the hold. Otherwise the root agent may merge once required checks, reviews and any feature confirmation are complete. Verify the target is `main` and require the reviewed head SHA in the merge request. Respect branch protections. A changed head requires another review.
6. Verify the PR merged into `main`. Fetch `origin/main` and confirm it contains the resulting commit. For a squash, use the merge commit GitHub reports. Record the PR and commit in the handoff.

Until then, stay on this task and report any blocker. A push, passing checks or a closed but unmerged PR leaves the task open.

## Build and runtime boundaries

On the Mac build host, [install and verify the shared zsh guard and Codex hook](BUILD_SESSIONS.md#host-guard) before using linked worktrees. Source isolation does not isolate shared compiler resources. Continue serializing Chromium compilation across platforms and honoring the existing operation lease, producer retirement checks and input freezes. A worktree-local lock must not bypass the shared lock for a reused engine checkout or output directory.

Check `make build-status` for the [active Chromium pin and existing engine owners](CHROMIUM_UPDATES.md#one-active-chromium-version) before allocating an engine. Reuse the existing bounded platform build/staging locations and qualified caches. Explicitly identify the worktree source root, engine checkout, target SDK, output paths and VM source mapping before building. Never silently build from the common checkout when the requested changes live in a platform worktree. Do not clone the entire `.local` tree per feature, link mutable outputs between candidates, overwrite a running runtime or erase another platform's cache.

Creating a task worktree does not remap the existing `\\Mac\AvenSource` guest share or move build caches. Qualify the task worktree’s source and build mapping before a product build. Record the actual source commit and any uncommitted candidate inputs in its receipt. `make windows-run` launches the existing installed browser and is not proof that a worktree's changes were built or installed.

Build VM artifacts on the macOS host; use the guests for installation, execution and verification. Preserve the user's stable browser, its profile and the known working rollback throughout development. Replace or relaunch it only when the change is qualified and ready for the user's test, under the existing standing authorization. Worktree creation and documentation changes do not require a browser relaunch.

See [AGENTS.md](../AGENTS.md), [code style](CODE_STYLE.md), [Windows](../platforms/windows/README.md) and [Linux](../platforms/linux/README.md) for the existing verification, runtime and retention requirements.

## Build cleanup

Route supported local tests and helpers through [build sessions](BUILD_SESSIONS.md). Add new disposable runners to the shared supervisor and verify the effective output paths, cancellation and final cleanup. Use `make build-audit` for inventory. Audit results alone never authorize deletion.

Every agent is responsible for the space its task uses, including builds made by helpers. The limit is **zero inactive intermediate builds** on each machine. It applies to development builds, CI reproductions, prototypes, component tests, smoke tests and installers. Verify cleanup before handoff. Report any blocked cleanup as pending until it is resolved.

### Before allocating space

1. Check the real free space on every affected volume. Account separately for the host package, transfer, unpacked copy and test output. Check the guest even when compilation happens entirely on macOS. Respect the existing builder and installer free-space floors. If space is insufficient, retire verified obsolete outputs first. Never lower a floor or start another copy to work around an occupied slot.
2. Identify the live installation and its single managed recovery build from the launcher, service and receipts, even when no process is running. Keep both intact. Rotate recovery only through the managed installation procedure after the successor passes verification. Never create a rollback per task.
3. Reconcile any earlier interrupted run for that slot. Use one reusable staging slot per target, architecture and configuration across worktrees. Record the owner, task, host or guest, exact output paths and planned build identity before producing files. Capture the resulting file identities and sizes before testing. Record any separate disposable profiles and test workspaces at creation. Do not hardlink mutable outputs or change file-independence checks. Use existing verified mechanisms for shared immutable inputs. An SDK or provider upgrade requires a bounded rollback plan.

### After each run

1. Run cleanup on success, error, timeout, cancellation, replacement and normal exit. Close only the owned test processes. Wait for compilers, helpers, installers, copies and test jobs to retire. Keep the live app, preview and service running. On an interrupted run, reconcile at the next opportunity before another build in that slot.
2. Under the applicable build and installation locks, recheck the exact path, ownership and identity against the recorded outputs. Check executable paths, loaded libraries, open handles, mounts, service paths and current install and rollback receipts. Verify the parent directory as well. Refuse changed, shared or ambiguous targets. Never follow symlinks, junctions, reparse points or guest shares into another tree. A directory name, age or absence of a running process is insufficient proof.
3. Remove verified disposable packages, extracted runtimes, duplicate libraries, object and symbol copies, temporary build and test directories, transfer archives and oversized traces once their last consumer finishes. Delete only known generated entries in mixed directories. Keep compact hashes, logs, test outcomes and source changes. Preserve authoritative sources, Git worktrees, SDKs, toolchains, required incremental caches, published artifacts and required release symbols. Preserve user data, credentials, private storage and profiles. Only explicitly created disposable test data may be removed.
4. A candidate may remain for an active test, including a specific user test or an active failure investigation. Record the exact path, size, owner, task, next test and removal trigger. Keep at most one active failing reproduction for the investigation. Remove it when the test ends, the investigation pauses or a successor replaces it. Pending review alone does not justify retaining a build.
5. Verify the disposable paths are gone, the protected paths still resolve correctly and the expected browser or service remains healthy. Measure free space again. Report each volume's before and after values, what was removed and every exception. Do not count logical file sizes as reclaimed space or attribute unrelated disk changes to cleanup. Guest free space and host free space are separate measurements. Do not compact, resize or remove VM disks or snapshots as build cleanup.

If cleanup cannot be completed safely, record the exact path or unavailable guest, reason, owner and next check. Do not mark that location clean or create a parallel slot to bypass the problem. Recheck on the next connection or after the last consumer exits. Other independent cleanup should still proceed.

### Locations to check

- **macOS** — Check the common checkout and task worktree, including `.local`, task-specific Swift scratch directories, packages, temporary staging and host-side VM transfers. Resolve `/Applications/Aven.app` and check the [managed build and rollback receipts](CHROMIUM_UPDATES.md#macos-launch-paths). Check `.local/macos-arm64-build.json`, `.local/macos-build-rollback.json`, `.local/macos-build-pending.json` and the relevant `slot.json` files. Use the managed workflow under its operation lock. If the matching pending pointer and slot state cannot be reconciled safely, leave the candidate intact and record the blocker. Never delete a slot by hand.
- **Engine inputs** — Protect `.local/accepted.json`, `.local/previous-accepted.json` and the source checkouts and verified runtime snapshots they reference. These are authoritative inputs for engine development and rollback, independent of the installed browser’s recovery slot. Check current verification receipts before classifying any other snapshot. Never sweep `.local/verified` or a worktree.
- **Windows** — Follow [Windows build storage](../platforms/windows/README.md#build-storage). Check the guest's build, staging and test directories and the corresponding Mac transfer directory.
- **Linux** — Follow [Linux build storage](../platforms/linux/README.md#build-storage). Check the guest's prototype and preview output, host staging and transient test paths. Preserve the running preview.

Include one line per volume in the task notes or PR, for example `Ubuntu / · 21 GiB free before → 24 GiB after · removed disposable test runtime · preview and recovery verified · no pending cleanup`. If a VM was offline, report that explicitly and record the pending check instead of estimating.

## Provenance

On 27 December 2026 the maintainer required coordinated fixes across clients and a review of agent and skill instructions. The test routing guidance follows `tools/smoke.py` and `tools/tests/test_smoke.py` at `984b78cc`.

On 26 December 2026 the maintainer authorized Aven screenshot uploads to Linear and cross-platform sharing between Aven and its companion repositories.

On 24 December 2026 the maintainer required a separate Linear issue in every other client project for each new macOS feature, kept current through review with design screenshots, final decisions and detailed implementation and behavior specifications.

The maintainer’s 22 December 2026 cleanup instruction requires removal of unused intermediate builds after testing on the host and both guests. The managed recovery copy belongs to the live installation. It is separate from test builds.

The maintainer’s 22 December 2026 instructions replace the 11 December platform-branch workflow with one PR per task, coordinated cross-platform changes, higher-effort agent review and verified integration before the next task. The existing build, isolation and user confirmation requirements continue to apply.

On 22 December 2026 the maintainer requested Linear lookup for every change, platform-specific issue creation and ticket IDs in branch names and descriptive, typed PR titles. The linking guidance follows the [Linear GitHub integration documentation](https://linear.app/docs/github) reviewed that day.
