# Hidden WinUI Settings header · QUI-592

[SettingsSearchHost.cpp](SettingsSearchHost.cpp) mounts the inactive
[shared Windows header](../../../../platforms/desktop/settings-view/src/header.rs)
in one 640 × 360 DIP WinUI root. The fixture uses the existing hidden
window, activation guard and watchdog in WinFixture.h. No profile,
browser, Settings navigation, keyboard injection or focus request runs.

The [synthetic frames](../../../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl)
come from the [Settings search owner](../../../../plans/eidos/settings-search.md).
The owner UUIDs are independently fixed in the host. Each line goes to
the named Rust factory without a line ending. Zero bytes revoke the header.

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
search factory archive, Eidos #31, output directory `.local/search-win`,
`SettingsSearchHost.cpp` and `SettingsSearchHost.exe`. Before compilation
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
PASS: WinUI Settings search rows, dismissal, Back and clear
```

## Provenance · 31 December 2026

Aven draft `076d01d0` supplied the synthetic Windows search sequence and
hidden host conventions. Eidos #31 `40f6ba2847623c399316f386f8cad51fa3e2679a`
supplied the WinUI backend, including deferred property observation and
row identity handling in `backends/windows/suggestions.h`.
