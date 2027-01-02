# QUI-650 · AppKit native page slot

[PageSlotHost.swift](PageSlotHost.swift) is a synthetic guest-only consumer
of [PageSlotProbe.h](PageSlotProbe.h), platform 1. It uses the registered
Eidos #55 Apple native component API at
`847322c41277e3c894e9f09cf4c874f2057a10b2` and Aven’s desktop and toolbar
[fixture inputs](DesktopToolbar.md). No Chromium instance, live page or
profile is involved.

Build for arm64 on the Mac with EidosHost, the matching eidos_ui.h,
PageSlotProbe.h as the bridging header, and the settings probe archive.
Use Swift 5 mode and `-parse-as-library`. Sign and verify on the host.
Run only in the isolated VirtualMac guest with fresh temporary homes,
graphics, clipboard and audio disabled.

```sh
./PageSlotHost --guest-page window-v1.jsonl toolbar-v1.jsonl
```

Register one unlabeled `space.aven.page` v1 container with zero intrinsic
size. The host reads an eight-byte little-endian key. A visible page owns
one focusable accessible child clipped to the container. The test checks
actual frames against the sidebar, toolbar, other controls and root.

- Open on page one with Find and command results. Increase the content size
  by 100 × 50 points. Require corresponding page growth and child identity.
- Place the field editor in Find. Remove Find and the command results
  together while retaining page one. Verify that the focused field and
  result detach while the page keeps its entire resized frame.
  The owner frame requests focus on page one. Check one native focus
  callback and the actual first responder.
- Replace the page and Find generation. Hide with an address-only toolbar,
  then show a fresh page. Check detachment and focus loss at each removal.
- Reject an older snapshot, clear with null content, close the host and
  reject subsequent focus and snapshot attempts.

A second host on each launch queues the same request and synchronously
replaces page one with page two before the main queue runs. Leave Find
and commands absent on replacement to avoid another focus request.
After draining the main queue, require zero deliveries and verify that
the new child did not become first responder.

These checks cover the native container contract. Live renderer attachment,
physical input, VoiceOver traversal and production window routing remain
unverified.

## Earlier probe with editors still present · 1 January 2027

The earlier host at `4630ca1a` used Aven `3eefb37d`, platform 1, Eidos
#53 (`677b43421431fb3484bc84537938eb72dab2ed70`). Its second frame kept
Find and command results mounted while requesting focus. The revised
Swift owner disallows this combination. The following historical receipts
do not qualify that owner. Two launches on macOS 26.6.2
passed with the same measurements in flipped root coordinates, in points.
Both used distinct temporary homes in one isolated aven-test session.
The transfer and guest copy were retired and the guest stopped.

| Root | Content | Page x, y, width, height |
| --- | --- | --- |
| 1200 × 800 | Initial page | 121, 56, 590, 744 |
| 1300 × 850 | Resized and retained after refresh | 121, 56, 690, 794 |
| 1300 × 850 | Replacement without command rows and reappearance after hiding | 121, 56, 962, 794 |

These observations describe the synthetic fixture only. Each visible
wrapper had one unignored accessible child. No checked control overlapped
the slot. The original executable failed the immediate focus assertion on
revision two. Eidos NativeFocus.swift schedules delivery on the main queue.
The verified host waits up to five seconds for that callback and requires
exactly one delivery and the original child as the actual first responder.
It issues no compensating focus request.

**Earlier limitation.** This sequence waits for delivery before replacing the
page. It cannot establish whether a queued request for the old key can
focus the replacement child if properties change before delivery. The
stale checks after disposal cover the host closure and snapshot rejection
only.

| Artifact | SHA-256 |
| --- | --- |
| PageSlotProbe.h | `95ef1c967815000fea42be1d7d4fc62f427f427a35fd7832c6c5e97c1bf1c1f3` |
| libaven_settings_probe.a | `fcf2508e8fbbb9bfe966d575ce9b4ee30d0e755126e301eeb25b380eb8e3866b` |
| Initial synchronous probe | `0502e5cc30b82e423d88d374e776a6da32bea59b3dc909c4e620a29211760dff` |
| Verified PageSlotHost.swift | `472db8586132d77ff75841ef26f15d04cb76aa1d693d9c351cae22ca2a3b19c9` |
| Verified signed executable | `1a6182a181da67a9951f1be7af3b7e91f276647cc5a2036efc0ff29d9c5e3415` |

## Corrected handoff and replacement · 1 January 2027

