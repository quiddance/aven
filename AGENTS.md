# Aven — Clean Implementation and Research Policy

Aven is an independently developed Chromium-based browser.

This policy governs research and implementation throughout this project. Requirements, research indexes, and links to third-party internals do not authorize use of prohibited material.

1. **Keep implementation independent.** When developing Aven, do not access or use proprietary third-party binary-analysis outputs, decompiled code, pseudocode, assembly, internal class declarations, object layouts, private method signatures, or extracted implementation details. Implementers receive reviewed behavioral requirements, not raw research outputs.

2. **REA is allowed for research, subject to the output boundary.** Research may use observable application behavior, user-facing documentation, screenshots, ordinary UI interaction, and REA. Code-informed analysis is permitted only in a separate research context that prevents proprietary implementation material from reaching implementation agents or being persisted locally. Convert findings into abstract behavioral descriptions before retaining or handing them off. If REA or its provider cannot enforce that boundary, use observation-only research instead; do not request implementation-level output.

   Do not save recovered source, pseudocode, assembly, private declarations, layouts, or other implementation extracts in this checkout, `.local`, temporary files, tool caches, evidence exports, logs, or locally stored chat transcripts. Ignoring a file in Git is not sufficient. This restriction concerns proprietary third-party material, not official Chromium source, Aven's own code, or appropriately licensed dependency source.

3. **Write behavioral specifications.** Describe user actions, visible results, transitions, state changes, and edge cases. Record what was observed, what is inferred, and what remains unverified. Validate code-informed findings against observable behavior or user-facing documentation before approving them for implementation. Do not describe or reconstruct third-party proprietary implementation. Renaming symbols, translating pseudocode, or preserving recovered control flow is not behavioral abstraction.

4. **Implement independently.** Use official Chromium source and APIs, Apple platform APIs, and appropriately licensed dependencies. Choose Aven's own interfaces, data structures, algorithms, and ownership model from the behavioral requirements and those permitted sources.

5. **Use screenshots only as optional inspiration.** Screenshots show how an interface can work or look. They are not requirements, acceptance criteria (AC), pixel targets, or permission to copy assets or protected expression. Do not infer mandatory dimensions, colors, spacing, typography, icon shapes, layout, or animation timing from an image. Product requirements and AC must be stated independently in words; image-derived measurements do not become requirements merely by writing them down. This applies to existing references as well as new ones. Do not copy third-party proprietary assets, source code, internal resources, or expressive documentation. Independently author Aven's artwork, explanatory text, and visual design.

6. **Record provenance.** For each new behavioral specification and implementation, record the sources used in the relevant task notes, repository documentation, or private provenance records. Include the source URL or artifact identity/version, research date, observed behavior, and implementation references where applicable. For REA research, record the tool, target/version, question, abstract behavioral result, and limitations without retaining prohibited extracts. Keep research and implementation provenance distinct.

7. **Retain behavioral research, not implementation extracts.** Retain only behavior supported by recorded UI observations, public documentation, or explicit Aven requirements; leave implementation-only inferences out. Do not retain raw extracts or documents reproducing them, including ignored local exports, or create local archives of prohibited material. Record source provenance and any exposure honestly. Content-free artifact metadata may be kept with local audit records; a separate cleanup document is not required.

8. **Review prior provenance honestly.** Previously implemented components require provenance review. Record unresolved exposure or authorship questions. Aven’s initial local development predates its first commit. Keep versioned provenance from the initial source import without inventing retrospective history. Do not claim that converting or removing research files establishes independent authorship.

9. **Record exposure and stop using the material.** If proprietary third-party implementation material is encountered during development, stop using it and record the exposure without reproducing the material: identify the source, date, person/agent or context exposed, and potentially affected work. Continue implementation only with reviewed behavioral requirements and permitted sources. Record any removal under rule 7; do not conceal the exposure.

10. **Check before publishing.** Run copyright, license, asset-provenance, trademark, and third-party dependency checks. Resolve permissions for proprietary components separately; successful playback, a local development opt-in, or owner approval does not establish a vendor license. Preserve unresolved findings and do not describe an unchecked release as cleared.

Aven implements its written browsing requirements independently. This policy does not itself establish clean-room provenance or legal clearance.

## Temporary exception for the Eidos desktop migration

