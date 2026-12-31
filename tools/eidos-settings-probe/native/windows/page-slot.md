# Synthetic WinUI page slot · QUI-650 and QUI-651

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
| 3 | 2 | Commands close, new child and new Find document, generation and query |
| 4 | 2 | Find closes, retained child with neither overlay |
| 5 | Hidden | Address only, no navigation, commands or Find |
| 6 | Hidden | Explicit null content, then one disposal |

Frames 2 through 4 hold the root size fixed. The probe checks exact
page bounds across the command closure and simultaneous page replacement,
then isolates Find dismissal on the same page. It checks that the command
button, Find editor, count and three Find buttons fit inside the page
whenever present. Back and the address stay above it and the active
sidebar action stays to its left.

## QUI-650 build evidence

The following two builds used the earlier five-frame generator without
the page-only step. Use the listed Aven revisions to reproduce those inputs.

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

## QUI-651 overlay cross-build

On 31 December 2026 UTC the Mac cross-compiled the six-frame host at
Aven `09c37f7a` with the overlay factory at `3498607d`. It reused the
verified Eidos #55 backend object above read-only. The output headers
identified a Windows ARM64 console executable.

| Artifact | SHA-256 |
| --- | --- |
| Settings archive | `520fa2f265c63a0d4236f19c35ff99cd7981f8f2b640ca6cb0b47f08a07e24ba` |
| PageFrames.h | `7509741efb79e4853ff7b8cb3f7ddf8d0590da095f737451ae8dce948893891c` |
| PageSlotHost.exe | `249ff099653607879459fe57a1e5e83b0e4aa0d6f36fc1789b48862b13d0cfc1` |

The integration driver separately replayed this exact header on Mac
against `635ea8c3` with platform 2. All six frames were accepted with
keys 1, 1, 2, 2, 0 and 0, zero focus requests and zero intents.
This covers the shared receiver. No guest or executable was launched.
WinUI layout, event delivery, clipping and disposal remain unverified.
Even a successful synthetic run would leave real HWND occlusion,
hit testing, focus and accessibility open.

## QUI-652 and QUI-653 · WinUI overlay and Find width

The default probe keeps the original six-frame sequence and event checks.
Pass `--overlay` as the sole argument to select the command overlay factory.
Both paths require a Find editor at least 100 logical units wide for these
short counts. They query the attached XAML visual tree at the command row
center and one unit inside the page's left edge at the editor's midline.
The synthetic Grid has a transparent brush so it can receive hits.

With no shield the exposed point must hit the page and the editor center
must hit Find. With commands open in overlay mode the same page-sized Canvas
must intercept both points before and after resizing while allowing the
command row to receive hits. The Canvas must refuse tab stops and focus
on interaction. The overlay path skips the automation invocation of
covered Find Next. On replacement the shield must unload and the exposed
page and editor must receive hits again.

The integration driver replayed the same generated six frames as QUI-651
through both platform 2 factories on Mac at `2367585a` with Rust archive
`8999df182891af6a7c0d3660c0eda245af5bdf87e92839356a39a876397f2be0`.
Both accepted page keys
1, 1, 2, 2, 0 and 0 without focus requests or intents.
The attached checks do not inject pointer events. Eidos #57's consumption
of pointer-down and dismissal on matching release require separate native
verification, as do hit order, Find width and real page occlusion.

On 31 December 2026 UTC the Mac cross-built the Windows backend and
probe with Aven `2367585a23328aeea3407ae376d7a451040072ce` and Eidos #57
`0c9a656db53e61fd8a120dc061ad51c0e4eb6713`. The backend's scrim handling
and Aven's WinUI SidebarSpaces hit queries informed these checks. The
output headers identified an ARM64 console executable. Neither a Windows
guest nor the executable was launched.

| Artifact | SHA-256 |
| --- | --- |
| Settings archive | `89b379541b647d8bfd0d245c315ab6c1ce2e0cbe8be55609f1741cc9d212f603` |
| WinUI backend object | `e786005777ce2c75b65a076d4254d0177fab0249ece7c228de5aaf4e50009075` |
| PageSlotHost.exe | `be0ba5c7e64eee9e5b9604905c78d039da1b5a1791dbc9cbe9a8642106d81634` |
