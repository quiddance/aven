# QUI-606 · Local Settings search command

[MacSettingsCommand.swift](MacSettingsCommand.swift) is a disposable AppKit
host for [on-demand search](../../../plans/eidos/settings-demand.md).
There is no browser, application-level menu item, shortcut, event monitor,
clipboard operation, profile or external service in the exercise.

## What the host checks

- A keyless **Search Settings…** item belongs to the synthetic pane's menu.
  The test updates the menu and invokes its item directly. While the local
  filter has a live field editor, validation disables the item and the action
  refuses to run. The eligible prior responder is the pane itself.
- Each invocation uses the same Settings navigation owner, a fresh Swift
  demand session and a new [Eidos root](MacSearchSession.h). Initial and
  edited frames carry a positive little-endian UInt64 revision followed by
  the owner’s v1 JSON. Native callbacks enqueue session-tagged bytes only.
  After the callback returns, the host checks the exact marker and reads
  committed text from the matching attached, focused, unmarked field editor.
  It sends no search text in result frames and logs no editor contents.
- An unmatched query produces a disabled suggestion. Escape closes the
  transient editor, leaves General selected, preserves the local filter text
  and restores the pane responder. A second opening uses the Profiles
  capability and two matching headings. Down twice and Return must emit
  `pick:1`. Swift selects Profiles and authorizes the **Command bar search
  providers** heading before and after layout.
- The Back button on a third opening returns to General. Replaying either
  action must fail. Each opening receives a newer revision without a body
  before host disposal. The test checks field detachment, panel dismissal,
  focus and pending callbacks. Retirement disables the menu.

The current host also runs the [General pane journey](MacGeneralSearch.md).
The results below describe the original command exercise.

## Build and execution boundary

Use a Mac host and the [combined probe build](../README.md) with pinned
inputs. Reuse the verified EidosHost Apple module, bridge header and static
library for the same SDK. Use a separate bounded module cache. With
`module` set to that module directory, `lib` to the native Rust archive,
and `out` to an empty local scratch directory, the host link is equivalent to

```zsh
probe=tools/eidos-settings-probe/native
xcrun swift build --scratch-path .local/settings-core --product AvenCoreDesktopBridge -j 4
core="$PWD/.local/settings-core/debug"
xcrun swiftc -Onone -swift-version 5 -j 4 -package-name aven -parse-as-library \
  -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" \
  -I "$module" -I "$core/Modules" -import-objc-header "$probe/GeneralPaneProbe.h" \
  "$probe/MacSettingsCommand.swift" \
  -Xlinker -filelist -Xlinker "$core/AvenCoreDesktopBridge.product/Objects.LinkFileList" \
  "$module/libEidosHost.a" "$lib" \
  -framework AppKit -framework CoreText -o "$out/MacSettingsCommand"
codesign --force --sign - "$out/MacSettingsCommand"
codesign --verify --strict "$out/MacSettingsCommand"
shasum -a 256 "$out/MacSettingsCommand"
```

Never launch on the host. Use only the owned, initially stopped `aven-test`
guest with `--no-graphics --no-clipboard --no-audio` and read-only transfer.
Verify the owned process, Aqua session, no browser or competing probe,
free space, staged digest and signature. Run the guest copy with
`--guest-search` and disposable home and temporary directories. The
executable checks the argument and VirtualMac model before initializing
AppKit. Input goes directly to its own active key window. Retire the owned
copies after process exit and stop only the owned guest.

## Evidence and limits

On 31 December 2026, Aven `7eeb83e6` supplied the real Swift owners and
[Mac catalog](../../../plans/eidos/settings-catalog.md). QUI-605's
`MacSearchHost.swift` supplied the guest guards, key dispatch and table
inspection. QUI-606 factory `269703f0` supplied the header and Rust archive.
Eidos #39 was `8c2ce745cb25b685e86217a3e2dfe5d936819929`.

| Artifact | SHA-256 |
| --- | --- |
| Swift host source | `0007c2e13332a0db430bcf200d7015b8fea1e400880b2ba4e3e95faf568b4601` |
| EidosHost static library | `2fedb2b8681290d0e55cb0db8920b53c47d5d4391d6b1d5f394c73f8a83478e2` |
| Rust archive | `5ca32ad0395360ded20acd23e2db07d44cb2a92dff111151145789a367402dd5` |
| Signed arm64 executable | `833d602141bfc4136102a3c5ff82a2318a2a2319a96b7ddf075e62c280b44df1` |

Scoped Swift lint and format checks passed. Two fresh-home runs on hidden
macOS 26.6.2 passed. Both transfers were retired and the owned guest stopped.
The destination uses a synthetic heading label. Actual pane scrolling,
browser command dispatch, physical menu use, IME, assistive technology,
visual layout and motion remain unverified.

## QUI-620 · Native scroll check

On 31 December 2026 the [one-shot layout owner](../../../plans/eidos/settings-reveal.md)
and the Mac Profiles catalog at Aven `e061a3f6` supplied the target and
three static headings. The host now mounts a synthetic Profiles document
in an NSScrollView after dismissing the search field and restoring pane
focus. Its 320-point viewport and 450-point heading intervals deliberately
separate the labels across viewports. They are fixture dimensions only.

The target starts entirely below the viewport. Delivery must select the
second anchor and AppKit must scroll its entire frame into view. The host
then simulates manual scrolling to the third heading. Repeating completion
must leave that new visible rectangle unchanged and the delivery count at
one. Back removes the scroll view and restores General.

The Mac cross-built `9b9b7741117764490593194e408ea2e6ba53d33c` against
Eidos #43 `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac` using the host recipe
above. Two disposable-home runs passed on isolated macOS 26.6.2 with
graphics, clipboard and audio disabled. The guest copy and shared staging
were retired and the owned guest stopped. This verifies a synthetic native
document. Production pane enumeration, physical scroll input and animation
remain unverified.

| Artifact | SHA-256 |
| --- | --- |
| MacSettingsCommand.swift | `6aff8a204377c58310d883270ee94f1e67c6277aaa4e5ac2014b9d87deb4dae9` |
| EidosHost static library | `97266e692b2766e7e38c8882908f629359914daaa90e1f51a8e5e7f36a16439a` |
| Rust archive | `b6399ea10225a0fbd8e517523856372cfa8da86fa1aede2419109860a90962fd` |
| Signed arm64 executable | `d7c62afea21d0e159798d3a4bfa330d08e3c7b6630299f0fb3603fef14799184` |
