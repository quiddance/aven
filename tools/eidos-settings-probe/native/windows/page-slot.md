# Synthetic WinUI page slot · QUI-650

[PageSlotHost.cpp](PageSlotHost.cpp) registers the [page extension](../../../../plans/eidos/page-slot.md)
in a single hidden desktop host. A retained Grid clips a synthetic child
to its bounds. The extension reports zero intrinsic size, accepts exactly
eight little-endian bytes and replaces its child only when the page key
changes. It sends no events and never requests focus.

Use a new private output directory for the [Mac cross-build](README.md#cross-build).
Generate both headers from the repository root before compiling the host.

```sh
python3.14 -B tools/eidos-settings-probe/native/windows/page_frames.py platforms/desktop .local/page-win
```

The [generator](page_frames.py) embeds the desktop and toolbar fixtures.
It assigns the same synthetic window to both and supplies exact scoped
toolbar events alongside [DesktopFrames](desktop_frames.py) events.
The probe starts with a hidden empty wrapper and checks these transitions.

| Frame | Native page | Checks |
| --- | --- | --- |
| 1 | 1 | 1200 × 800 root, initial Find query, address and sidebar actions |
| 2 | 1 | 1300 × 850 root, larger clipped child, retained controls, Back, command and Find Next events |
| 3 | 2 | New child and new Find document, generation and query |
| 4 | Hidden | Address only, no navigation, commands or Find |
| 5 | Hidden | Explicit null content, then one disposal |

## Build evidence

On 31 December 2026 UTC the Mac host compiled and linked a Windows
ARM64 console executable using Aven `3eefb37d`, its
[synthetic factory](../PageSlotProbe.h), [hidden fixture](../../../eidos-find-probe/native/WinFixture.h)
and Eidos #53 `677b43421431fb3484bc84537938eb72dab2ed70`.
The [desktop](DesktopHost.cpp) and [toolbar](ToolbarHost.cpp) checks
supplied the existing control and event conventions.

| Artifact | SHA-256 |
| --- | --- |
| Settings archive | `66081e988118ccb3ed161565563d8b7d8178ec2611d7fdadc05efc9c100b5efd` |
| PageFrames.h | `459141e77ccc0523eb96672382b7a8158410cd760923e5c6258a45a29a8215ef` |
| PageSlotHost.exe | `3d169d9ae75ccd6d41ed10363954200a21ccd74bbe90741f547ae1f9c7133a69` |

**Build only.** No guest or executable was launched. Native event delivery,
geometry, clipping and disposal remain unverified. A synthetic Grid cannot
qualify real page HWND attachment, occlusion, focus or accessibility.

The host-side headless check fed the exact generated PageFrames.h bytes
to the same Rust factory with platform 2 selected at Aven `3eefb37d` and
Eidos #53. The five frames were accepted with keys 1, 1, 2, 0 and 0.
No frame requested focus or emitted a host intent.

## Eidos #55 cross-build

On 31 December 2026 UTC the Mac rebuilt the WinUI backend and client at
Aven `5583f5531cd08270efea22f3f30e848e4c5970a6` with clean Eidos
`847322c41277e3c894e9f09cf4c874f2057a10b2`. The host source, factory
header and both generated frame headers matched the #53 inputs. The
replacement in the same local slot verified as an ARM64 console executable.

| Artifact | SHA-256 |
| --- | --- |
| Settings archive | `20eb1f29dbfc56d56198f20091b759f18d3973a962c57fd49f22ece4a79c2823` |
| WinUI backend object | `0e2a7c0c00f9d46910a02c3768b453e70344be85016ab3d6310bdd823006d2a5` |
| PageSlotHost.exe | `770c76f1950db421bbea814dd11f0770fa94733fa1a74b6fc328cc40103e5ea8` |

This was a build check only. The Windows guest and probe were never
launched for this check. The frames still omit focus requests, so this
build supplies no evidence of native focus handling.

Separately, the integration driver replayed the exact PageFrames.h bytes
on Mac at the same Aven and Eidos revisions using the platform 2 factory
in Rust archive `7abf15fbca47cb597b398474d13a82dc5f924ce74063726a1fd805d44c29c708`.
All five frames were accepted headlessly with keys 1, 1, 2, 0 and 0,
zero focus requests and zero intents. This checks the shared receiver only.
