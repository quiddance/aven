# Aven desktop migration to Eidos

**Migration in progress · 30 December 2026 · QUI-506**

The goal is that an existing user cannot tell which implementation is running. Compare macOS to macOS and Windows to Windows. Preserve each platform’s features, layout, shortcuts, native behavior, motion and timing. Build shared components that other clients can adopt without porting those clients in this project.

**Close the feature gaps in both directions (QUI-539).** The [coverage and gap register](eidos/README.md) assigns the union of current features to shared components. Preserve existing flows on each platform. Add missing behavior with that platform’s presentation and motion. Require both hosts to pass the same functional cases. Preserve familiar appearance and behavior through shared Eidos controls. Reserve native code for capabilities that require it. Ask the maintainer about ambiguous differences or platform limitations. No unresolved gap can pass cutover.

## Who owns the application?

**Recommend embedding Eidos in both existing applications.** Aven owns startup and the browser. Eidos can own whole sections of the interface, including everything inside a native window where the evidence supports it. This decision separates the amount of shared UI from the choice of process entry point.

| Decision criterion | Embed Eidos | Start a standalone Eidos app |
| --- | --- | --- |
| Window and engine lifetime | Keep Aven’s existing application delegate, Windows dispatcher, Chromium host and shutdown sequence. | Eidos provides startup and windows. Prove Chromium initialization, child processes, page hosting, multiple windows and teardown under the new owner. |
| Native appearance and animation | Keep the macOS title area and Windows top bar with its address bar. Migrate their shared children independently. | Recreate the shell integrations and verify caption behavior, materials, gestures and motion before comparing shared views. |
| Test and rollback boundary | Exercise the same executable contracts and replace one component at a time in isolated builds. | Requalify launch, automation, packaging, upgrades and recovery together. A standalone gallery cannot prove browser behavior. |
| Long-term cost | Two small native hosts require explicit ownership, focus, sizing and event contracts. | A common entry point may simplify a new client. Browser and OS adapters still need platform-specific integration. |

**Decision gate · QUI-510.** Use the [desktop host inventory](eidos/desktop-hosts.md) to check both startup paths. Compare the same Find in Page view and browser journey on both platforms under each viable startup model. Document a disqualifying constraint with source evidence if a route cannot host that journey. Measure startup, input latency, frame pacing, memory and teardown against native runs. Record the selected owner, tested revisions and rejected assumptions before production porting. Reopen the decision if embedding cannot preserve a required interaction or imposes unavoidable duplicate UI after Eidos consultation. A standalone route must meet the same tests before replacing either shell.

### Ownership boundaries

- **AvenCore and existing shared libraries** own policy, ranking, commands, browser state, persistence and validation. Keep one source of truth. Supply scoped snapshots with stable identities and handle typed user actions once. Never expose engine handles to portable views.
- **Shared Rust/Eidos UI** owns reusable composition, local presentation state, semantic controls and accessibility, localized text, shared assets and platform-specific presentation parameters. The sidebar, Library, Settings and command bar each have one implementation. Use explicit capabilities and native slots for differences. Test reusable components without importing AppKit or WinUI.
- **Small host adapters** own OS and Chromium calls, focus handoff, event delivery, window positioning, system dialogs and unavoidable native input or window integration. On macOS mount an Eidos root in AppKit or a SwiftUI coordinator. On Windows mount the root in the existing WinUI tree. Preserve the title bar, address field placement, drag regions and system controls. Keep one host per independently mounted surface, reuse the runtime and cancel callbacks before closing on the UI thread.
- **Eidos** owns reusable framework capabilities. Before adding a missing primitive, local shim or workaround, consult the Eidos embedding chat with a minimal synthetic example and expected behavior on each host. Record the answer on the slice. If reusable, delegate to Eidos, link the upstream issue as a blocker and verify its supported revision on both hosts. Keep an Aven-specific adapter only after recording why it belongs here. No answer means that part stays blocked.

## One application codebase

**Maintainer clarification, 1 January 2027.** Unifying the codebase is the primary goal. Build each control and its composition once for every supported platform. Start with built-in Eidos controls and compose shared Aven components in Rust. Keep the same hierarchy, actions, state and tests wherever possible. Supply genuine differences such as available commands, placement, shortcut labels and motion through capabilities. Preserve intentional platform UI such as the Windows title and address bar.

