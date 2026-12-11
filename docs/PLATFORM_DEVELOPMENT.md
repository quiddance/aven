# Platform development

Dedicated worktrees, synchronization with main, and publication after user confirmation are development requirements. They apply to platform code and the shared Core, tooling, tests and documentation changed for that platform's task.

## Worktree ownership

Each platform works on its own branch in its own Git worktree. Keep Windows implementation out of the common checkout and other platforms' worktrees. Use explicit working directories for commands and verify the branch before editing. A new Codex worktree lives under `/Users/nick/.codex/worktrees/<name>/<repo>` and is attached to the platform chat.

The Windows worktree was created on 11 December 2026 from the published Windows/Linux port branch so existing Windows work was preserved. The latest fetched `origin/main` was merged before making the workflow documentation changes.

| Platform | Worktree path | Branch | Setup status on 11 December 2026 |
| --- | --- | --- | --- |
| Windows | `/Users/nick/.codex/worktrees/aven-windows/browser` | `codex/windows` | Created and attached to the Windows chat |
| macOS | `/Users/nick/.codex/worktrees/aven-macos/browser` | `codex/macos` | Convention for the platform owner to establish |
| Linux | `/Users/nick/.codex/worktrees/aven-linux/browser` | `codex/linux` | Convention for the platform owner to establish |
| iOS | `/Users/nick/.codex/worktrees/aven-ios/browser` | `codex/ios` | Convention for the platform owner to establish |
| Android | `/Users/nick/.codex/worktrees/aven-android/browser` | `codex/android` | Convention for the platform owner to establish |

An existing Apple checkout at `/Users/nick/Git/browser/.local/apple-worktree` on `codex/apple-platforms` predates this convention. It has not been moved or split by the Windows setup. Its owner must preserve pending work, build inputs and running applications when establishing separate platform worktrees. Other existing worktrees remain under their owners' control.

Worktrees share Git objects and refs, but have separate indexes and working files. Do not edit another platform's checkout, switch its branch, format its files or sweep its changes into a commit. Shared Core changes belong to the task's worktree and move between branches through reviewed Git integration. Coordinate shared API changes without relying on another checkout's uncommitted files.

## Before every new implementation

1. Confirm the intended worktree and platform branch with `git rev-parse --show-toplevel` and `git branch --show-current`. Review `git status` and outstanding confirmation or publication work.
2. Finish the previous confirmed feature's scoped commit and verified push. Preserve unconfirmed or unrelated changes; do not use a blanket stash, reset or clean to make an update succeed.
3. Fetch main from the remote, then merge the fetched `origin/main` into the platform branch. Merely fetching, or consulting a stale local `main`, does not satisfy the requirement.
4. Resolve conflicts while preserving both platform behavior and main's changes. Inspect the merged baseline and run checks appropriate to any affected behavior before starting new implementation. Record the main commit used in the task's verification notes.

For an established, clean platform worktree:

```sh
git fetch origin main
git merge --no-edit origin/main
git merge-base --is-ancestor origin/main HEAD
```

Run these steps for each next feature, including after the user says “confirmed” and asks to continue. If fetching or merging fails, resolve that failure before beginning new implementation. Published platform branches use merges; do not rebase or force-push them as routine synchronization. This workflow does not authorize an automatic merge or push to `main`.

## Implementation, confirmation and publication

Implement and verify the feature in the platform worktree, with its behavior documentation and provenance updated in the same change. Build a fresh target-platform candidate and follow the existing isolation and relaunch rules when presenting it for testing. Until the user confirms it, describe it as awaiting confirmation and leave its parity gap open.

Once the user confirms:

1. Mark the confirmed gap complete and record the verification basis and remaining limits. Confirmation does not turn an unrun check into a passing result.
2. Review and stage only the feature's source, tests and documentation. Keep unrelated edits, generated outputs, personal data and unconfirmed work out of the commit. Run applicable scoped checks and preserve any unresolved findings.
3. Commit the confirmed feature and push the platform branch. This is standing authorization; do not ask for permission again for the same confirmed feature.
4. Verify that the remote branch contains the published commit. If the push fails or diverges, resolve it without overwriting someone else's work. Report any blocker and leave publication pending.
5. Before the next implementation, repeat the update from main above.

For the Windows branch, the first push establishes tracking with `git push -u origin codex/windows`; subsequent confirmed features use `git push origin codex/windows`. Compare `git rev-parse HEAD` with `git ls-remote origin refs/heads/codex/windows` after pushing. Record the commit and remote verification in the task handoff. A successful push is separate from CI results and release clearance.

## Build and runtime boundaries

Source isolation does not isolate shared compiler resources. Continue serializing Chromium compilation across platforms and honoring the existing operation lease, producer retirement checks and input freezes. A worktree-local lock must not bypass the shared lock for a reused engine checkout or output directory.

Reuse the existing bounded platform build/staging locations and qualified caches. Explicitly identify the worktree source root, engine checkout, target SDK, output paths and VM source mapping before building. Never silently build from the common checkout when the requested changes live in a platform worktree. Do not clone the entire `.local` tree per feature, link mutable outputs between candidates, overwrite a running runtime or erase another platform's cache.

The Windows worktree setup does not remap the existing `\\Mac\AvenSource` guest share or move build caches. Qualify the source/build mapping for this worktree before the next product build; record the actual source commit and any uncommitted candidate inputs in its receipt. `make windows-run` launches the existing installed browser and is not proof that a worktree's changes were built or installed.

Build VM artifacts on the macOS host; use the guests for installation, execution and verification. Preserve the user's stable browser, its profile and the known working rollback throughout development. Replace or relaunch it only when the change is qualified and ready for the user's test, under the existing standing authorization. Worktree creation and documentation changes do not require a browser relaunch.

See [AGENTS.md](../AGENTS.md), [code style](CODE_STYLE.md), [Windows](../platforms/windows/README.md) and [Linux](../platforms/linux/README.md) for the existing verification, runtime and retention requirements.

## Provenance and verification scope

Source: Nick's explicit platform-development instruction in the Windows Aven chat, 11 December 2026. The requested behavior is separate platform worktrees, mandatory updates from main before new implementation, and commits and pushes of confirmed features to their platform branches. The path and branch conventions implement that instruction using Git worktrees. No third-party implementation, artwork or dependencies were introduced. The setup verifies checkout identity, main ancestry and documentation links; it does not claim that a fresh product build has been qualified from every listed worktree.
