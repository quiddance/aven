# Hidden WinUI Settings header · QUI-592

**Closed header verified. Native popup blocked.** Keep the popup-enabled
executable out of hidden runs pending qualification of window activation.
The two independent entry points share [control checks](SettingsSearchFixture.h).
[SettingsClosedHost.cpp](SettingsClosedHost.cpp) mounts the inactive
[shared Windows header](../../../../platforms/desktop/settings-view/src/header.rs)
in one 640 × 360 DIP WinUI root. The fixture uses the existing hidden
window, activation guard and watchdog in WinFixture.h. No profile,
browser, Settings navigation, keyboard injection or focus request runs.

The [synthetic frames](../../../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl)
come from the [Settings search owner](../../../../plans/eidos/settings-search.md).
The owner UUIDs are independently fixed in the host. The host passes exact
lines without line endings. Zero bytes revoke the header.

The [closed factory](../SearchProbe.h) accepts only frames 2 and 5 followed
by clear. It never requests suggestions. A property observer fails the run
if popup visibility changes. The probe invokes Back at revision 2, verifies
immediate consumption and its one deferred scoped delivery, then checks
replacement and clear. It checks native editor identity, availability,
placeholder, accessibility name, query, glyph and maximum list height.

## Popup exercise pending qualification

[SettingsSearchHost.cpp](SettingsSearchHost.cpp) retains the separate full
sequence and its strict assertions. These are intended checks.

- Inspect the same AutoSuggestBox before, during and after the sequence.
  Check its name, placeholder, enabled state, empty text and selection policy.
- Inspect the first two ordered native list items and disabled Back.
  Request closure through the public suggestion-list property. Check
  the open and dismissal callbacks and release of the item source.
- Invoke Back at revision 2 through a ButtonAutomationPeer. Check immediate
  consumption and one deferred action for the original window and session.
- Replace the disabled, noninteractive empty message with two new choices
  before the dispatcher settles. Check item identities, names and order.
  Reject any action from the retired Back button, invoking its automation
  peer only if still enabled. Check closure and retirement through frame 5
  and clear.

Visibility markers describe the control property. They cannot establish
visible popup placement or accessibility with a screen reader. The hidden
host does not synthesize native SuggestionChosen, QuerySubmitted, user text
or Escape. Native keyed acceptance, stale popup gestures, IME and interactive
focus remain unverified. No renderer workaround or production route is used.

## Reproduction

Follow the [Settings cross-build](README.md#cross-build) on macOS with the
closed search factory archive, Eidos #33, output directory `.local/closed-win`,
`SettingsClosedHost.cpp` and `SettingsClosedHost.exe`. Before compilation
include the generated header directory.

```python
import subprocess

fixtures = root / "platforms/desktop/settings-view/tests/fixtures"
subprocess.run([sys.executable, "-B", source.parent / "search_frames.py", fixtures, out], check=True)
includes.insert(0, out)
```

Stage the same verified 53 runtime files and the [approved icon font and
license](../../../../assets/icons/README.md) as AvenIcons.ttf and
AvenIcons-LICENSE.txt. The probe checks the regular Back glyph from
`platforms/desktop/icons/aven_font_icons.h` and its decorative treatment.
Run without arguments, console or activation in the isolated ARM64 guest.
Require exit 0, empty stdout and the following stderr line after shutdown.

```text
PASS: WinUI closed Settings header, icons, Back and clear
```

## Provenance · 31 December 2026

Aven draft `076d01d0` supplied the synthetic Windows search sequence and
hidden host conventions. Eidos #31 `40f6ba2847623c399316f386f8cad51fa3e2679a`
supplied the WinUI backend, including deferred property observation and
row identity handling in `backends/windows/suggestions.h`.

### Failed popup attempts

- `63b7320e` with factory `d1973d0a` failed the open-list assertion.
  Executable SHA-256 `814c00d7376f8f1b087980612fac70d91e7d71997e2a8b49c5f985d87a12f1b6`.
- `2e904dfd` with the same factory recorded a loaded and enabled field,
  a loaded root, XamlRoot present, two items and a closed list. It received
  `hidden:1`. After dispatcher settlement the source was absent. The guard
  then reported unexpected activation after the dismissal checkpoint.
  The exact activation trigger remains unknown. Executable SHA-256
  `c89e9c581974539e1e97313a5758830d1d0b82b8e0e3e36bdf83bd8225786562`.

Both guest processes exited unsuccessfully. Both temporary copies and
transfers were retired. The observed initial closure is consistent with
the #31 backend applying suggestions before synchronizing enabled state.
The #33 backend changes that order. The full popup executable was
cross-linked only on #33. Native popup behavior remains unresolved.

### Windows ARM64 evidence

Mac cross-build at Aven `872ee409e0879ed3bb27b5b902a53f6defd11da7`,
factory `d907193cad3226cee711812c1f63f9d3a64e4980`, Eidos #33
`d4b3c21d070b9e9a6bf92a944929949055fbaf92`. The closed executable
passed twice with the exact stderr marker above, exit 0 and no stdout.
The Back glyph was U+F018. The search icon was U+F132 in the packaged
Aven font at 15 DIP with text scaling disabled. The maximum list height
property was 320 DIP. This verifies assigned properties only.

| Input | SHA-256 |
| --- | --- |
| Synthetic JSONL | `27e7b4a1347a485fbf7bb168ef32d843bdf021bcd830c8cb71af2035cb79d0a9` |
| Windows archive | `e4b517c0d22b0ab9f2c877f9ced75a1be22694789f1b7a9bdf8c36754614c3bd` |
| SettingsClosedHost.exe | `1573bc1c80eacbb2be0e635ee798855017d9e0f32c2463bc3f0b035b0a79e5a1` |
| Non-GUI test executable | `01634839da8fe866d02ddddfa15d7cadb8020c9d0413d3d3869bb383b7846d1f` |

The [Rust factory tests](../../tests/host.rs) ran separately as a Windows
console executable with only the `search_` filter. On #33 both runs passed
five tests each with ten filtered out. The tests feed synthetic ABI events
for a keyed submission, duplicate and stale rejection, empty state, Enter,
Back, edit, dismissal, wrong scope, sequence and the closed-only factory.
An earlier pass at Aven `d70e8de2` and Eidos #32
`495a87d789169e2d8d34e43038f0e011ac06275d` passed the four pre-existing
search tests twice with ten filtered out. Console SHA-256
`dfc2bd53dc1add88e18ad31235b4896e40760ef053931046e22bbbf314003dc3`.
All console runs returned zero. Guest copies and transfers were retired.