Before accepting native UI code, identify the OS operation that Eidos cannot perform and record the reason in the ticket. Consult Eidos first and delegate reusable gaps there. Keep the remaining adapter limited to that operation. Reviewers should reject a second implementation of a component or business rule even if its screenshots match. This also applies to later platforms.

Embedding describes how a process starts. The target is **one shared window composition**. Both hosts mount the same Rust/Eidos root. It assembles navigation, sidebar, Library, Settings, command bar, overlays and a slot for web content. Platform inputs choose placement, native controls and motion. Independent embedded sections may coexist during migration. Two permanent screen trees or two application controllers fail this plan.

1. **Inventory decisions first (QUI-537).** Trace a gesture through action, state, effect, completion and recovery. Inspect [AvenStore](../platforms/macos/Sources/AvenKit/AvenStore.swift), [AvenCore](../core/Sources/AvenCore), [desktop bindings](../core/Sources/AvenCoreDesktopBridge), WinUI and Chromium adapters. The [older inventory](avenkit-inventory.md) is a starting point. Record each rule’s owner, duplicates, extraction ticket and test.
2. **Move policy before views (QUI-538).** Reuse the existing Swift core and shared libraries. Extract portable decisions from AvenKit and Windows into the appropriate shared owner and migrate both callers together. AvenKit may expose a compatibility facade and perform native effects. Bindings translate data. Neither bindings, Eidos callbacks nor platform code decide eligibility, feature navigation, validation, retries, persistence or recovery. Separate platform capability inputs from shared rules.
3. **Test without a window.** For example, request closing a tab with an outstanding unload check. The shared owner decides when to ask, what cancellation means and which tab to select on success. Chromium supplies the answer. Replay approval, cancellation, stale callbacks and a second close through both bindings. Compare state, ordered effects and persisted data to the reference. Add [core and bridge tests](../core/Tests) for each extracted rule.
4. **Prove a real window (QUI-536).** After Find, connect the same root to real tabs, sidebar, navigation, overlays and Chromium in two test hosts. Exercise a second window, composition input, page focus, resize, clipping and teardown. Demonstrate a common UI change once with zero host edits. Account for every remaining native responsibility. If this fails, stop expansion and revisit the architecture with Eidos.

## Milestones and dependencies

The Linear project tracks dependencies per issue. The sequence below gives the acceptance gates. Independent surfaces can proceed once their prerequisites pass. The planning revision contains no product changes or runtime evidence.

| Milestone | Tickets | Completion evidence |
| --- | --- | --- |
| 1. Baselines | QUI-507–509, QUI-537 | State and rule inventories, unchanged E2E reference runs and a working comparison harness. |
| 2. Architecture | QUI-510–513, QUI-536, QUI-538 | Startup decision, reproducible builds, shared business logic tests, Find pilot and a shared browser window on both platforms. |
| 3. Window and navigation | QUI-514–517 | Native chrome, page hosting, address editing, command bar, shortcuts, menus and prompts match both references. |
| 4. Workspace | QUI-518–522 | Sidebar, Spaces, protected profiles, tabs, folders, Essentials, drag and drop, splits and Glance pass together. |
| 5. Library and preferences | QUI-523–528 | History, downloads, settings, accounts, modules, onboarding, import, restore and updates pass on disposable profiles. |
| 6. Page tools and Folio | QUI-529–532, QUI-539 | Permissions, extensions, reader, PDF, capture, media, fullscreen and Folio pass in real windows. Verify feature parity in both directions. |
| 7. Cutover | QUI-533–535 | All incoming changes accounted for, both complete candidates verified, rollback rehearsed and final root reviewed. |

### Implementation and activation

On 31 December the maintainer asked to keep migration moving during the QUI-508 baseline interruption. The table describes acceptance dependencies. Split independent implementation work into linked tickets and leave those dependencies in place.

1. **Implement and integrate into the draft.** Use known Aven inputs and existing policy. Portable components, shared rules, typed adapters and opt-in isolated hosts may proceed if their inputs and outputs can be tested without a browser switch. For example, QUI-553 covers Find sessions, QUI-554 extracts Find presentation and QUI-555 projects sidebar rows. Review source provenance, test both clients’ inputs, check platform builds where applicable and record remaining differences. Downstream slices may consume these reviewed interfaces in isolation.
2. **Qualify in both browsers.** Keep current routes and the native references available. Return to QUI-508 for unchanged E2Es, QUI-509 for paired state and motion evidence and QUI-510 for host ownership. Rerun against current main. Verify real adapter delivery, rendering, focus, accessibility, transitions and failure recovery. Headless results cannot close those checks. Track any unresolved feature differences through QUI-539.
3. **Activate only after qualification.** Keep defaults, fallback removal, feature acceptance and cutover gated by the full evidence above. A merged implementation slice only records inclusion in the draft. The maintainer and driver still review the final root together.

