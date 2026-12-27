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

## Task worktrees and pull requests

Each root agent works on one task for one primary platform at a time. For every change request, check Linear before branching when you have access. Verify a supplied ticket or search for an existing issue covering the requested behavior on that platform. Reuse a match, including for follow-ups. If none exists, create one in the Aven project for the requested platform. Use the Quiddance team for repository-wide work without a platform project.

Start each task in a fresh worktree from the latest `origin/main`. Use one PR per task. Name the branch `<platform>/<TICKET>-<short-description>`, for example `macos/QUI-180-capture-activity`. Keep the Linear identifier uppercase, the platform and description lowercase, and separate description words with hyphens. Use `shared/` for repository-wide work and omit the `codex/` prefix. Title the PR `<type>(<platform>): <TICKET> <description>`, for example `feat(macos): QUI-180 Show camera and microphone sessions in the sidebar`. Use `fix`, `feat` or `chore` and a short description of the change. If Linear is unavailable, use a known ticket ID or omit the ID from both names and report the missing link. Never invent a ticket.

Use the [Linear linking rules](docs/PLATFORM_DEVELOPMENT.md#link-the-pull-request) in the PR description. Verify the link and check the ticket status after merge.

Whenever a task adds a macOS feature, [track parity in Linear](docs/PLATFORM_DEVELOPMENT.md#macos-feature-parity) from the start. Create or reuse one linked issue per feature in every other Aven client project. Cover Windows and Linux now and add mobile as those projects open. Update each description throughout implementation and review with final decisions, current Aven screenshots and a complete written specification for implementation, design, behavior, animations, transitions and testing. Keep each platform's completion independent of the macOS merge.

For every bug fix request, [check all other Aven clients](docs/PLATFORM_DEVELOPMENT.md#bug-fix-parity) regardless of where the bug was reported. For each client that implements the affected functionality, create or reuse a linked fix issue in its project. Fix all matching clients together in the same worktree and PR. Where the functionality is missing, update any existing parity issue with the corrected behavior and regression checks.

Cross-platform work is allowed in the task worktree. Include all affected clients, shared libraries, tests and documentation together. Leave other agents' checkouts and unrelated changes untouched. Resolve overlapping edits during PR integration and rerun the affected checks.

For product features, obtain user confirmation before committing and pushing the feature. Documentation-only changes can proceed directly to review.

When the work is complete, launch independent review agents at higher reasoning effort to check the final diff for safety and regressions. Resolve their findings and have them confirm the revised change is safe. Once the required checks and reviews pass, the root agent may merge the reviewed revision into `main` without another permission request. Check the target branch and require the reviewed head commit when merging. Do not bypass repository protections.

Before starting the next task, verify that this task’s PR has merged into `main` and that the merge commit is present on the fetched branch. A push, passing CI, approval or a closed but unmerged PR does not satisfy this requirement. Keep parity gaps open until the user confirms the feature. Follow [Platform development](docs/PLATFORM_DEVELOPMENT.md) for the full workflow and shared build rules.

## Sharing Aven work across platforms

The maintainer authorizes [sharing first-party work](docs/PLATFORM_DEVELOPMENT.md#sharing-aven-work-across-platforms) among Aven clients, their companion repositories and the corresponding Quiddance Linear projects. This includes uploading Aven screenshots from isolated, synthetic tests to relevant Linear issues and reusing them on linked parity issues without separate permission for each platform. Check the destination audience and preserve provenance. This permission does not authorize widening access, publishing private material or sharing personal data, credentials or restricted third-party material.

## Shared behavior

All non-UI behavior that can be shared across platforms must have one shared implementation. Before adding or changing a feature, check AvenCore and the relevant shared libraries. Reuse or extend the existing implementation. If a rule lives in a single client and another client needs it, move the rule into the shared layer and migrate both callers in the same change. This includes ranking, validation, command semantics, state transitions, persistence and error handling.

Keep UI, rendering and native input handling in the clients. Isolate unavoidable OS and engine calls behind adapters that supply capabilities and data to the shared logic and apply its decisions. Document genuine platform limitations and test shared behavior in the shared layer, with client tests for integration and presentation.

## UI behavior and design documentation

Read [docs/UI_BEHAVIOR.md](docs/UI_BEHAVIOR.md) and [DESIGN.md](DESIGN.md) before changing an Aven UI surface or the state, commands, or effects that drive it. Follow the platform-independent design principles in `DESIGN.md`.

In the same change, update `docs/UI_BEHAVIOR.md` for every observable addition, removal, or change. Cover entry and exit, actions and shortcuts, visibility and availability, focus and accessibility, normal and exceptional states, layout and appearance, animation and reduced-motion behavior, and any platform or capability differences that apply. Record the current implementation and verification basis with source and test references. Keep numeric values tied to the client that implements them. For a behavior-preserving refactor, check the relevant sections and refresh any affected references. Update `DESIGN.md` when an intentional design decision changes a cross-platform principle.

## Code style and checks

Follow [docs/CODE_STYLE.md](docs/CODE_STYLE.md) and the repository formatter/linter configurations for new and changed code. Install the development tools with `make setup-style`; use `make lint FILES="path ..."` and `make format-check FILES="path ..."` for your task's files. `make fix FILES="path ..."` applies safe Ruff fixes and formatting, then reports remaining lint findings; review all edits and run the relevant behavior tests.

This is a shared repository with concurrent agents in separate task worktrees. Do not format or auto-fix another agent's files, run whole-project write commands during feature work, or clean up unrelated existing violations. Full-project read-only checks are available through `make check-style`; existing code has not been reformatted or baselined. Keep formatter changes scoped to files you own for the task, use justified rule-specific exceptions, and do not weaken shared rules to hide findings. No style checks run automatically during builds or commits.

## Build output retention

**Leave zero inactive intermediate builds.** The agent that builds, transfers or tests Aven owns cleanup on the Mac and in every guest it uses. This includes the common and task worktrees' `.local` directories, temporary paths, Windows and Linux. Remove disposable outputs as soon as their last test finishes, including on failure, cancellation and supersession. Do this before handoff or another build. Keep small receipts and the evidence needed to reproduce the result.

Reuse fixed slots per platform, architecture and configuration. Preserve the installed app or preview and its one verified recovery build. A test build can stay only while it has a named owner, an active test and an explicit cleanup trigger. Release it when testing ends. A failed result, an open issue or a pending PR alone never qualifies. Do not keep an extra copy after promoting a build to live use.

Follow the [mandatory cleanup procedure](docs/PLATFORM_DEVELOPMENT.md#build-cleanup). Check ownership, runtime references and process retirement under the relevant locks before removal. Protect profiles, workspaces, source, shared dependencies, required incremental caches, release artifacts and unknown data. Never sweep a whole build root. If a file is in use, its ownership is uncertain or a guest is unavailable, record the outstanding cleanup and reconcile it before reusing the affected slot. Report free space before and after on each system, any retained candidates and the cleanup result.

## Build hosts for VM testing

Build test artifacts on the macOS host for every platform tested in a VM, cross-compiling for the guest OS and architecture. Use VMs for installation, execution, debugging and verification, not compilation. A macOS-hosted build still produces the target platform's binaries; do not substitute a macOS application for a Linux or Windows artifact. Keep native host tools and pinned target SDKs/sysroots explicit. If a target cannot yet build on macOS, report the missing capability and qualify the cross-build path rather than silently falling back to an on-VM build.

Serialize Chromium compilation across all platform chats, including host cross-builds. Checkpoint the exact owned producer and verify compiler retirement before handing over the slot. Preserve the guest preview, profile, current build, rollback and reusable caches during build-host migration. This policy records the user's cross-platform VM-testing decision of 3 December 2026; it does not imply every platform's host build is already qualified.

## Linux live preview

Keep one Aven preview browser running in the Ubuntu Linux VM. After meaningful Linux changes, run `make linux-build` from the host checkout to build and gracefully relaunch the preview. Use `make linux-run` to relaunch the latest successfully built version without compiling. Use these standard commands instead of ad hoc build/kill/launch sequences. Preserve its persistent profile and keep the current browser available while compiling; never overwrite its running binaries. Use the existing `aven-linux-preview.service` rather than launching duplicate preview instances. Follow the guest paths, service commands and rollback procedure in [platforms/linux/README.md](platforms/linux/README.md#persistent-vm-preview). Disposable test browsers may run separately but must be closed afterward. Leave the preview running at handoff; if a build fails, retain or restore the last working preview.

## Personal browser and test isolation

Keep the user's stable running Aven, its binaries, profile and workspace untouched while developing or testing a change. Build and test in a separate, bounded candidate slot with disposable test profiles and workspaces; never use the personal browser for experiments, diagnostics that change state, or E2E actions. Verify the exact owned application path and process before launch, control or cleanup so a test cannot attach to or close a personal instance. A build-operation lease does not authorize interference with that instance.

Only replace or relaunch the personal browser after the implementation and applicable verification are complete and the change is ready for the user to test, following the user's standing relaunch authorization. An explicit request to relaunch sooner can override that timing. If a required test capability is missing, report it and preserve the stable browser instead of using it as the test environment. This records the user's 7 December 2026 instruction and also applies to ad hoc scripts and recovery from a failed test launch.

Always start the personal macOS browser through Launch Services at `/Applications/Aven.app`, including updates and rollback. Verify the installed link against the signed build before opening it. Preserve the resolved app folder and its file ID across updates so the Dock pin stays valid. Use the managed in-place updater after normal quit and keep spare builds separate. Never launch the personal browser from a build slot or use the installed link for tests. Use the [managed launcher](docs/CHROMIUM_UPDATES.md#macos-launch-paths) for saved profile overrides. Never start the personal browser executable directly from a script or attach a persistent Python monitor. Keep diagnostics, test flags and remote debugging on an isolated candidate with disposable data.

## macOS end-to-end tests

Run macOS end-to-end tests headlessly by default. The native import and history suites in `tools/smoke.py` run locally with hidden windows and application activation disabled. Use `--arc-import-only` or `--history-only`; `--headless` explicitly requires a locally supported suite. The runner refuses old builds that cannot honor the hidden-window protocol before launching them.

Tests requiring real focus, activation, popup/window presentation or system dialogs use the existing Tart macOS guest with `--no-graphics`, not the user's desktop. Other smoke suites default to `aven-test`; `AVEN_SMOKE_VM` explicitly selects a guest for any suite. Follow [the setup and runner instructions](docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop).

Do not silently fall back to visible host UI when a suite, guest or tool is unavailable. Complete non-UI checks and report the missing capability. A visible macOS run is an exception only when the specific behavior cannot be checked locally with hidden windows or in the hidden guest; explain that necessity before running and use the explicit `--headed` option. Keep test profiles disposable and never automate the user's browser profile. This policy applies to ad hoc UI scripts and newly added E2E runners too. Unfiltered Swift tests (including the full suites in `engine.py dev`/`verify`) contain window/focus tests: do not run those on the user's desktop; select reviewed non-window tests locally or execute the full command in the isolated test session. Compilation remains on the host. This policy is macOS-only; other platforms keep their existing testing policy.