Aven `5583f5531cd08270efea22f3f30e848e4c5970a6` with Eidos #55
supersedes the earlier focus result. Both scenarios passed on each of
two launches on macOS 26.6.2. The original attachment and resize measurements
were unchanged. Removing the focused Find field and command results expanded
the same page from 690 × 794 to 1179 × 794 at (121, 56). Exactly one registered
callback delivered focus to that child. The fresh Find generations on pages
two and four occupied the same space as in the earlier run.

In the separate cancellation case the replacement without editors measured
1079 × 744 at (121, 56) in a 1200 × 800 root. No callback arrived and the
replacement was not the first responder after the main-queue barrier and
100 ms observation interval. The guest copy was retired and the owned guest
stopped. The header and fixture inputs were unchanged.

| Artifact | SHA-256 |
| --- | --- |
| libaven_settings_probe.a | `7abf15fbca47cb597b398474d13a82dc5f924ce74063726a1fd805d44c29c708` |
| PageSlotHost.swift | `4bc398f3073e5d41308f0028c2651072a14a4015f8dc736e6471e3a206e3c76a` |
| Signed executable | `20df94aac7143de8a3dad5bd7364ea743da22d350fea3daa5c652fbee116262f` |

## QUI-651 · Compact overlays · 1 January 2027

[The layered mount](../../../platforms/desktop/desktop-view/src/page.rs)
at Aven `3498607d8c792be434574c7fb8d5c24d863d55df` with the same Eidos #55,
header and fixtures supersedes the earlier side-by-side layout measurements.
The placement reference is AvenUI’s AvenView.swift, including its trailing
Find overlay. Its full command bar has a modal dismissal layer. This probe
exercises only compact command results over the synthetic page. Exposed
page clicks here do not specify behavior under that modal layer.

Both launches on macOS 26.6.2 returned the following root-relative point
measurements. The sidebar and toolbar branches remained outside the page.

| Root | Page | Find query | New Document |
| --- | --- | --- | --- |
| 1200 × 800 | 121, 56, 1079, 744 | 1040, 68, 8, 16 | 525, 384, 272, 44 |
| 1300 × 850 | 121, 56, 1179, 794 | 1140, 68, 8, 16 | 575, 409, 272, 44 |

Removing both overlays, replacing the page with Find alone and hiding then
restoring it all preserved the resized page frame when visible. The separate
queued replacement preserved the initial frame. Both focus cases passed.

AppKit content-view hit tests reached the enabled query, Next and New
Document controls or their descendants at their centers. The check does
not activate result actions. Both lower page corners reached the child.
Window-local mouse events delivered one click on exposed page content and
one at each former query and result center after removal. No events were
posted globally. The guest copy was retired and the guest stopped.

**Open issue.** The query field was only 8 points wide at both sizes.
Successful center hits and keyboard focus do not establish readable text,
a usable editing width or full Find parity.

| Artifact | SHA-256 |
| --- | --- |
| libaven_settings_probe.a | `635ea8c3631a78c864b258e2db7df74c252705fcea2e17df2fac37c22ce9a1e7` |
| PageSlotHost.swift | `101b8700eba07b1b99d0f47e73f96d3b497093bef242284ae000ff051ea63cda` |
| Signed executable | `62d7a5a6ed1d60668732ac792f87450001a18f85c4cc424607dbf328e81927fa` |

## QUI-652 and QUI-653 · Modal command results and editor width

The current probe keeps both compact checks above and adds a separate
modal mount via `aven_command_overlay_probe_create`. It uses the same
window fixture and AppKit event path. With command results mounted,
the New Document center must reach the enabled control while a lower
page point and the Find edit center hit the same blocking view.
The first window-local click must emit exactly the revision-one
`dismiss` envelope for the command opening. A second click over Find
before the owner closes the commands must leave the event count at one,
the page untouched and the editor unfocused. Revision two retains
the page and Find without requesting page focus. Both hit targets must
be restored, the child must receive the next click and the retained
editor must accept focus.

Aven’s Mac PageFindBar.swift caps the panel at 360 points. For these
wide roots and short counts the probe checks a separate 100-point
minimum on the actual editor to catch the earlier 8-point collapse.
This synthetic regression check does not set a production minimum or
qualify narrow windows, long counts or physical keyboard input.

### First AppKit run · 1 January 2027