## How to prove parity

Start with [UI behavior](../docs/UI_BEHAVIOR.md), [design](../DESIGN.md), [shortcuts](../docs/SHORTCUTS.md), both source trees and existing tests. Verify observed behavior on isolated builds. Record discrepancies and unobserved paths explicitly. Text defines the behavior. Synthetic first-party screenshots and recordings provide regression evidence. Do not derive design requirements from images.

**One row per reachable state and transition per platform.** Record a stable case ID, platform and build SHAs, prerequisites and fixture, input, expected state before and after, visible result, accessibility and focus, motion, effects, test command, actual result and evidence link. Include capability differences and every alternate entry, exit, cancellation, failure and recovery. Track intentional native differences separately from missing features. Reuse existing gap issues. Close each missing capability and record the evidence before cutover. Never remove a feature to equalize clients.

| Compare on the same OS and configuration | Evidence required for each applicable case |
| --- | --- |
| Layout and content | Compare bounds, clipping, hit regions, text, icons, materials, theme, contrast, locale, scale and window sizes. Investigate every unexplained difference. |
| Input and accessibility | Exercise pointer, gestures, drag, keyboard, shortcuts, selection, clipboard, IME, focus traversal, VoiceOver and Narrator. Compare names, roles, values, actions, announcements and focus return. |
| Motion | Record frames and timestamps from trigger to rest. Compare animated properties, ordering, delays, duration, easing or spring, reversal, interruption, rapid repetition and reduced motion. Preserve immediate changes too. |
| State and effects | Check empty, busy, offline, denied, error, retry, cancel, success, restore, concurrent windows and shutdown. Verify persistence, privacy boundaries and exactly-once effects. |
| Coverage | Match every row to a passing test or a reproducible observed result. Add automated coverage where missing. Give every unknown or failing row an owner. It blocks acceptance until verified. |

**First journey.** Compare [Mac Find](../platforms/macos/Sources/AvenUI/PageFindBar.swift) and [Windows Find](../platforms/windows/WinUI/PageFindBar.h) to their own replacements. From a synthetic page invoke Find with the platform shortcut, enter a query with multiple matches, cycle in both directions, compose text, try no matches, clear, resize, switch tabs and dismiss. Check match announcements, web selection, placement, page focus and repeat opening at every step. Verify the candidate used the shared component rather than a legacy fallback.

**Existing E2E suites stay intact.** Record discovery lists, launch options, fixtures, selectors, timeouts, assertions, run counts and individual results on unmodified main and on candidates. Include [Mac smoke](../tools/smoke.py), [Mac UI tests](../platforms/macos/Tests/AvenUITests) and [Windows tests](../platforms/windows/Tests) including pinned smoke, private windows, regular children, page actions and tab dragging. Discover additional cases from build and CI entry points. Keep every E2E file byte-identical, including the pinned helper hashes. Record a blocked run when a pin no longer matches. Verify that each executed test exercises the active implementation. No weaker assertions, widened timeouts, skipped cases or retries to turn a failure green. Investigate reference failures separately. Run affected suites per slice and the full matrix on both clients before cutover.

**Visual regression · QUI-548.** Follow the [snapshot workflow](eidos/desktop-snapshots.md) for each platform. While migrating, pin the reference to the verified current main revision and compare against the active candidate. When snapshot tooling lands in the draft root, the driver notifies every active migration agent. Update each branch from the integration branch, rerun applicable checks and record the tested revisions and any coverage gaps. Keep work moving independently while collectors are under development.

After cutover, compare against reviewed, versioned stable snapshots. Refresh only the affected states for an intentional UI change. Require repeat captures and review the differences before adopting the successor. A failed comparison must never update its own baseline.

The [offline trace comparator](eidos/trace-comparison.md) checks synthetic checkpoints against an independent journey. It cannot establish native capture or parity on its own.

