# Hidden Windows Settings heading reveal · QUI-638

[RevealHost.cpp](RevealHost.cpp) uses the [synthetic factory](../RevealProbe.h)
and the [hidden WinUI fixture](../../../eidos-find-probe/native/WinFixture.h).
It exercises one 480 × 300 ordinary ScrollViewer. The fixture never shows or
activates the window. It reads focus from the same XamlRoot before and after
updates and fails on any preference intent.

| Snapshot | Check |
| --- | --- |
| Initial | Empty viewer |
| ASCII 1 | Two Startup switches, three Tab switcher menus, Startup heading in view, Tab switcher below the viewport |
| ASCII 2 | Reveal the entire Tab switcher heading, then use ChangeView to return to the top |
| ASCII 3 | Repeat the consumed request and stay at the top |
| ASCII 4 | Replace both groups and reject the old revision without scrolling |
| ASCII 5 | Reveal the replacement Tab switcher heading |
| ASCII 6 | Return to Startup at the top |
| Empty bytes | Remove both groups, keeping the viewer |

Read both level-two headings from the actual controls. Measure their top in
the scroll content coordinate system and use ActualHeight, ViewportHeight
and VerticalOffset to check full vertical visibility. This measures layout
and scroll state in a hidden fixture. It cannot establish live focus,
visible animation, screen-reader behavior or pixel parity.

Follow the [cross-build recipe](README.md#cross-build) in a bounded
`.local/reveal-win` slot on macOS. Link the ARM64 console probe against
the matching settings archive. Run with no arguments, hidden, using the
verified isolated runtime and a disposable directory. Require exit 0,
empty stdout and the stderr marker below.

```text
PASS: WinUI heading reveal, replay and clear
```

## Verification · 1 January 2027

Aven host `c3cf4fbb`, factory `09e97d3a0d18d50bb9bc7b2ff2638e86a714477c`
and Eidos #51 `48b8fda22c4e113a6c24d08e711a4e8a2d8cb0c2`.
The factory's two synthetic preference groups, separated by 500 layout
units, and the Windows backend's deferred scroll request provide the
behavioral basis. No live Settings route was changed.

| ARM64 artifact | SHA-256 |
| --- | --- |
| Settings archive | `e506a7bba17fa936b78f2ead4eee4665d831c8fafd830b1e9f2d47ae611ecb55` |
| RevealHost.exe | `4aa4f843445cc4a6359e3213606e3d5d5d5d4702351e8eea7f90bb08f794e76e` |

The first host at `be9d7f82` passed reveal but failed the manual return
check after one dispatcher turn. The verified host awaits a final
ViewChanged at zero and checks the offset again before replay. The
first attempt with this host passed once, followed by a guest executor
exit 255 without probe output. The cause is unknown. After confirming
the slot was free, two consecutive launches of the identical binary
passed all seven steps with empty stdout, exit 0 and the expected marker.
Both verified 53 runtime files, icon font, license and executable. Both
temporary guest copies and the transfer were retired.
