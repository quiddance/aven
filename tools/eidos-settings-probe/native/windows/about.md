# Hidden WinUI About version block · QUI-600

[AboutHost.cpp](AboutHost.cpp) mounts the inactive
[VersionView](../../../../platforms/desktop/about-view/src/version.rs)
through the [About factory](../AboutProbe.h) in a 560 × 500 DIP root.
The existing [WinUI fixture](../../../eidos-find-probe/native/WinFixture.h)
requires a hidden window and rejects activation. The test passes a fixed
synthetic UUID and platform 2. No browser, profile or release service runs.

| Snapshot | Expected block |
| --- | --- |
| Before any input | No version controls |
| ASCII `1` | Aven 1.2.3, Chromium 155.1, Windows ARM64 |
| ASCII `2` | Aven Development preview, Chromium 155.1, Windows x64 |
| Zero bytes | No version controls, including after another dispatcher turn |

The version strings use two line feeds. The second frame supplies an
empty application version and synthetic x64 metadata on the same ARM64
guest. Both frames require a centered version TextBlock, a visible enabled
**Copy version information** button, empty status and a separate left-aligned
copyright. Each of the three TextBlocks must enable text selection, accept
tab stops, use 15 DIP text and have no selected text. Replacement must
produce new identities for all four controls. Any host intent fails the run.

The test only inspects the button. It never invokes Copy or requests a
system operation. It cannot verify clipboard data, selection gestures,
success or failure messages, announcements, focus traversal, visible
layout or the surrounding About window.

## Reproduction and provenance · 31 December 2026

Follow the [Settings cross-build](README.md#cross-build) on macOS with
`.local/about-win`, `AboutHost.cpp`, `AboutHost.exe` and the combined
archive containing `aven_about_probe_create`. Use the same 53 hash-checked
runtime files and the approved Aven icon font and license in an isolated
Windows ARM64 staging directory. Launch without arguments, console,
activation or interaction. Require exit 0, empty stdout and the following
stderr marker after dispatcher shutdown.

```text
PASS: WinUI selectable About version, replacement and clear
```

The [native About owner](../../../../platforms/windows/WinUI/AppRelease.h#L105-L138)
and [shared model](../../../../plans/eidos/about-version.md) at Aven
`a78305b6` supplied the expected text and presentation. The
[factory](../../src/lib.rs) at `21fd426aad763949c81c3b31db23084967589b7e`
supplied the two synthetic states. The Mac cross-built source
`535aaa9fcfdfb24ee3b7ccd983ee05700e508a4a` against Eidos #38
`a05d7fe4ac248bbb7b75df258b34cb55c494c232`. Both guest invocations
passed. Each process exited and its verified temporary copy was retired.
The host transfer was retired too.

| Artifact | SHA-256 |
| --- | --- |
| AboutHost.cpp | `0788cc82bae2d0406824dd0828e081f3da1283b29ad6b197e629b87792f28e72` |
| AboutProbe.h | `ebc842fc70db83b9f08f71dfe5b4305853a54586b8b440c9e77ed373cc96949a` |
| Windows archive | `2e5f75f0f7eccbf2d9793d858d611dc580641e5a7b2cf32b6be66018e3d01364` |
| AboutHost.exe | `bc8d2e6b3ebe8d2384ae32db92cd983266a1980bb1faaa83e96980cf3ae2e312` |
