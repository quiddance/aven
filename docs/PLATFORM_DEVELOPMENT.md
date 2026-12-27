# Platform development

Each root agent owns one task at a time. Each task has its own worktree, branch and pull request. Different agents can work independently, including on changes that touch the same platforms.

## Start a task

1. Verify the preceding task’s PR has merged into `main` before picking up the next task. Other agents’ unrelated PRs do not block this check.
2. For each request for changes, identify the primary platform. When you have Linear access, verify any supplied issue or search by feature, symptom and platform before creating a branch. Check the scope of matches, including completed work and follow-ups. A similar ticket for another platform may cover a different change.
3. Reuse a matching issue. If none exists, create one in that platform’s Aven project with the requested behavior and verification steps. For repository-wide work without a platform project, use the Quiddance team. Track the task on the primary issue. For a new macOS feature, create or reuse [platform parity issues](#macos-feature-parity). For every fix request, check [bug fix parity](#bug-fix-parity).
4. Fetch `origin/main` and create a clean task worktree from that commit. Preserve existing worktrees, local changes and published history.
5. Name the branch `<platform>/<TICKET>-<short-description>`. Use the lowercase primary platform or `shared`, the complete uppercase Linear identifier and a short lowercase description with hyphenated words. Omit the `codex/` prefix. If Linear is unavailable, use an ID supplied with the request. Without a known ID, use `<platform>/<short-description>` and flag the missing link in the handoff. Never guess an ID.
6. Verify the checkout, branch, status and base commit before editing. Use explicit working directories for build and test commands.

For example, the macOS capture task starts with these commands.

```sh
git fetch origin main &&
git worktree add --no-track -b macos/QUI-180-capture-activity ../aven-qui-180 origin/main &&
cd ../aven-qui-180 &&
git status --short --branch &&
git rev-parse HEAD origin/main
```

## macOS feature parity

For every new macOS feature, the task owner maintains one related Linear issue in each other Aven client project. This applies even when the work starts in shared code or a target lacks a capability.

1. **At feature start**, check the current client projects. Today these include **Aven for Windows — macOS parity** and **Aven for Linux — macOS parity**. Include each mobile or other client project as it opens. Search each project for the same feature, check completed work for gaps and reuse an exact match. Create any missing issues. Link each to the primary feature issue in Linear and record the initial scope, expected behavior and open questions.
2. **During implementation and review**, update each issue description whenever a decision, design or behavior changes, including user feedback and review fixes. Replace stale instructions and screenshots. Keep target-specific work and verification evidence intact. A reader should be able to implement the feature without reconstructing decisions from comments or the PR.
3. **Before merge**, check each description against the reviewed build and the [UI behavior guide](UI_BEHAVIOR.md). Resolve superseded proposals, identify remaining unknowns and link the reviewed revision. Use `Refs` for parity work referenced in the macOS PR. After merge, verify the links and issue states. Keep each outstanding issue open until that platform's implementation is verified and the user confirms it.

### What each platform issue must contain

- **Decisions and design.** Record the final scope, rationale, layout, visual hierarchy, labels, icons, appearance variants and responsive behavior. Attach captioned screenshots of the relevant Aven states from an isolated test build with disposable data. Identify the build and state. Write requirements and acceptance criteria independently of screenshots. For a feature with no visible surface, say so.
- **Behavior.** Specify entry and exit, prerequisites, availability, defaults, input methods, shortcuts, focus, accessibility, persistence and side effects. For each state, give the triggering action, visible result and next state. Include loading, empty, error, cancellation, recovery and edge cases where applicable.
- **Motion.** For each transition, describe the trigger, start and end states, animated properties, ordering, delays, duration, easing or spring parameters, interruption, reversal and reduced-motion behavior. Identify instant changes explicitly. Label measured or implemented values by client.
- **Implementation.** Link the Aven source, tests and relevant documentation. Identify the shared rules and data flow, persistence, native UI and adapter responsibilities, dependencies, platform constraints, fallbacks and intentional differences. Distinguish confirmed decisions from proposed adaptations.
- **Verification.** Give reproducible steps, expected outcomes and acceptance criteria for the target. Separate macOS evidence from target results and list outstanding checks.

If Linear access or isolated capture is unavailable, record the missing issue, update or screenshot and the blocker in the handoff. Complete the missing work when access returns.

## Bug fix parity

At the start of every fix request, check each other Aven client, regardless of the reporting platform. Inspect the shared code and client integrations to see whether each client implements the specific functionality involved. Check Linear for matching fix and feature parity issues. A partially ported feature counts wherever the affected behavior exists.

- **Functionality present.** Create a fix issue in that client's project or reuse an exact match. Link it to the primary issue. Apply the fix to all matching clients in one worktree and one PR. Implement shared changes once, update any affected adapters and verify each client. Record the regression check and result per client, including evidence if a client already behaves correctly.
- **Functionality absent.** If a parity issue exists, update its description with the triggering steps, corrected behavior, edge cases and regression checks. Link it to the primary fix and use `Refs` in the PR so the parity work stays open. If there is no parity issue, record the gap on the primary issue.

Before merge, account for every client in the PR. If a matching client still needs the fix, keep the PR open until it is included. Record any blocked verification separately from a confirmed absence of functionality.

## Sharing Aven work across platforms

Aven client teams may share task-relevant first-party work across macOS, Windows, Linux, mobile and other Aven clients. This includes Quiddance repositories that provide or consume the Aven component under discussion and their corresponding Quiddance Linear projects. The same authorization applies in both directions. A repository's presence in a local workspace alone does not establish that relationship.

- **Implementation and verification.** Share Aven-owned specifications, interface contracts, source changes, synthetic fixtures, test results and reviewed diagnostics with the teams working on that component. Prefer links to the owning revision over duplicating shared logic. Keep attribution, licenses and the original project's restrictions intact.
- **Screenshots.** Upload Aven captures from isolated builds with disposable, synthetic data to the relevant Linear issue. Reuse the same uploaded images in the related platform issues. Caption each with the source platform, build and state. A Mac capture illustrates the behavior and does not count as Windows or Linux verification. Write the requirements independently of the image.
- **Audience.** Check who can read the destination, including public repositories, public pull requests and guest-visible issues. Keep private material within its authorized audience. When a public repository needs to describe a private dependency, use a public-safe interface description or synthetic example. Never paste private attachments or signed download links into a public document.
- **Exclusions.** Keep real profiles, browsing history, account details, credentials, session data, private messages, signing material and restricted third-party content out of shared evidence. Inspect screenshots and logs before uploading. If a capture contains private data, reproduce it with synthetic inputs. A third-party reference image is outside this permission.

Routine sharing within these boundaries needs no additional per-platform approval. Existing feature confirmation, repository access controls, review, merge and release requirements still apply.

## Link the pull request

Title the PR `<type>(<platform>): <TICKET> <description>`. Match the branch’s platform and issue ID. Use `fix` for a bug fix, `feat` for new behavior or `chore` for maintenance, tooling and documentation. Describe the outcome in a short sentence starting with a verb. For example, the branch above uses `feat(macos): QUI-180 Show camera and microphone sessions in the sidebar`. If Linear is inaccessible and no ID is known, omit the ID here too.

The [Linear GitHub integration](https://linear.app/docs/github) recognizes the issue ID in the branch and PR title. In the PR description, put `Fixes QUI-180` on its own line when the PR completes that issue. Substitute the actual ticket ID. For partial work, use `Refs` with the ID to keep the issue open. Keep private ticket details out of public PRs.

Check that Linear shows the correct PR on the issue. If a link is missing, verify the ID and repository integration and add the PR URL to the issue when you have access. After verifying the merge on `origin/main`, check the resulting issue status. If automation left a completed task open, close it when authorized. Keep open work and unconfirmed parity gaps visible.

## Work across platforms

The primary platform identifies the task. It does not restrict which directories the agent may change. A Windows task can update AvenCore, WinUI, Linux keyboard dispatch and the macOS command bar in the same worktree and PR. Keep changes scoped to that task. Leave other agents’ worktrees and branches untouched.

Implement every shareable non-UI rule once in the shared layer. When a second client needs behavior implemented in an existing client, move that behavior to the shared layer and migrate the callers together. Keep UI and native input handling in the clients. Isolate OS and engine calls behind adapters. Cover the policy with shared tests and verify each affected integration.

## Review and merge

1. Review the diff against the base and run the applicable tests and scoped checks. Include behavior documentation and provenance with the implementation. Record what was verified, any missing target builds and the remaining live checks. Keep generated outputs, private data and unrelated edits out of the PR.
2. For a product feature, build a fresh target candidate and follow the isolation rules when presenting it for testing. Obtain user confirmation before committing and pushing the feature. Keep its parity gap open until confirmation and record remaining verification limits. Documentation-only changes can proceed directly to the PR.
3. Commit and push the task branch. Open one PR targeting `main` using the [title and linking rules](#link-the-pull-request). Keep fixes, review follow-ups and conflict resolution on the same PR. If `main` advanced, integrate overlapping changes in the task worktree and rerun affected checks. Never force-push over another agent’s work.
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

## Build cleanup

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

On 27 December 2026 the maintainer required checking every fix across clients, tracking and fixing all existing implementations together and updating existing parity issues for missing functionality.

On 26 December 2026 the maintainer authorized Aven screenshot uploads to Linear and cross-platform sharing between Aven and its companion repositories.

On 24 December 2026 the maintainer required a separate Linear issue in every other client project for each new macOS feature, kept current through review with design screenshots, final decisions and detailed implementation and behavior specifications.

The maintainer’s 22 December 2026 cleanup instruction requires removal of unused intermediate builds after testing on the host and both guests. The managed recovery copy belongs to the live installation. It is separate from test builds.

The maintainer’s 22 December 2026 instructions replace the 11 December platform-branch workflow with one PR per task, coordinated cross-platform changes, higher-effort agent review and verified integration before the next task. The existing build, isolation and user confirmation requirements continue to apply.

On 22 December 2026 the maintainer requested Linear lookup for every change, platform-specific issue creation and ticket IDs in branch names and descriptive, typed PR titles. The linking guidance follows the [Linear GitHub integration documentation](https://linear.app/docs/github) reviewed that day.