At `9cd91fa8` on `5fb07e88`, Eidos #57
`0c9a656db53e61fd8a120dc061ad51c0e4eb6713`, the first standard mount
on macOS 26.6.2 failed. The query measured 171 points wide. The page
occupied (121, 56, 1079, 744), but AppKit hit testing 16 points inside
its leading edge at the query’s vertical midpoint did not reach the
page. The assertion at line 273 terminated the probe with exit 133.
The modal and post-dismissal checks were unreached. The guest copy
was retired and the guest stopped.

| Artifact | SHA-256 |
| --- | --- |
| libaven_settings_probe.a | `3186ede9a3f187c4dff2729f390b0b1d0a3b7ee4450a00d62ab08025d90c2116` |
| PageSlotHost.swift | `4544d5932fd3c43d0d34b63bc0ac3a88fd2bea6d0253876c1646d0783f32272e` |
| Signed executable | `81697261ff7bc91698dd0cbcc032af8e0e269a2fd08db4417a5920f63e5ad112` |

### Corrected grid · 1 January 2027

With the Aven archive from `2367585a`, the same Eidos #57 pin, header,
fixtures and unchanged `9cd91fa8` Swift source, both launches passed all
three scenarios on macOS 26.6.2. The standard mount reached the page at
the previously intercepted point (137, 76) before and after resizing.
The query measured 171 × 16 at (877, 68) initially and (977, 68) after
resize. All 14 width readings across both launches were 171 points.
Page bounds, focus handoff, queued cancellation and retirement passed.

The modal command row remained a hit target. The shared backdrop blocked
both the page and Find and delivered one dismissal per opening. Neither
underlying target activated. After closing, a local click beside Find
reached the page, and the retained field accepted focus. Both launches
used fresh homes in the same hidden session. The guest copy and transfer
were retired and the guest stopped.

| Artifact | SHA-256 |
| --- | --- |
| libaven_settings_probe.a | `8999df182891af6a7c0d3660c0eda245af5bdf87e92839356a39a876397f2be0` |
| Signed executable | `db33678af0666f80f6244327fa9bda6f60619fb8355b446dc2691056df0afffc` |

## QUI-661 · Pending command edits and dismissal

The fourth guest-only mount uses `aven_command_editor_probe_create` on
platform 1. It derives four page-one frames in memory from the original
window and toolbar fixtures. The prior mounts and fixture files are
unchanged. The new case omits Find so only the command field requests
initial focus.

1. Require a single editable Command query field with native first
   responder focus and an unmarked seed. Commit a synthetic replacement
   through the field editor. Check the exact scoped generation-one marker
   and removal of the prior result.
2. Supply matching generation-one results at revision two. Require the
   same page, frame, field, editor, draft and selection, and a selected
   New Document result at its native hit target. Commit another edit and
   check generation two with no current result.
3. Click the backdrop through the owned AppKit window before returning
   results. Require one scoped `dismiss` envelope with payload
   `2|SESSION|1|2|2` and no native page click. Remove commands at root
   revision three with `focus_page` set to one. Require a single focus
   callback, the original child as first responder and a delivered click
   at the same point.
4. Reopen at root revision four with a fresh session, opening four and
   generation zero. Require a new focused field, the original seed,
   restored results and the same page. Clear and dispose the host.

Reviewed 1 January 2027 against Aven `42422fa6`,
[the editor contract](../../../plans/eidos/command-window.md),
[CommandHost.swift](CommandHost.swift) and the synthetic Rust factory
at `2f481022` in `../src/lib.rs`. The event checks compare complete envelopes without
logging draft text. This probe does not invoke browser commands, physical
input or an IME.

### Guest evidence · 1 January 2027

Both launches at Aven `1704a0a1` with Eidos `d3d5f3b3` passed on macOS
26.6.2 with separate synthetic homes in one hidden, muted guest session
and clipboard sharing disabled. Rust checked both committed strings in
memory. Range (1, 3) survived refresh on the original focused editor.
Dismissal while waiting for results left the page untouched. The same
point reached the page after focus returned. Reopening used a new field.
The previous layout, cancellation and modal scenarios passed both times.
The guest copy was retired and the owned VM stopped.

| Artifact | SHA-256 |
| --- | --- |
| PageSlotHost.swift | `dd64ede8a65dba855d0edbbe3792636652ce6d4bc8459fb04212f472433dc498` |
| libaven_settings_probe.a | `35d151bea7d3a4be13efbf25be83b09e862ba87d18ed6f50c0a55a2e732c2eaa` |
| Signed executable | `50b3a887b5fd532684378b1a6f47f7a866f4687aa9e2dac0e4cb1a95ce0b299c` |
