# Aven release planning

These workflows prepare macOS Apple Silicon releases. A release PR freezes the reviewed source and copy. Signing, notarization, verification, publication and feed promotion are separate steps. A feature merge alone cannot publish an update.

## Contributing

[Documentation-only changes](../CONTRIBUTING.md#documentation-only-changes) need no release fragment. For other contributions, add one uniquely named file under `changes/` per change. For example, `changes/sidebar-focus.md` contains two lines.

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

1. For launch, review `releases/launch/macos.md` and choose **Actions → Plan macOS release → Run workflow** on main. The first release used `macos/v1.0.0`. Later pushes to main refresh a single `automation/release-macos` branch when user-facing changes exist. The planner selects the latest Stable version numerically across `stable/v` and historical `macos/v` tags from published non-prerelease GitHub releases.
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

## Required checks for main

See the [macOS queue study and proposed runner comparison](MACOS_RUNNER_COMPARISON.md) before considering a runner change. The comparison requires separate approval.

On pushes to `main`, Aven CI looks for the closest successful push of this workflow at or before the push base. The planner checks the latest 20 successful pushes against up to 100 first-parent ancestors. It includes every path touched since that commit, even changes later reverted, and keeps the current push's own diff. This can repeat successful jobs from a cancelled run. A documentation-only successor still runs pending checks. Missing or unverified history selects every job. Git failures that prevent planning block the gate. The plan summary identifies the baseline and any checks added to the current diff. Manual runs and push retries have separate concurrency groups so they cannot cancel normal pushes.

The [timing report](../tools/ci_timing.py) uses Python 3.10+ and an authenticated GitHub CLI with read access. Run these commands at the repository root to compare recent runs or replay the metadata for a specific pair.

```sh
python3 tools/ci_timing.py --limit 20
python3 tools/ci_timing.py --run 52113294770 --run 52120964175
```

Read PR and push tables separately. Required time runs from workflow creation through the latest attempt's gate, including retry delays. Only first-attempt successes enter its median. Job statistics include all attempts except skips. Wait runs from job creation to runner start. Runner minutes sum observed execution intervals, including parallel jobs and cancelled work. They do not predict billing. Jobs without runners contribute outcomes only. Incomplete or inconsistent intervals stay out of their respective medians and totals. Counts in parentheses show available observations. The macOS job summary separates the Swift test build from XCTest elapsed time when the tools report both.

On 28 December 2026 the maintainer requested timing and cancellation coverage after [a cancelled push](https://github.com/quiddance/aven/actions/runs/52113294770) and [a green successor](https://github.com/quiddance/aven/actions/runs/52120964175) with only planning and the final gate. See the [planner](../tools/ci_plan.py), [timing tests](../tools/tests/test_ci_timing.py) and GitHub's [workflow runs](https://docs.github.com/en/rest/actions/workflow-runs) and [job metadata](https://docs.github.com/en/rest/actions/workflow-jobs).

For PRs, Aven CI and the release preview compare the tested merge tree with its base using a complete Git diff, including deleted and renamed files. For a nonempty diff containing only [documentation](../CONTRIBUTING.md#documentation-only-changes), the planner selects no component jobs and skips Chromium inspection. The required **preview** check reports the scope and skips release tests, fragment validation, preview generation and the Swift and Go checks. The workflows still report to branch protection. Manual runs keep their full scope.

For other PRs the release preview checks the change note and release metadata. The **Aven required checks** job waits for each selected build and test. A skipped selected job, cancellation, missing plan or failure blocks the result. An unrelated component may be skipped. The check summary estimates Chromium work using the same macOS inputs as the release plan. A dependency or toolchain mismatch on the trusted build host can change the final decision.

PRs run on GitHub-hosted machines without private runners, production credentials or shared engine cache writes. Applicable checks cover the macOS Swift client and guardian, portable core on Linux and Windows, Go updater, VPN, content blocker, tooling, and Chromium pins and patch structure. Chromium compilation is reserved for trusted builds. The macOS client check builds the Swift products without linking a full browser distribution. Use a manual Aven CI run to exercise all components.

Source basis on 19 December 2026 includes the maintainer's PR cost and test requirements, release_plan.MAC at 7e21aee8 and the existing core and VPN workflows. See tools/ci_plan.py, tools/tests/test_ci_plan.py and .github/workflows/ci.yml.

On 20 December 2026 the maintainer requested a documentation-only exception. Aven `c62f2faf` used [packaged VPN Markdown](../tools/vpn.py) and [Markdown release inputs](../tools/release_plan.py), so the [planner](../tools/ci_plan.py) checks paths as well as file types. See the [planner tests](../tools/tests/test_ci_plan.py), [release workflow](../.github/workflows/release-check.yml) and [GitHub’s skipped job behavior](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-jobs-with-conditions).

The **macOS build and tests** job builds AvenUI and CustosGuardian in release mode. In parallel, `swift test -c release list` prepares the test bundle and lists the tests. Both builds must succeed before `swift test -c release --skip-build` runs the full suite once. The job compares the XCTest case names with the inventory and reports skips, failures and timings. Any failed test, incomplete XCTest report or process error blocks the merge, including failures already present on main. The aggregate job checks that the Mac job succeeded whenever selected.

On 28 December 2026, the QUI-391 benchmark at Aven `3afb2166` showed SwiftPM changing the compiler flags for `@testable` imports and replacing both release products in a shared build directory. [The CI driver](../tools/ci_swift.py) keeps ordinary release products in a temporary directory and uses the existing SwiftPM directory for tests. Only the public module cache is eligible for Swift build caching across jobs. The separate instrumented Swift analysis still builds from source. See the [driver tests](../tools/tests/test_ci_swift.py) and [workflow](../.github/workflows/ci.yml).

This policy follows the maintainer's 19 December 2026 decision after [the base run](https://github.com/quiddance/aven/actions/runs/50511011862/job/155855148648) exposed existing failures. It replaces the comparison in Aven b6b42336. See tools/ci_swift.py and tools/tests/test_ci_plan.py.

### macOS suite verification

On 19 December 2026 the [first strict run](https://github.com/quiddance/aven/actions/runs/50512847438/job/155860814686) reported 12 failed cases. [Earlier runs](https://github.com/quiddance/aven/actions/runs/50512334228) also showed timing-sensitive download and theme fixtures. Reproduce on the isolated macOS runner with the full suite. Keep the same failure policy for test changes and product changes.

The fixture updates in `platforms/macos/Tests` use Aven 10ea6ae6 as their reference. Essential address submissions open a separate tab, whereas editing a folder pin navigates it in place. See [Essential navigation](UI_BEHAVIOR.md#essentials-pinned-sections-and-tab-rows) and `EssentialNavigationTests`. The shared workspace preserves the portable quit preference covered by `GeneralBrowserPreferencesTests`. The separate macOS prompt preference is covered by `AvenPromptTests`.

Quick View tests provide the source tab used by `GlanceCoordinator` and `QuickViewHost`. The download fixtures verify the indexed file identity and check animation under both motion settings. Split geometry assertions compare each coordinate and size to within one billionth of a point to accommodate rounding in the three-pane layout. These tests use Aven's own models, SwiftUI views and AppKit fixtures. They do not require Chromium.

## Unsigned Windows Nightly

For a private Windows candidate, stage a dedicated pinned Chromium checkout
with `platforms/desktop/build.py`, the normal [Windows inputs](../platforms/windows/README.md#build-and-run)
and `--windows-nightly`. Rebuild the launcher and engine together. Do not
rename a stable build or reuse a development runtime. Stage Aven.exe with
both Swift bridges and their runtime, WinUI, the content blocker, Custos,
notices and Chromium runtime dependencies. Copy every file listed in
`tools.package_update.WINDOWS_NOTICES` from the staged output. The validator
compares `Aven-LICENSE.txt` and `Aven-NOTICE.txt` with the source revision’s
`LICENSE` and `NOTICE`. Keep the updater and its settings out of this archive.
Validate the fresh tree with
`tools.package_update.check_windows_runtime(root, "amd64", list(root.rglob("*")), nightly=True)`
for x64. Finalize sandbox access with the [installation helper](../platforms/windows/install_access.ps1)
before testing the extracted app in an isolated account.

The maintainer requested unsigned Windows pipeline tests on 27 December 2026.
The [staging tool](../platforms/desktop/build.py) selects the [Nightly identity](../platforms/windows/chromium/nightly/installed_channel.h)
for the existing Aven executable rules at `8d3772ae`. On 28 December 2026,
[package tests](../tools/tests/test_windows_updater_package.py) extended the
notice checks from `32842569` to unsigned x64 and ARM64 fixtures. These candidates have
no public release or feed approval. [Windows qualification](../platforms/windows/README.md#release-qualification)
and distribution review remain separate.

### Nightly installer

Use the [installer builder](../tools/windows_installer.py) with Python 3.11+, the .NET SDK and .NET Framework 4.8 reference assemblies. Build the matching x64 browser first. Supply the complete staged payload with its offline runtime, `windows-runtime.json`, WebView2 license and notices, Windows App SDK license and notices and Aven license and notices. Include exactly one channel manifest. Set `channel` to the selected channel, `os` to `windows`, `arch` to `x64`, `signed` to false and `version` to a real Nightly date or three-part Stable version.

```sh
# Nightly.json in the payload
python3 tools/windows_installer.py --channel nightly nightly-payload.zip nightly.exe
# Stable.json in a separate private test payload only
python3 tools/windows_installer.py --channel stable stable-payload.zip stable.exe
```

Only the Nightly lane can publish. Ship the verified EXE and source kit in the joint release. Keep the intermediate archive private. The browser identity comes from the engine build. A different manifest cannot turn a Nightly browser into Stable.

The 29 December 2026 dependency review used the [WinUI 2.6.5 dependency list](https://www.nuget.org/packages/Microsoft.WindowsAppSDK.WinUI/2.6.5), the [SDK metapackage](https://www.nuget.org/packages/Microsoft.WindowsAppSDK/2.6.5), NuGet manifests and the source of Aven's Windows client at be9b1f5a. Keep WinUI, Foundation, InteractiveExperiences and the declared WebView2 SDK library. Preserve localized resources. The base package supplies build infrastructure. The separate AI, machine learning, search, widgets and DWriteCore packages have no direct Aven use or required edge from those WinUI packages. The offline fixture launched without their 55 runtime files. Recheck every package and license when changing these pins. Retain license and notice files even for components whose functionality Aven does not expose.

The [combined agreement](../platforms/windows/Installer/Agreement.txt) is followed by the full Windows App SDK, WebView2 and Aven licenses. Keep component restrictions scoped to their respective owners. The SDK distribution requirements in [release qualification](../platforms/windows/README.md#release-qualification) still apply. A successful test is not legal clearance.

Run the unsigned EXE in a clean Windows account. Check consent, cancellation, first launch, verified sandbox access, upgrade with Nightly closed, refusal while running and uninstall. The signed Nightly feed can list the Windows installer for manual download. The Windows client has no automatic updater.

On 29 December 2026 the maintainer requested a fixed-size branded installer. The implementation uses Aven 9d0f6192, the existing [Windows assets](../platforms/windows/Assets/README.md), the file identity and sandbox rules in [install_access.ps1](../platforms/windows/install_access.ps1), Windows Presentation Foundation and the published Windows Nightly 2026.12.29 as a test payload. See [Windows setup](UI_BEHAVIOR.md#windows-nightly-setup).

## Apple silicon Nightly

The release controller can take one daily snapshot of passing main. Nightly uses the Chromium revision already in that snapshot. It reuses a verified distribution engine or builds incrementally from matching cache layers. A missing or incompatible cache stops Nightly before any cold build. Normal release and security work own engine refreshes. Unchanged macOS inputs can skip a day.

Nightly uses numeric UTC year.month.day versions and immutable `nightly/v<version>` prereleases. Its releases, updater feed, key and change-note baseline are independent of stable. A separate channel still requires distribution approval, signing, notarization, install and update checks before publication.

Source basis, 26 December 2026. Maintainer request for daily main builds using existing artifacts without cold builds, Aven 7f944447, the macOS distribution controller and the Chromium ProductDirNameForBundle behavior in chrome/common/chrome_paths_mac.mm at local revision 6449d9f9a6a906edff724b7b220199b3fde4615c. BrowserDistribution.swift, BrowserUpdater.swift and updater/main.go handle app identity and storage. The profile_cookie_link.inc delimiter check uses a bounded string view for the existing character set following a compiler failure on main. The browser preserves Chromium’s existing system Safe Storage service name. Channel-specific profiles do not create a separate OS account or system security boundary. No proprietary third-party implementation research was used.

## Discord announcements

[Announce Aven releases](../.github/workflows/discord-releases.yml) runs when GitHub publishes a public release from a supported tag containing the workflow. New releases use `stable/v` and `nightly/v`. Historical `macos/v` and `macos-nightly/v` tags remain valid in their original channels. Both channels use the same [formatter](../tools/release_discord.py). Titles contain Aven, the channel and the version. Drafts, edits, other prereleases and unrelated tags stay quiet.

The published GitHub release event supplies the download list. The signed feed can lag publication. Installer metadata for manual Windows downloads first appears in the new joint Nightlies. The formatter links each uploaded installer for that exact version once, followed by release notes. For example, a joint Nightly includes the Mac DMG and the unsigned Windows EXE installer. A release containing just the DMG gets just the Mac download. The sender builds links from validated asset names under the release tag, disables mentions and omits free-form GitHub text.

Use `Aven-<version>-<platform>-<arch>[-unsigned].<format>` for public installers. Keep source kits, symbols, updater archives and metadata distinct. Extend the formatter and tests for new naming conventions. If no installer matches, the post still links to the release notes. If the links exceed Discord's embed description limit, a single link opens all downloads and notes.

To set up or rotate delivery, create an incoming webhook in the read-only releases channel. Restrict the GitHub environment `discord-releases` to the tag patterns `stable/v*` and `nightly/v*` (retain `macos/v*` and `macos-nightly/v*` for historical runs) and set its Actions secret `DISCORD_WEBHOOK_URL` to the copied URL using the hidden prompt below. Retire the old webhook after verifying the replacement.

```sh
gh secret set DISCORD_WEBHOOK_URL --env discord-releases --repo quiddance/aven
```

Run the [offline tests](../tools/tests/test_release_discord.py) with the release checks above. After publication, check the channel for the linked version. If delivery fails, check the channel before rerunning the job. A timeout can occur after Discord accepts the message, and rerunning sends another copy.

Sources reviewed 27 December 2026 include the maintainer's request, Aven 7c029ea4 release planning, the public macos/v1.0.1 and macos-nightly/v2026.12.26 assets, [GitHub release events](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#release) and [Discord webhook execution](https://docs.discord.com/developers/resources/webhook#execute-webhook).

On 29 December 2026 the maintainer requested platform-neutral release titles and automatic download discovery for both channels. Checked the [GitHub release assets](https://docs.github.com/en/rest/releases/assets), the [joint Nightly](https://github.com/quiddance/aven/releases/tag/macos-nightly/v2026.12.29) and the [Mac-only Stable release](https://github.com/quiddance/aven/releases/tag/macos/v1.0.1) against the formatter in Aven 94060662 and the updated offline tests.

On 29 December 2026 the maintainer requested channel-based tags. Checked published Aven releases through Nightly 2026.12.29. The planner, Discord formatter and packaged Acknowledgments link use the channel for new tags. Published tags, asset names and updater paths stay intact. See test_release_plan.py, test_release_discord.py and LibraryAcknowledgmentsTests.swift.

### Mac runner scheduling and preview timing

On 1 January 2027, [a tooling job](https://github.com/quiddance/aven/actions/runs/53200508835/job/164746482743) waited 7,168 seconds to run for 142. [Another PR](https://github.com/quiddance/aven/actions/runs/53188923530) waited separately for the client, tooling and Folio. QUI-779 groups the selected macOS 26 checks in one job, preserving the planner's component flags. The updater and tooling share Go setup. The editor uses its own pinned SDK and Swift scratch path. The macOS 15 VPN checks stay on their original image.

On an idle pool the checks now take the sum of their runtimes. Under contention they wait for one assignment. Read individual step durations in **macOS build and tests**. The [aggregate check](../.github/workflows/ci.yml) validates the job and each component outcome against the plan, including expected skips. See [gate tests](../tools/tests/test_ci_gate.py). Re-running this job repeats all selected Mac steps.

Release previews cancel superseded revisions of the same PR. [Release history](../tools/release_flow.py) reads up to four commit associations concurrently for previews and processes them in first-parent order. Release proposals retain serial reads. A failed lookup fails generation. [Release tests](../tools/tests/test_release_plan.py) cover credits, direct commits and lookup errors. The implementation is based on Aven at 618b8344 and the workflow timings above.
