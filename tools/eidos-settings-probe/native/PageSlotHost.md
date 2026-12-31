# QUI-650 · AppKit native page slot

[PageSlotHost.swift](PageSlotHost.swift) is a synthetic guest-only consumer
of [PageSlotProbe.h](PageSlotProbe.h), platform 1. It uses the registered
Eidos #53 Apple native component API at
`677b43421431fb3484bc84537938eb72dab2ed70` and Aven’s desktop and toolbar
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
- Place the field editor in Find and refresh the count on the same page.
  The owner frame requests focus on page one. Check one native focus
  callback and the actual first responder.
- Replace the page and Find generation. Hide with an address-only toolbar,
  then show a fresh page. Check detachment and focus loss at each removal.
- Reject an older snapshot, clear with null content, close the host and
  reject subsequent focus and snapshot attempts.

These checks cover the native container contract. Live renderer attachment,
physical input, VoiceOver traversal and production window routing remain
unverified.

## Evidence · 1 January 2027

Aven `3eefb37d`, platform 1, Eidos #53. Two launches on macOS 26.6.2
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

**Untested race.** This sequence waits for delivery before replacing the
page. It cannot establish whether a queued request for the old key can
focus the replacement child if properties change before delivery. The
stale checks after disposal cover the host closure and snapshot rejection
only. This remains a separate qualification case.

| Artifact | SHA-256 |
| --- | --- |
| PageSlotProbe.h | `95ef1c967815000fea42be1d7d4fc62f427f427a35fd7832c6c5e97c1bf1c1f3` |
| libaven_settings_probe.a | `fcf2508e8fbbb9bfe966d575ce9b4ee30d0e755126e301eeb25b380eb8e3866b` |
| Initial synchronous probe | `0502e5cc30b82e423d88d374e776a6da32bea59b3dc909c4e620a29211760dff` |
| Verified PageSlotHost.swift | `472db8586132d77ff75841ef26f15d04cb76aa1d693d9c351cae22ca2a3b19c9` |
| Verified signed executable | `1a6182a181da67a9951f1be7af3b7e91f276647cc5a2036efc0ff29d9c5e3415` |
