# Aven release planning

These workflows prepare macOS Apple Silicon releases. A release PR freezes the reviewed source and copy. Signing, notarization, verification, publication and feed promotion are separate steps. A feature merge alone cannot publish an update.

## Contributing

Add one uniquely named file under `changes/` per change. For example, `changes/sidebar-focus.md` contains two lines.

```text
macos fix
Closing a background tab keeps keyboard focus on the current page.
```

Use a lowercase slug with hyphens. Choose `all` or a comma-separated list from `macos,windows,linux,ios,android`. The second word specifies the type.

| Type | Effect |
|---|---|
| feature | Suggest the next minor version |
| fix | Suggest the next patch version |
| security | Suggest a patch and request urgent handling |
| chromium | Suggest a patch for a reviewed Chromium change |
| internal | Keep the engineering history entry and omit it from in-app cards |

Write a short plain sentence without URLs, raw markup or private details. Fragments remain in Git so future targets can use their own release boundaries. Never change a published fragment. Add a correction for a shipped change. Remove the original unreleased fragment before shipping a revert and include a new fragment describing the revert. The PR check expects a new fragment. The check compares against the last published macOS tag to catch changes to shipped fragments.

## Releasing from main

1. For launch, review `releases/launch/macos.md` and choose **Actions → Plan macOS release → Run workflow** on main. The proposed first version is `macos/v1.0.0`. Later pushes to main refresh a single `automation/release-macos` branch when user-facing changes exist. Stable macOS tags are selected numerically from published non-prerelease GitHub releases.
2. Use the draft PR or the comparison link in the Actions summary. GitHub can prevent its workflow token from creating a PR. In that case the branch is still prepared. For automatic PR creation, an administrator can configure a repository-scoped automation identity with contents and pull request write access via `AVEN_RELEASE_PR_TOKEN`. No automatic approval or merge is implemented.
3. Review the exact base, engine pin, release scope, contributors and notes. Features take precedence over fixes for versioning. The manual workflow also allows an explicit major, minor or patch choice and an urgency override. Review the final proposal before merging, especially after later main pushes. The planner keeps a merged plan pending until that target publishes.
4. Edit only `releases/macos/notes.md` for wording. The handoff replaces the generated opening of the changelog with the reviewed copy. Manual commits stop automatic branch replacement. If main changed, preserve the edits, regenerate against the new base and reapply them. Merge or squash the up-to-date release PR into main. Avoid rebase-merging multiple commits. A stale plan or unrelated file change fails the handoff.
5. The successful push run produces `release-macos-<merge SHA>`. The candidate, release plan, site record, notes and changelog contain public metadata only. Give the controller this workflow run ID. No tag, distribution or signed update feed is produced by this repository workflow.

## Chromium

For a patch on the current branch, run **Propose macOS Chromium patch** with the reviewed version and exact Gitiles commit. The action verifies both upstream tags and prepares the lock and a release note. Verify availability, dependencies, overlay compatibility, build and smoke tests before merge. New branches or milestones require separate review. See [Chromium updates](CHROMIUM_UPDATES.md).

## Preview and checks

With the GitHub CLI signed in and full main history plus tags available, run `python3 tools/release_flow.py preview` in a clean checkout of the proposed commit. The preview reads the remote release history and writes to ignored `out/release/`. It creates no remote branches. Run `python3 -m unittest discover -s tools/tests -p 'test_release*.py'` for offline tests.

[Release checks](../.github/workflows/release-check.yml) build the existing Swift layout parser and pass a disposable manifest through the Go updater with a temporary test key. Use the [supported notes format](APP_UPDATES.md#write-and-preview-whats-new) and stay within 16 KiB of UTF-8. Do not add real keys to this repository. Protect main and require checks before activating a public release.

## Implementation sources

Reviewed 19 December 2026. The version parser and notes contract come from `updater/feed.go`, `core/Sources/AvenCore/ReleaseNotes.swift` and `tools/engine.py` at Aven `c82a6c04`. The planner uses the [GitHub release API](https://docs.github.com/en/rest/releases/releases), [commit associations](https://docs.github.com/en/rest/commits/commits#list-pull-requests-associated-with-a-commit) and [official Chromium tags](https://chromium.googlesource.com/chromium/src/+refs). See `tools/release_plan.py`, `tools/release_flow.py`, `tools/chromium_roll.py` and their focused tests.
