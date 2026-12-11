# Aven Windows app artwork

These files package Aven's existing approved Fold ivory icon for Windows. The
artwork is unchanged apart from native resizing; no new logo, crop, recoloring,
reference-image tracing or generated design was introduced.

Source: [`assets/aven-icon/fold/ivory.png`](../../../assets/aven-icon/fold/ivory.png),
Aven's selected master generated on 6 November 2026. Its existing provenance is in
[`assets/aven-icon/prompts.txt`](../../../assets/aven-icon/prompts.txt) and
[`white-transparent-notes.txt`](../../../assets/aven-icon/white-transparent-notes.txt).
Source SHA-256: `0350bec6e616895696034b8fbf55f97f27e98f648f112bc73e86a90458068a16`.
The existing macOS application also uses this master; its files are unchanged.

Packaged on 21 November 2026 with macOS `sips` and the standard-library ICO
container writer [`tools/windows_icon.py`](../../../tools/windows_icon.py):

```sh
python3 tools/windows_icon.py
```

- `Aven.ico` contains independent RGBA PNG frames at 16, 20, 24, 32, 40, 48,
  64, 128 and 256 pixels. It is copied beside the executable for WinUI's native
  `AppWindow.SetIcon` and into Chromium's existing unbranded Windows icon path.
- `Logo.png` and `SmallLogo.png` are 600- and 176-pixel copies of the same master,
  matching the existing Windows visual-element raster inputs. Staging replaces
  those two Chromium tile assets without changing the manifest or its layout.

Windows-only staging in `platforms/desktop/build.py` replaces the existing
`chrome/app/theme/chromium/win/chromium.ico` resource input. The pinned upstream
`chrome/app/chrome_exe.rc` uses it for the first executable icon; the
`chrome/app/chrome_dll.rc` uses it for `IDR_MAINFRAME`. Their resource names,
indices and other icons stay unchanged. Shortcuts can use the installed
executable's icon index 0 or the installed `Aven.ico` at index 0. The persistent
Aven Dev shortcut uses the latter; no OS icon-cache reset is part of this change.

Permitted implementation sources, inspected on 21 November 2026:

- Aven's own master, provenance and existing icon staging in `tools/engine.py`.
- Official Chromium 158.0.8127.18 at commit
  `6449d9f9a6a906edff724b7b220199b3fde4615c`:
  [launcher resources](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/app/chrome_exe.rc),
  [browser resources](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/app/chrome_dll.rc)
  and the existing `chrome/BUILD.gn` visual-elements copy target.
- Microsoft's public [AppWindow.SetIcon](https://learn.microsoft.com/en-us/windows/windows-app-sdk/api/winrt/microsoft.ui.windowing.appwindow.seticon?view=windows-app-sdk-1.8)
  API. Missing/unusable artwork falls back without preventing window creation.

Host validation checked all nine PNG frame dimensions/RGBA formats, native ICO
decoding and identical regeneration of all three files. On Windows 11 ARM64 at
192 DPI, the resource and WinUI builds passed; the extracted executable index-0
icon was visually checked against Aven's Fold, and the real browser had nonzero
small/large HWND icons and the expected modules. A window capture showed its
live page; a full-VM capture confirmed the installed Aven Dev desktop shortcut
and running taskbar icon. The persistent install/profile was preserved through
a graceful update. [Window result](../../../.local/windows-e2e/windows-native-user-sidebar-branding-visible-v3/result.json) ·
[Installed Dev result](../../../.local/windows-e2e/windows-native-user-sidebar-dev-branding-visible-v1/result.json) ·
[Taskbar capture](../../../.local/windows-e2e/windows-native-user-sidebar-dev-branding-visible-v1/taskbar-capture.png).
Other DPI values, private/Glance/Settings icon presentation, older Windows and
x64 remain unverified. This note records these assets and does not establish
clearance of the wider application.