**Inventory implementation-bound tests separately in QUI-508.** For example, [Mac Find tests](../platforms/macos/Tests/AvenUITests/PageFindBarTests.swift) render a SwiftUI view directly and [Windows Find checks](../platforms/windows/Tests/split_visual_test.py) read WinUI source. Run the originals on the reference. Before retiring a path, map each non-E2E assertion to equivalent or stronger coverage at the new owner, prove it exercises the active candidate and obtain explicit review approval for any adaptation. Never keep a test-only legacy view to make the suite pass. This allowance does not apply to E2E.

Build on the Mac host under the shared build and cleanup rules. Use disposable profiles, supported hidden runs and the hidden macOS guest for presentation or focus tests. Use the Windows guest for execution. Record missing capabilities as blockers. Preserve the personal installation and verified recovery build. Inspect synthetic evidence before sharing.

## Temporary integration and review rules

The maintainer authorized this exception on 30 December 2026 for QUI-506 only. It supersedes conflicting parts of [the usual workflow](../docs/PLATFORM_DEVELOPMENT.md). Keep its research, provenance, isolation, build, cleanup, style and publication safeguards. On 30 December the maintainer waived routine PR approvals for migration slices, including separate review agents and pre-push confirmation. The project driver reviews each diff, requests revisions and checks the result. Repository protections still apply.

1. Keep one draft root PR from `shared/QUI-506-eidos-desktop` to `main`, with auto-merge off. Ordinary work continues on main. Use one Linear slice for both clients and link existing work. No routine per-platform parity or fix tickets for this refactor.
2. The root owner fetches and merges `origin/main` into the root before each slice, daily during active work, before accepting a slice and before final review. Record old and new SHAs and every relevant incoming change, its owner, cases and disposition. Reopen affected rows and rerun tests. Preserve published history.
3. Start a fresh slice worktree from the updated remote root. Target the root branch only. Sync it again before review. Keep the current implementation available as a reference during the port. Integrate only completed, checked slices. Verify each reviewed revision landed in the root before its dependent work starts.
4. Give reviewers the exact base and head, both client results, shared rule ownership, Eidos decisions and remaining risks. [Aven CI](../.github/workflows/ci.yml) filters pull requests by base. Supply equivalent check results on child heads when checks do not run automatically. The driver resolves findings and repeats affected checks and review when the head changes. No separate PR approval is required for migration slices.
5. **Hold main until complete.** Reconcile every incoming feature and all upstream dependencies. Verify one shared application, no duplicated business rules or obsolete fallback UI, complete evidence, performance, packaging, upgrade and rollback. Refresh behavior and implementation references. Remove the temporary AGENTS section and retire these instructions in the root before final review. Keep the hold in the PR description.
6. Review the entire accumulated diff against current main. The maintainer and driver will review and decide on merging the root together. Require passing final checks and both full E2E runs, user acceptance and normal protections. If main advances, reconcile and repeat. Only the root may land on main, pinned to its reviewed head. Verify the merge commit on fetched main before closing the project. Release and installation are separate.

### Build storage during migration · QUI-669

Run `make build-status` before and after `make build-test SUITE=desktop` in the isolated worktree with verified SDK siblings. Use [disposable build sessions](../docs/BUILD_SESSIONS.md) for local compilation and [component checks](eidos/component-check.md). Each session owns its scratch space and retires it on exit. A shared Cargo target can run stale tests across worktrees. Keep evidence outside the session and leave pinned SDK inputs in place.

At handoff, identify the revision and terminal result, check available disk space and retire superseded build outputs after checking locks and open files. Preserve active builds, one known working rollback, any required reproduction, shared inputs, user data and test evidence. Remove a temporary checkout only when its commit is in the draft, it is idle and clean, and all ignored evidence is accounted for. Keep the branch reference. Never force worktree removal.

## Basis and limits

Planning review on 30 December 2026 used the maintainer’s migration requirements, Aven `298ad260`, [Folio integration](../tools/folio-eidos/README.md), [module kit](../modules/kit/Cargo.toml), [Mac window](../platforms/macos/Sources/AvenUI/AvenWindow.swift), [WinUI host](../platforms/windows/WinUI/window.cpp) and the Eidos embedding discussion. The Eidos team’s [native integration guide](https://github.com/quiddance/eidos/blob/69ffa54d3f9bbf6ef5d10251212123c74746ee19/docs/native-integration.md) describes external startup for both platforms. The [Folio pin](../tools/folio-eidos/pins.json) uses `20887b4`. Verify the actual selected revision and its dependencies. Local Eidos experiments are outside the baseline. No full-browser hosting, performance or parity result is claimed here.
