# Windows Find input and feedback · QUI-547

Source audit on 31 December 2026. The WinUI reference at Aven
`a3cfd503a83a29eeb315b8295dae404918f97a3d` matched the probe checkout
`249e5a4eccd13dd107d9ee0532ef3848d3499e78` under `platforms/windows/WinUI`.
The original candidate used [Eidos #17](https://github.com/quiddance/eidos/pull/17).
These findings describe assigned properties and event handlers.
The [documented browser run](../../../docs/UI_BEHAVIOR.md#L4536) covered
ordinary Find behavior. It did not establish remap, pointer or contrast parity.

## Shortcut labels

[Windows defaults](../../../core/Sources/AvenCore/ShortcutDefaults.swift#L148-L150)
go through the [scoped controller](../../../core/Sources/AvenCoreDesktopBridge/DesktopShortcuts.swift#L69-L83).
After a [successful save](../../../platforms/windows/chromium/shortcut_native.h#L63-L80),
the [route refresh](../../../platforms/windows/chromium/shortcut_native.h#L153-L222)
joins each command's [formatted bindings](../../../platforms/windows/chromium/window.cc#L2822-L2858)
with ` / `. Bound [regular](../../../platforms/windows/WinUI/AvenView.h#L777-L780)
and [private](../../../platforms/windows/WinUI/PrivateWindow.h#L358-L365)
owners supply their own maps to [Find](../../../platforms/windows/WinUI/PageFindBar.h#L137-L142).
The [hint helper](../../../platforms/windows/WinUI/TitleBar.h#L23-L49)
keeps the automation name separate from the shortcut.

| Control name | Default accelerator after binding | Default assigned tooltip | After rebinding or disabling |
| --- | --- | --- | --- |
| Find in page | Ctrl+F | None assigned by Find | Use the current Find label, empty when absent |
| Find Previous | Ctrl+Shift+G | Find Previous (Ctrl+Shift+G) | Replace both accelerator and parenthesized label |
| Find Next | Ctrl+G | Find Next (Ctrl+G) | Replace both accelerator and parenthesized label |
| Close Find | None assigned by Find | Close Find | No change, including when Dismiss Active Feature changes |

Before binding, buttons have bare titles. An absent or empty arrow binding
clears its accelerator and restores the bare tooltip. A missing route or
failed binding lookup can skip refresh altogether. Check both cases, then
restore defaults and verify a second owner does not retain stale labels.

The initial probe at `249e5a4e` assigned bare button titles unconditionally.
The [updated binding](../src/lib.rs#L196-L238) accepts complete tooltip
strings from the [host](../README.md#L38-L55). Eidos [sets native tooltips](https://github.com/quiddance/eidos/blob/b25384ab0e3d75af01814d74b1f19e0de76962c7/backends/windows/main.cpp#L707-L710).
The #17 backend did not assign WinUI AcceleratorKey. The
[visual collector](../visual/windows/Capture.cpp#L257-L281) extracts a closed
panel without supplying browser shortcuts, so even exact resting pixels
could miss this gap.

## Keyboard and focus

- [Main](../../../platforms/desktop/chromium/desktop.cc#L23109-L23123)
  requires a loaded document. [Show](../../../platforms/windows/WinUI/PageFindBar.h#L174-L198)
  can focus and select the query, and refuses a constrained popup.
  [Recent Tabs](../../../platforms/windows/WinUI/PageFindBar.h#L149-L159)
  can block hit testing, switch the panel to raw accessibility and restore
  focus outside composition. The probe has a [selection request](../src/lib.rs#L275-L288)
  but no browser popup owner.
- [Field preview](../../../platforms/windows/WinUI/PageFindBar.h#L81-L106)
  skips composition. Escape dismisses, Ctrl+F selects all, Enter or Ctrl+G
  steps and Shift reverses direction. The handler directly tests those
  keys without consulting overrides or suppressing repeats. The
  [browser also filters shortcuts](../../../platforms/windows/chromium/shortcut_native.h#L1134-L1241)
  and [routes Find](../../../platforms/windows/chromium/shortcut_native.h#L854-L864).
  Its fallback can consume retired defaults except on native cancellation
  and the special editor-popup path. Test remapped, disabled and retired
  defaults from the page and focused field independently. Source alone cannot establish which handler wins
  for each popup HWND.
- [Eidos Return handling](https://github.com/quiddance/eidos/blob/b25384ab0e3d75af01814d74b1f19e0de76962c7/backends/windows/main.cpp#L723-L750)
  checks composition and suppresses repeated submissions. The
  [probe](../src/lib.rs#L165-L222) emits modifier-bearing submit intents
  and button actions. It does not install Find-specific Ctrl+F, Ctrl+G or
  Escape bindings. Check held keys, IME commit and cancellation, Tab order
  in both directions, focus restoration, and a single action per gesture.
  Empty input disables both arrows. A nonempty zero-match query enables
  both on [main](../../../platforms/windows/WinUI/PageFindBar.h#L200-L206).
  The candidate relies on host flags and its delivery guard.

## Feedback and color

[Find buttons](../../../platforms/windows/WinUI/PageFindBar.h#L208-L218)
use [header styling](../../../platforms/windows/WinUI/SidebarStyle.h#L338-L358)
with 24 DIP bounds, 12 DIP glyphs, zero padding and border, and
[8 DIP corners](../../../platforms/desktop/prototype/appearance.h#L38-L40).
Normal and disabled backgrounds are clear. The header pointer-over brush
uses 12% primary, pressed uses 14% (alpha 31 and 36).
[Palette changes](../../../platforms/windows/WinUI/SidebarStyle.h#L282-L321)
mutate the shared brushes. The probe sets the ordinary secondary foreground
and requests Plain. [WinUI maps Plain](https://github.com/quiddance/eidos/blob/b25384ab0e3d75af01814d74b1f19e0de76962c7/backends/windows/appearance.h#L365-L390)
to SubtleButtonStyle when available. It supports an optional hover override.
The #17 probe omitted the header hover brush, pressed and disabled resources,
and explicit button radius. Check resolved template colors
and glyphs at rest, over, pressed, disabled and after release. The separate
[140 ms sidebar panel transition](../../../platforms/windows/WinUI/SidebarStyle.h#L168-L175)
is not installed on Find buttons. Native template timing and reduced-motion
behavior remain unverified.

[Main's field](../../../platforms/windows/WinUI/PageFindBar.h#L45-L80)
switches a clear outline to secondary on focus and back on blur. Its
placeholder stays secondary across normal, hover and focus.
[Regular](../../../platforms/windows/WinUI/BrowserBackground.h#L292-L343)
and [private](../../../platforms/windows/WinUI/PrivateWindow.h#L2545-L2580)
high contrast use system foreground and background, with opaque secondary.
Ordinary private uses a dark popup (#1a1e26), distinct from regular dark
(#23272e). The [probe](../src/presentation.rs#L82-L150) uses light or dark
RGB with fixed secondary alpha 184. Check high contrast in a dedicated
environment, including disabled glyphs, focus edge, count and placeholder.
Keep [mounted text recoloring](../visual/windows/brush-diagnostic.md)
separate from pointer-state comparisons.

## Evidence boundary

The existing [hidden check](FindPresentation.cpp#L404-L444) covers names,
bounds, count and enabled states. A nonactivating diagnostic can read
`ToolTipService::GetToolTip`, `AutomationProperties::GetAcceleratorKey`,
peer names, tab-stop flags, corner radii and local brush resources on
loaded controls. Supply synthetic label maps before and after mounting.
Check raw and effective names independently, including after clearing a
binding. Do not open a tooltip or move the pointer.

The Windows App SDK 2.6.5 projections expose
`VisualStateManager::GetVisualStateGroups` and `GoToState`. If a template
exposes the intended state, a hidden diagnostic could request it, verify
the reported current state and capture the panel. Label such pixels as
forced template states. They cannot prove pointer entry, capture, release
outside, tooltip dwell or placement, or keyboard traversal. Eidos
[observes actual button properties](https://github.com/quiddance/eidos/blob/b25384ab0e3d75af01814d74b1f19e0de76962c7/backends/windows/main.cpp#L230-L259).
A forced visual state or automation peer invocation does not establish
those transitions. Reserve real gestures and visible tooltip checks for
an exclusive test guest. The property readback below used no real input.

## Mounted property readback with Eidos #17

On 31 December 2026 the Mac host cross-built a scratch variant of the
[collector](../visual/windows/Capture.cpp) at Aven
`bedaeaf08410f8cd016c17d7737e97af9e1ee7b0` with the standalone
`apple-submit-selection` feature and Eidos
`b25384ab0e3d75af01814d74b1f19e0de76962c7`. The WinUI reference files
still matched main. Two hidden Windows ARM64 processes each attached one
360 DIP panel. The reference received synthetic `BrowserTitleBar` label
maps through `SetShortcutHints`. The candidate received matching complete
button strings through `help`. Neither process read or wrote user bindings.

| Checkpoint | Assigned tooltip result on both panels | Main accelerator values in field, Previous, Next order |
| --- | --- | --- |
| Before labels | Bare button names | All empty |
| Defaults | Exact default strings above | Ctrl+F, Ctrl+Shift+G, Ctrl+G |
| Synthetic replacement | Find Previous (Ctrl+Shift+J), Find Next (Ctrl+J / F3) | Ctrl+Alt+F, Ctrl+Shift+J, Ctrl+J / F3 |
| Empty map or omitted help | Bare button names | All empty |
| Defaults restored | Exact default strings above | Ctrl+F, Ctrl+Shift+G, Ctrl+G |

**With #17, candidate accelerators stayed empty at every checkpoint.**
Both panels retained the same three loaded and enabled buttons, their
automation peer names, the field name and the unfocused query `alpha`.
The input had no tooltip. Close had no accelerator and kept its bare
tooltip in the paired sequence. Two extra candidate steps cleared Previous
with an empty string, assigned 次へ and 閉じる to Next and Close, then
restored bare titles using omission and null. All property checks passed
against these separate expectations. Shortcut subscriptions, real tooltip
presentation, key delivery and pointer feedback remain outside this run.

An initial reference run exited 0 but the host filter missed the combined
progress lines. The host split the literal newline separators for the
recorded reference repeat and candidate run. The executable stayed unchanged
and each process retired. Executable SHA-256
`ebd127dc9ae6c615a874175ad22d7fbfe1399aa77bd5f807a60fb86417b74f57`.

## Accelerator and feedback readback with Eidos #19

On 31 December 2026 the Mac host built the standalone Find archive at
Aven `9f56ca1ee0bd6d3f4813d7a8dd921ded9fc321bf` with
`apple-submit-selection,button-feedback,windows-accelerator` and
[Eidos #19](https://github.com/quiddance/eidos/pull/19)
`8a215e3765edc891d9aa940d61c5ac086b488829`. A scratch collector used the
same reference files as above. Two independent hidden runs per side
exited 0 on Windows ARM64 at 100% scale with ordinary contrast.

Both sides now matched the five label checkpoints above, including
[field](../src/lib.rs#L134-L140) and [arrow](../src/lib.rs#L228-L238)
accelerators, tooltip text and stable button peer names. Close had no
accelerator. A partial candidate update cleared Query explicitly, omitted
Previous and set Next to F4 with separate tooltip text. The localized
override and reset checks also passed. These were synthetic snapshots,
without the browser settings subscription or key delivery.

Across light → dark → light, all three retained buttons on both sides
had 8 DIP corners, pointer-over and pressed resources using the active
primary RGB with alpha 31 and 36, and transparent disabled resources.
The candidate passed both the regular and Subtle
[resource checks](https://github.com/quiddance/eidos/blob/8a215e3765edc891d9aa940d61c5ac086b488829/backends/windows/appearance.h#L137-L153).

For each palette the diagnostic requested Normal → PointerOver → Pressed
→ Disabled → Normal without transitions and confirmed the template's
current state before and after each bitmap. All buttons remained enabled,
unfocused and free of pointer contact. The following exact comparisons
cover 15 full 360 × 48 DIP panels each, without masking.

| Comparison | Changed frames | Changed pixels | Maximum channel delta |
| --- | ---: | ---: | ---: |
| Main vs candidate | 3 | 30 | 23 |
| Main repeat vs candidate repeat | 3 | 24 | 22 |
| Main vs its repeat | 0 | 0 | 0 |
| Candidate vs its repeat | 3 | 18 | 23 |

Only forced PointerOver and Pressed differed, at six positions along the
right rounded edge of each affected button. Positions and sizes matched.
The source of the variation is unresolved. This test does not qualify
real hover, press, transitions, disabled interaction or visible tooltips.
It used a different query setup from the paired snapshot collector and
does not supersede its results. Scratch executable SHA-256
`6bf65acddb0cfa6ea2b07ca0ad82c9a384c91c024c031147feac89e8ced60a45`.
