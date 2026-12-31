# Hidden WinUI permission probe · QUI-583

[PermissionHost.cpp](PermissionHost.cpp) mounts two independent 336 × 360
DIP test surfaces in one hidden window with the same synthetic UUID.
Both take the four [QUI-582 frames](../../../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl)
in order. The host checks native text including both LF-separated details,
the Windows order Allow, optional Allow This Time, Don’t Allow, and
disabled choices before the owner enables them.

On the first surface, invoke Allow This Time, Block and Allow through
automation peers on revisions 2, 3 and 4. Check synchronous disabling of
all choices and one deferred callback per revision with the expected
window, token and named decision. Clear both surfaces with zero bytes
before delivery of the last callback. Its old token must survive delivery.
The second surface keeps enabled buttons across replacement and clear,
invokes those detached buttons, and requires zero deliveries. Verify both
roots stay empty through the final dispatcher turn.

This checks synthetic dispatch only. The host never requests a permission
or performs a grant. Disabled controls are inspected. Real pointer and
keyboard input, visible styling, timing, focus, screen readers and Swift
reply authorization require separate qualification.

## Reproduction

Use the [Settings cross-build](README.md#cross-build) with the combined
permission factory archive. In that snippet substitute a fresh bounded
`.local/permission-win` slot, `PermissionHost.cpp` and `PermissionHost.exe`.
Before compiling, insert

```python
import subprocess

fixtures = root / "platforms/desktop/permission-view/tests/fixtures"
subprocess.run([sys.executable, "-B", source.parent / "permission_frames.py", fixtures, out], check=True)
includes.insert(0, out)
```

In the isolated ARM64 guest use the same runtime and process checks as
Settings. Invoke without arguments or visible console. Expect exit 0 and
the following stderr line after shutdown.

```text
PASS: WinUI permission order, availability, grouped text and revocation
```

## Sources

31 December 2026. Aven `d45be902` shared permission view and fixtures,
the combined factory at `8efe0b13`, the existing WinFixture.h host, Eidos #29 `6c043043` and its WinUI
backend. The generator pins the normalized LF fixture bytes before
embedding as octal literals. Native text and decision expectations are
independent of the generator. No new UI or production routing is enabled.
