# Linux desktop identity

`aven.png` is a 256-pixel copy of Aven's approved Fold ivory master,
`assets/aven-icon/fold/ivory.png` (SHA-256
`0350bec6e616895696034b8fbf55f97f27e98f648f112bc73e86a90458068a16`).
It was resized on 5 December 2026 with macOS `sips`; no artwork was redrawn.
Original provenance: `assets/aven-icon/prompts.txt` and
`assets/aven-icon/white-transparent-notes.txt`.

Regenerate from the repository root:

```sh
sips -s format png -z 256 256 assets/aven-icon/fold/ivory.png --out platforms/linux/assets/aven.png
```

The preview runner installs the PNG in the user's hicolor icon theme and
`aven.desktop` in their applications directory before starting the browser.
The desktop filename matches the native Wayland app ID `aven`; X11 uses
`StartupWMClass=Aven`. The launcher starts the existing preview service,
preserving its runtime, environment and profile rather than starting a second
browser. Distribution packaging needs its own executable launch entry.