Only for QUI-506 and its migration slices, read the [migration plan](plans/eidos-desktop.md) before branching or reviewing. The maintainer authorized this exception on 30 December 2026. It takes precedence over conflicting workflow steps below and in the platform guide.

- Keep one draft root PR from `shared/QUI-506-eidos-desktop` to `main`. Start each slice in a fresh worktree from the updated root branch. Review and merge it **only into that branch**. Verify inclusion there before the next slice. Keep the root current with `origin/main`. No partial merge to main or auto-merge.
- Track both clients on the same migration issue. Skip per-client parity and fix ticket fan-out for this refactor. Shared Eidos views belong in a reusable UI layer. Keep platform chrome and native adapters. Consult the Eidos chat before any local framework workaround and delegate reusable gaps to Eidos.
- Independent, inactive implementation slices may proceed while QUI-508 is blocked. Review the [implementation and activation gates](plans/eidos-desktop.md#implementation-and-activation) separately. Keep browser routing unchanged and report unverified states. No E2E edits, skips or parity sign-off.
- Require unchanged E2E coverage and per-platform evidence for every state, interaction and transition. The maintainer waived routine PR approvals for migration slices. The project driver reviews, iterates, verifies and integrates checked slices without separate sign-off. Keep isolation, checks, branch protections and release rules. Leave final review and merge of the draft root to the maintainer and driver together. Remove this section and retire the temporary plan instructions at final review. All unrelated work follows the ordinary workflow.

## Task worktrees and pull requests

Each root agent owns one task at a time. Before starting a new task, fetch `origin/main` and read its `AGENTS.md` and [platform workflow](docs/PLATFORM_DEVELOPMENT.md). An older checkout may have stale rules.

1. Before branching, check Linear for the primary platform. Reuse a matching issue or create one. Follow the [task setup and naming rules](docs/PLATFORM_DEVELOPMENT.md#start-a-task), including the fallback if Linear is unavailable.
2. For a [new macOS feature](docs/PLATFORM_DEVELOPMENT.md#macos-feature-parity), create or reuse a linked parity issue in every other client project. Keep the written spec and Aven screenshots current through review. Each target needs its own verification and user confirmation.
3. For [any bug fix](docs/PLATFORM_DEVELOPMENT.md#bug-fix-parity), check every other client. Create or reuse a linked fix issue wherever the functionality exists. Fix all matching clients together. Where the functionality is missing, update any existing parity issue.
4. Use a fresh worktree from the fetched commit for each new task. Keep all affected clients, shared code, tests and docs on one branch and one [linked PR](docs/PLATFORM_DEVELOPMENT.md#link-the-pull-request). Leave other worktrees and unrelated edits alone.
5. Get user confirmation before committing or pushing a product feature. Follow the [review and merge rules](docs/PLATFORM_DEVELOPMENT.md#review-and-merge) for every PR, including documentation. Obtain independent higher-effort reviews of the final revision. Honor any explicit merge hold. Verify the merge commit is on the fetched `origin/main` before starting another task.

## Using skills

Use skills within Aven's research, isolation, testing and approval rules. When a step conflicts, follow Aven's procedure for that step. A PR skill can resume the current task in its own worktree. A new task always gets a fresh one.

Capture Aven screenshots in an isolated build with disposable data. Keep existing plans and design files intact unless the task calls for edits. Report any check you couldn't run and why.

## Sharing Aven work across platforms

The maintainer authorizes [sharing first-party work](docs/PLATFORM_DEVELOPMENT.md#sharing-aven-work-across-platforms) among Aven clients, their companion repositories and the corresponding Quiddance Linear projects. This includes uploading Aven screenshots from isolated, synthetic tests to relevant Linear issues and reusing them on linked parity issues without separate permission for each platform. Check the destination audience and preserve provenance. This permission does not authorize widening access, publishing private material or sharing personal data, credentials or restricted third-party material.

## Shared behavior

All non-UI behavior that can be shared across platforms must have one shared implementation. Before adding or changing a feature, check AvenCore and the relevant shared libraries. Reuse or extend the existing implementation. If a rule lives in a single client and another client needs it, move the rule into the shared layer and migrate both callers in the same change. This includes ranking, validation, command semantics, state transitions, persistence and error handling.

Keep UI, rendering and native input handling in the clients. Isolate unavoidable OS and engine calls behind adapters that supply capabilities and data to the shared logic and apply its decisions. Document genuine platform limitations and test shared behavior in the shared layer, with client tests for integration and presentation.

## UI behavior and design documentation

Read [docs/UI_BEHAVIOR.md](docs/UI_BEHAVIOR.md) and [DESIGN.md](DESIGN.md) before changing an Aven UI surface or the state, commands, or effects that drive it. Follow the platform-independent design principles in `DESIGN.md`.

In the same change, update `docs/UI_BEHAVIOR.md` for every observable addition, removal, or change. Cover entry and exit, actions and shortcuts, visibility and availability, focus and accessibility, normal and exceptional states, layout and appearance, animation and reduced-motion behavior, and any platform or capability differences that apply. Record the current implementation and verification basis with source and test references. Keep numeric values tied to the client that implements them. For a behavior-preserving refactor, check the relevant sections and refresh any affected references. Update `DESIGN.md` when an intentional design decision changes a cross-platform principle.

## Code style and checks

On a local macOS or Linux host, check `python3 tools/tool_timing.py report` once at task start. During an active [local timing sample](docs/TOOL_TIMING.md), use `python3 tools/tool_timing.py run test -- <command>` for representative non-sensitive checks, replacing `test` with the appropriate family. Keep normal test scope, permissions, isolation and full verification output. Skip timing if unavailable or opted out. Do not start or extend a sample without the maintainer's request. Use Hyperfine for safe repeatable comparisons and RTK only for routine summaries.

Follow [the code style guide](docs/CODE_STYLE.md). Install missing tools with `make setup-style`. Run `make lint FILES="path ..."` and `make format-check FILES="path ..."` on supported files you changed. For Markdown, [preview the text and check links and examples](CONTRIBUTING.md#documentation-only-changes). Builds and commits don't run style checks automatically.

Use `make fix FILES="path ..."` only on your own files. Review its edits, resolve remaining findings and run the relevant tests. Keep whole-project checks read-only (`make check-style`). Leave unrelated violations alone. Justify rule-specific exceptions and never weaken shared rules.

## Build output retention

**All Aven worktrees use the [host build guard](docs/BUILD_SESSIONS.md#host-guard).** Check `command -v cargo swift` and `make build-status` before local work. In a shell without the guard, run the current session manager explicitly. Never invoke a raw compiler driver through absolute paths, PATH changes, aliases or a stale helper to evade a lease. If an old checkout lacks the current supervisor, use the installed `aven-build` or a fresh task worktree. Keep the exact task sources. Never alter another checkout to install rules.

Use [disposable build sessions](docs/BUILD_SESSIONS.md) for local Cargo checks, focused Swift tests and supported integration suites. Run `make build-status` before and after. Use `make build-clean` for a pending session. Never share a mutable target across worktrees or start a second cache to bypass a blocked session. Keep installations, preserved SDK inputs and guest promotion under their existing managers.

Fetch `origin/main` before Chromium work. Check `make chromium-pin` or `aven-build chromium-pin` for the effective local lock. Never rewrite tracked locks to propagate a pin. Preserve candidate work and requalify stale runtimes under the [Chromium update rules](docs/CHROMIUM_UPDATES.md#one-active-chromium-version).

**Leave zero inactive intermediate builds.** The agent that builds, transfers or tests Aven owns cleanup on the Mac and in every guest it uses. This includes the common and task worktrees' `.local` directories, temporary paths, Windows and Linux. Remove disposable outputs as soon as their last test finishes, including on failure, cancellation and supersession. Do this before handoff or another build. Keep small receipts and the evidence needed to reproduce the result.

Reuse fixed slots per platform, architecture and configuration. Preserve the installed app or preview and its one verified recovery build. A test build can stay only while it has a named owner, an active test and an explicit cleanup trigger. Release it when testing ends. A failed result, an open issue or a pending PR alone never qualifies. Do not keep an extra copy after promoting a build to live use.

Follow the [mandatory cleanup procedure](docs/PLATFORM_DEVELOPMENT.md#build-cleanup). Check ownership, runtime references and process retirement under the relevant locks before removal. Protect profiles, workspaces, source, shared dependencies, required incremental caches, release artifacts and unknown data. Never sweep a whole build root. If a file is in use, its ownership is uncertain or a guest is unavailable, record the outstanding cleanup and reconcile it before reusing the affected slot. Report free space before and after on each system, any retained candidates and the cleanup result.

## Build hosts for VM testing

Build test artifacts on the macOS host for every platform tested in a VM, cross-compiling for the guest OS and architecture. Use VMs for installation, execution, debugging and verification, not compilation. A macOS-hosted build still produces the target platform's binaries; do not substitute a macOS application for a Linux or Windows artifact. Keep native host tools and pinned target SDKs/sysroots explicit. If a target cannot yet build on macOS, report the missing capability and qualify the cross-build path rather than silently falling back to an on-VM build.

Use `tools/engine.py`, `platforms/desktop/build.py` or the qualified `make linux-build` path. Staging, GN and Ninja must run under the same shared Chromium lease. Direct compiler launches, private build-host scripts and independent lock files cannot replace that lease. Check the pin with `make chromium-check` before a new engine build. Stop on a mismatch or pending producer. Reconcile it under the documented procedure.

Serialize Chromium compilation across all platform chats, including host cross-builds. Checkpoint the exact owned producer and verify compiler retirement before handing over the slot. Preserve the guest preview, profile, current build, rollback and reusable caches during build-host migration. This policy records the user's cross-platform VM-testing decision of 3 December 2026; it does not imply every platform's host build is already qualified.

## Linux live preview

Keep one Aven preview browser running in the Ubuntu Linux VM. After meaningful Linux changes, run `make linux-build` from the host checkout to build and gracefully relaunch the preview. Use `make linux-run` to relaunch the latest successfully built version without compiling. Use these standard commands instead of ad hoc build/kill/launch sequences. Preserve its persistent profile and keep the current browser available while compiling; never overwrite its running binaries. Use the existing `aven-linux-preview.service` rather than launching duplicate preview instances. Follow the guest paths, service commands and rollback procedure in [platforms/linux/README.md](platforms/linux/README.md#persistent-vm-preview). Disposable test browsers may run separately but must be closed afterward. Leave the preview running at handoff; if a build fails, retain or restore the last working preview.

## Personal browser and test isolation

Keep the user's stable running Aven, its binaries, profile and workspace untouched while developing or testing a change. Build and test in a separate, bounded candidate slot with disposable test profiles and workspaces; never use the personal browser for experiments, diagnostics that change state, or E2E actions. Verify the exact owned application path and process before launch, control or cleanup so a test cannot attach to or close a personal instance. A build-operation lease does not authorize interference with that instance.

Only replace or relaunch the personal browser after the implementation and applicable verification are complete and the change is ready for the user to test, following the user's standing relaunch authorization. An explicit request to relaunch sooner can override that timing. If a required test capability is missing, report it and preserve the stable browser instead of using it as the test environment. This records the user's 7 December 2026 instruction and also applies to ad hoc scripts and recovery from a failed test launch.

Always start the personal macOS browser through Launch Services at `/Applications/Aven.app`, including updates and rollback. Verify the installed link against the signed build before opening it. Preserve the resolved app folder and its file ID across updates so the Dock pin stays valid. Use the managed in-place updater after normal quit and keep spare builds separate. Never launch the personal browser from a build slot or use the installed link for tests. Use the [managed launcher](docs/CHROMIUM_UPDATES.md#macos-launch-paths) for saved profile overrides. Never start the personal browser executable directly from a script or attach a persistent Python monitor. Keep diagnostics, test flags and remote debugging on an isolated candidate with disposable data.

## macOS end-to-end tests

Run [macOS smoke tests](docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop) with disposable profiles. For a local run, unset `AVEN_SMOKE_VM` and choose one suite from `LOCAL_HEADLESS_SUITES` in [the runner](tools/smoke.py), for example `--history-only --headless`. The runner checks the build's hidden-window support before launch.

Use the hidden Tart guest (`aven-test`, started with `--no-graphics`) for focus, activation, window or popup presentation and system dialogs. If the guest or tooling is unavailable, run the non-UI checks and report the gap. Only use `--headed` on the host after explaining why neither hidden mode can test that behavior. These rules also apply to ad hoc scripts and new runners.

The full Swift suite includes window tests. Both `engine.py dev` and `engine.py verify` run it. Run only reviewed non-window tests on the user's desktop. Run full tests in an isolated session and keep compilation on the host.
