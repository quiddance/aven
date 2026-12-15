# Desktop parity delivery plan — December 2026

Prepared **2 December 2026** from the [desktop audit](../docs/DESKTOP_PARITY_AUDIT.md), targeted current-source checks, [UI behavior](../docs/UI_BEHAVIOR.md), and Nick's delivery constraints.

**Progress review · 15 December 2026.** See the [updated board](#delivery-board), [Windows queue](windows-desktop-parity.md#next-windows-work) and [Settings map](windows-settings-parity.md#current-position). This review covers Mac and Windows source and existing evidence. It makes no new Linux or release acceptance claim.

## Target

**Ready for public release on December 16. December 17–21 is contingency. December 22 is the hard deadline.** Ready means accepted installable artifacts, not just finished coding. Publication remains Nick's decision; this plan does not schedule or authorize it.

Nick confirmed five deliverables: **macOS ARM64; Windows ARM64 and x64; Linux ARM64 and x64**. “x86” is interpreted as x86-64/amd64, matching the repository targets; 32-bit x86 is not assumed. Supported OS versions, Linux distributions/package formats/backends, and access to x64 execution environments must be recorded at the start. Do not silently drop an architecture if it becomes difficult.

AI performs implementation, mechanical checks, builds and preparation. **Nick performs hands-on product testing and final decisions**, with two hours or more available per day. Budget roughly **22 testing hours by December 16 using weekdays at two hours/day**. Extra hours and weekends are useful recovery capacity, not an unstated requirement.

The experience target is a consistent daily browsing loop on all platforms: navigation, tab/Space organization, splits, essential settings, downloads/Library, and quit/reopen. Frequent surfaces need consistent focus, cancellation, selected/hover states, and transition continuity. macOS remains the reference; its current regressions matter, but broad new Mac feature development does not advance this parity goal.

AI can produce changes faster than one person can integrate and accept them. Optimize for **accepted workflows in actual native builds**. Build time, ownership bugs, architecture differences and human testing still constrain the schedule.

## Changes since the audit

The following scheduling notes refer to the original 1 December snapshot. The [desktop audit](../docs/DESKTOP_PARITY_AUDIT.md) now includes a 15 December Windows review.

- **Linux split dragging now exists.** Current [native source](../platforms/linux/chromium/window.cc) and the updated **Linux split controls and resizing** section in [UI behavior](../docs/UI_BEHAVIOR.md) cover sidebar center joins, content-board previews, pane-grip dragging and detach/rejoin. The December 2 record reports eleven native visual/drag checks on Ubuntu ARM64 Wayland; earlier resize checks passed too. Regress and complete this work instead of implementing old F46/F47/A14 missing statuses again. Whole-group-close parity and broader environment coverage remain open.
- **Windows Library presentation has an installed cohort.** The dated **Windows Library and Media presentation — installed, 1 December 2026** record reports successful builds, component checks and installation. Actual-browser feature testing, scaling, contrast and assistive technology remain pending. Installation is progress, not final acceptance.
- **Mac stability belongs in the first batch.** The December 2 renderer-stop record leaves the reported active-page failure unclassified. A controlled renderer kill does not explain it. The full UI smoke also remains failed at split viewport sizing; determine whether product behavior, fixture setup or both is responsible without hiding the failure behind narrower test passes.
- **Linux Clear is still explicitly disabled.** No Windows split-divider resize adapter was found in the checked [native window](../platforms/windows/chromium/window.cc) and [SplitBoard](../platforms/windows/WinUI/SplitBoard.h) paths. Those remain concrete gaps.

These are source/document updates, not fresh live tests or a complete re-audit. Every implementation task starts with a short current-source/build check.

## Ranked scope

The audit priorities describe general importance. These delivery tiers allocate the remaining time: **Gate** protects the public release; **Core** is the planned parity scope; **Conditional** consumes capacity only when core work is on schedule. They do not promise that unqualified code will ship.

| Rank / ID | Tier | Work | Why now | Acceptance / audit references |
| --- | --- | --- | --- | --- |
| 1 / R00 | Gate | Five installable, runnable artifacts and an honest baseline | ARM64 VM success cannot substitute for either x64 public browser. Discover build/package/runtime problems immediately. | Clean install, launch and basic browsing on all five; exact artifact identities; rollback; current failures visible. Investigate Mac active-page and split-smoke failures. F01–F03/F92, Q01/Q14/Q15. |
| 2 / R01 | Gate | Session preservation, page ownership and core trust flows | Lost sessions, wrong-owner prompts and broken secure sign-in outweigh visual improvements. | Quit/restart/restore; dirty-page refusal; correct profile/pane ownership; usable permission/credential behavior and accurate security state where offered. Test existing native fallbacks before writing new custom UI. F03/F39/F55/F56/F68, U11–U13/U22, Q01/Q04. |
| 3 / R02 | Core | Common commands and tab/folder actions | High daily frequency, with many existing actions available for reuse. | Navigation/search, Find, zoom, duplicate, copy link, rename, pin/unpin, folder placement and expected close/reopen routes work consistently through relevant menus/shortcuts. Linux Recent Tabs/common accelerators; Windows private/auxiliary command routing where already supported. F20–F22/F32–F39/F43, U01–U05/U23/U24. |
| 4 / R03 | Core | Essential Settings, especially Linux | The Linux product remains difficult to configure despite substantial browsing functionality. | Linux reachable Settings for effective sidebar/URL preferences, selected-profile search/provider/download location and basic supported profile management. Windows General/Profile/Autofill/Links candidates get real acceptance. Every visible setting has effective readback and persistence. F14/F33/F78–F82, U20. |
| 5 / R04 | Core | Consistent split experience | A prominent Aven workflow; Linux now provides a stronger reference alongside Mac. | Windows divider resize/cancel/persist; correct pane focus/actions/close. Regress Linux's current join/grip/resize work. Preserve live drafts/history. New multi-source/private/cross-window split expansion is separate. F44–F48, U07/U15/U24, A13/A14. |
| 6 / R05 | Core | Library, downloads and Media reliability | Much is already implemented: targeted fixes and acceptance offer high return. | Enter/search/filter/preview/back, download/open/reveal and supported insertion/drop preserve page state and focus. Actual-browser input, not just synthetic component captures. Keep documented clipboard privacy differences explicit. F65–F77, U04/U15/U19/U25, A16–A18. |
| 7 / R06 | Core, inside each feature | Frequent UX and motion consistency | Feature presence alone does not produce the same experience. | Command-bar anchoring/dismissal, selected vs hovered rows, close/focus targets, Space direction/selection, menu/editor focus, sidebar/Library/preview interruption, reduced motion. Fix blank frames and click-through before decoration. F04–F09/F11, U02–U05/U10/U14–U19/U27, A01–A06/A08/A16/A20/A26. |
| 8 / R07 | Conditional: first large expansion | Linux private browsing | A broadly expected public-browser capability; isolation increases acceptance cost. | Connect shared OTR behavior to a pinned native window: tabs/navigation, unmistakable private state, close/unload, downloads policy and prompt ownership. No regular restore or clipboard-history leakage. Full private splits/settings parity is separate. F54, U12/U13, Q01/Q04. |
| 9 / R08 | Conditional: next expansion | Linux Quick View; finish existing Windows previews | Strong visible convergence, but native live-page ownership makes it more than an animated panel. | Regular-page open/close/cancel, same-profile live promotion, unload refusal, focus return and reduced motion. Other contexts are offered only when supported and tested. F49/F50, A11/A12/A26. |
| 10 / R09 | Conditional: small improvements | One bounded remaining gap at a time | Use spare capacity without starting another large lifecycle. | Select safe folder/header actions, selected-item/footer reveal, Linux manual Clear through existing guarded transactions, simple first-run/default-browser/About routes, or an already-supported reusable file-import path. Autoarchive and broad migration are separate. F05/F07/F18/F22/F85–F88. |

**Release-claim override:** if launch promises a capability on every platform, its implementation and acceptance move ahead of R07–R09. Examples include ad/tracker blocking, extensions, protected Spaces, VPN, password management and commercial DRM playback. Review actual launch copy and exposed controls at the start. A correctly scoped native Chromium route may satisfy a service workflow without matching Mac's chrome; a missing or unsafe adapter cannot be fixed by a label. Nick decides whether to fund the feature or change the promised scope.

R07 and R08 are ordered options, not two simultaneous commitments. **At most one large new Linux native subsystem at a time.** Recommend private browsing first for public-launch utility. If Nick prioritizes the distinctive Quick View experience, swap it into that slot rather than adding a second promise. Existing exposed Windows preview routes still need regression checks even if Linux Quick View is deferred.

## Deliberately later

These are limits on release commitments. Some individual implementations have since advanced. In particular, Windows has an icon picker, bookmark import, portable export and inactive VPN configuration. Nick deferred further import and restore work to onboarding.

| Work | Reason to defer / condition to promote |
| --- | --- |
| Live Folders and Dynamic Essentials across all providers | Local Windows candidates are ready for scoped testing. A feed or synthetic mailbox pass does not establish real service coverage. |
| New VPN ports, Windows Hello qualification, new Linux biometric mode | Hardware/service dependencies and sensitive ownership. Qualify existing supported modes; avoid authentication redesign during final parity work. |
| Full browser/credential/extension migration and backup UI parity | Broad source/category/recovery matrix. A reusable simple file-import path under R09 is a smaller, separate scope. |
| Full extension API/window integration and new DRM provisioning | Significant native/external dependencies. Advertised existing support remains subject to the release-claim override. |
| General Windows tear-off and complete detached-window restore everywhere | Large ownership, multi-monitor, compositor and persistence matrix. Preserve working existing paths first. |
| Multiselect, bulk group drag and expanded whole-group close | Expands destructive/unload cases rapidly. Consistent single-item actions have a better near-term acceptance return. |
| Full Linux Glance/global shortcuts/Traffic Control | Several dependent owners and external activation paths. Complete common navigation and the selected expansion first. |
| Reader/translation, full Developer Mode/capture, meeting/PiP ports | Independent product surfaces. Basic playback and DevTools still belong to ordinary browser checks. |
| Grain, exact springs/stagger, download flight, alternate icon polish | Lower impact than legibility, focus, hit regions and transition continuity. Use only genuinely spare, low-risk capacity. |
| Uniform clipboard collection or every OS visual | Some differences are deliberate privacy/capability choices. Expanding collection is a product decision, not cosmetic parity. |

Deferral does not authorize removing working Mac features, weakening protection, hiding failures or silently disabling functionality. Release notes/support information must reflect Nick's chosen scope.

## Calendar and cut points

| Dates | Work and testing | Exit decision |
| --- | --- | --- |
| **Dec 2–4** | R00 across all five artifacts; R01 triage; prepare R02/R03. Short R07 feasibility inspection, without merging an incomplete feature. Nick checks installation/basic browsing and reproductions. | Record supported OS/package/backend matrix and x64 execution access. If x64 cannot run, prioritize it now. |
| **Dec 5–7** | R02/R03, Windows dividers in R04 and targeted R01 fixes. Test Linux common actions/settings and Windows candidates/splits. | Accepted end-to-end progress on both ports. Select the large Linux expansion only if core work is on schedule and a concrete native path is demonstrated. |
| **Dec 8–10** | Finish R04/R05, R06 within those changes, and the selected expansion if eligible. Test dirty forms, actual pointer/keyboard input, Library and interruptions. | **No new large feature starts after Dec 8. By end of Dec 10 every intended feature must run in its actual target browser.** Otherwise propose deferral; shared tests alone are insufficient. |
| **Dec 11** | Integrate accepted changes, build the combined release-candidate set and draft platform support/release notes. | **Feature freeze.** Further new capability needs an explicit scope tradeoff by Nick. Bug fixes continue. |
| **Dec 12–14** | Five-target package/regression rounds and targeted fixes. Test fresh install, existing-profile upgrade, browsing/restart, OS differences and relevant accessibility/motion. | Accepted candidate per target or a short explicit blocker list. One architecture's pass cannot close the other. |
| **Dec 15–16** | Final corrections, affected-target retests, packaging/signature/dependency and repository-required provenance/license checks; release rehearsal. | **Ready December 16:** five accepted artifacts, install instructions, exact evidence, known differences and recovery/rollback path. Nick decides publication. |
| **Dec 17–21** | Contingency for failures and requalification. | Preserve the buffer; do not fill it with deferred features because the first candidate looks promising. |
| **Dec 22** | Hard deadline. | Final release decision if still pending. Do not relabel untested artifacts as accepted. |

These dates are checkpoints, not measured engineering estimates. Weekends are used only if Nick chooses; the 22-hour test budget does not require them. Earlier acceptance can move the plan forward.

## AI work and human acceptance

### Complete workflows, bounded integration

Assign tasks such as “Linux: copy, duplicate and rename a regular tab from the sidebar, preserving focus and persistence.” Avoid unbounded assignments such as “finish Linux parity.” Every task includes audit IDs, the user outcome, supported owner contexts, current-source preflight, scoped changes, relevant automated checks, a manual script, exact artifact identity and updated behavior documentation.

Organize Windows, Linux and shared/build/release ownership separately. This describes work boundaries; this plan does not launch agents or create chats. Keep **at most two feature batches actively integrating**. Serialize shared bridge/model changes and edits to the same large native window file. An integration owner maintains the combined working candidate and records which shared changes it contains.

Keep **at most two batches awaiting Nick**, with one identifiable candidate per platform. When that queue is full, AI fixes rejected work, improves relevant fixtures, reduces reproductions or prepares documentation. Adding more untested functionality increases debugging and review load.

Use the repository's standard build/run paths and bounded staging/rollback rules. Preserve active previews and profiles while compiling successors. Do not accumulate binary copies or silently include another agent's unrelated source changes in an acceptance claim.

### A two-hour test session

- **15 minutes:** smoke changed artifacts and confirm identities.
- **45 minutes:** primary feature batch on one platform.
- **25 minutes:** second platform or the other CPU build of that behavior.
- **20 minutes:** targeted regression: quit/restore, ownership, focus, accessibility or reduced motion.
- **15 minutes:** accept/reject decisions and concise issue capture.

Do not force a full five-target manual suite every day. AI runs relevant automated checks; Nick rotates deeper manual coverage. Every public artifact gets its own installation/basic-use pass early and its own final release acceptance. Native/shared ownership changes require relevant cross-target regression. Final rounds use longer per-target sessions rather than the daily feature-batch format.

If actual failures need more time, remove conditional scope before spending the Dec 17–21 buffer.

### Ready-for-test packet

```text
Batch and audit IDs:
User-visible change:
Targets and exact artifact IDs:
Automated checks / remaining failures:
Installed or staged location and standard launch command:
Manual steps (usually 5–8), each with an expected result:
Cancellation/error check:
Keyboard/focus and reduced-motion check:
Known limits and unsupported contexts:
Return-to-baseline/rollback instructions:
Decision: accept, reject or defer; concrete scope choice if needed.
```

One batch changes a coherent workflow so failures have a small suspect set. A long implementation log is not a manual test plan. Aven-owned screenshots/recordings help explain behavior; they do not replace interacting with the actual browser.

**AI checks passed → Ready for Nick → Accepted** are different states. Nick's acceptance is not inferred from compilation, installation, synthetic screenshots or an AI review.

## Shared acceptance journeys

Use owned fixtures and the same outcomes, adapted to native shortcuts. This does not authorize manipulating personal accounts/credentials or automating Nick's final decision.

| Journey | Checks |
| --- | --- |
| Install and browse | Actual package, fresh launch, HTTPS/search, new-tab/empty state, essential settings, quit/relaunch; later existing-profile upgrade. Record OS/CPU/package identity. |
| Navigate and organize | Several tabs and an unsaved draft; switch/reorder/duplicate/copy/rename/pin/folder placement where supported; Recent Tabs/Find; keyboard; hidden/right sidebar; close refusal and retained history. |
| Split and focus | Two/three/four panes where supported; focus/layout/resize/cancel/exact-pane close; restart proportions. Address/Find/zoom target the highlighted pane; drafts survive. |
| Library and files | Download/search/filter/preview/open/reveal, Media, preview close and return to page typing. Real supported drops, missing/replaced files, query retention and continuous native frames. |
| Trust and ownership | Site identity/warnings; permission allow/deny/cancel; offered credential flows; pending prompt after navigation/owner close. Private/protected boundaries for every offered mode. |
| UX and motion | Keyboard focus and icon labels; selected/hover states; Escape/outside-click; rapid open/close/reverse; actual OS reduced motion, supported screen reader, scaling/contrast; no stale input or content. |
| Exit and recovery | Dirty-page veto; tab/window/app close; restart and existing-profile restore; intended update/upgrade path and relevant interruption cases. |

Each deliverable needs actual execution evidence. Appropriate native-architecture VMs can cover ordinary behavior; physical hardware is still necessary for hardware-specific claims. Linux acceptance covers the promised backends/desktops; Windows includes x64 and the intended OS floor. Mac retains physical input and the active-page investigation in its baseline.

## Delivery board

States: **Queued → Implementing → AI checks passed → Ready for Nick → Accepted**. Rejected batches return to Implementing with a reproduction. **Deferred** is a scope decision, not completion. Built/Installed are evidence fields. Record acceptance separately for each target architecture affected by an item.

| Item | Mac and Windows evidence through 15 December | Remaining decision for Nick |
| --- | --- | --- |
| R00 | Windows ARM64 development builds have installation and launch records. | **Open gate.** Obtain clean and upgrade evidence for all five artifacts, especially both x64 browsers. |
| R01 | Windows regular quit/restore, HTTPS certificate viewer, permission and password prompts have scoped confirmation. | **Open gate.** Repeat dirty-page veto and exact ownership across protected, private, split and other windows. Test signed update recovery. |
| R02-W / R02-L | Windows regular and private Find, Copy Link and the shortcut editor advanced. Sidebar menus still trail Spaces Manager. | Compare the same unselected row on both Windows surfaces. Linux retains its own acceptance path. |
| R03-W / R03-L | Windows ten-section shell and its compact draggable header confirmed. Individual Settings decisions are in the [map](windows-settings-parity.md). | Keep Windows service candidates, provider-gated identity and VPN routing separate from shell acceptance. Linux Settings remains a separate decision. |
| R04-W / R04-L | Windows regular divider and grip behavior confirmed for the reported fix. | Check exact-pane actions, dirty group veto, private and detached windows. Preserve the Linux regression plan. |
| R05-W / R05-L | Regular completed downloads confirmed. Windows hover activation received a separate correction. | Verify hover-open, unavailable files, actual drop targets and Media focus return. |
| R06 | Windows has new selection cues, retained previews and integrated Settings and Glance headers. | Verify reduced motion, accessibility, mixed DPI and rapid cancellation in each affected workflow. |
| R07 | Linux private browsing remains conditional. | No Linux status change in this review. |
| R08 | Windows regular/private hover accepted with a held-key caveat. | Repeat on physical input. Keep the Linux Quick View decision independent. |
| R09 | Bounded Windows additions include bookmark import, export, recovery-folder reveal and app icon. | Do not infer full onboarding, backup restore or upgrade readiness. |

**Readiness remains unproven.** This board records partial outcomes within the original ranking. The December dates are targets. The review did not produce a five-artifact release packet or authorize publication.

Track accepted user journeys on actual targets and the age of the ready-for-test queue. Lines of code, AI task count and raw closed audit-row count are poor delivery measures.

## December 16 readiness decision

- All five intended artifacts install/run on declared environments, including actual full-browser x64 execution.
- Common workflows and relevant error/cancel paths are accepted; focus, hit targets, legibility and frequent transitions are coherent.
- Offered private/protected behavior preserves its boundaries. Serious crashes, data loss, wrong-owner actions and broken installation paths have no unresolved acceptance blockers.
- Launch copy, controls and platform support notes describe accepted capabilities. Missing features are not presented as working.
- Package identity/signing where applicable, dependency delivery and the repository-required copyright/license/asset-provenance/trademark/third-party checks have recorded results. Unresolved findings are surfaced to Nick. This plan does not perform or claim those checks.
- Intended installation/upgrade, session preservation, known limitations and recovery/rollback instructions accompany the artifacts.
- Nick makes the final release decision. If a required target or gate is blocked, the contingency addresses it; no requested architecture is automatically dropped.

## Provenance and uncertainty

Inputs: Nick's explicit public-release choice, testing capacity, five target architectures and Dec 22 deadline; the 1 December audit; Aven's [design principles](../DESIGN.md); and targeted source/behavior updates identified above. No third-party implementation research was used.

No fresh build, installation or live browser test was performed in this planning pass. Implementation duration and available x64 execution environments remain unestablished. The order exposes these constraints early; conditional features are not a promise of completion by freeze.
