"""Capture real Ozone composition over a disposable native Wayland underlay."""

import argparse
import json
import os
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path
from statistics import median

from pinned_smoke import browser_driver, check_session, origin_for
from pinned_space_editor_smoke import DRAFT, DRAFT_TEXT, PAGE, editor_pages, seed_editor

UNDERLAY = {"first": (38, 172, 201), "second": (211, 74, 108)}
CAPTURES = ("material-translucent", "material-opaque", "material-contrast")


def underlay_window(root):
    import gi

    gi.require_version("Gtk", "4.0")
    from gi.repository import Gio, GLib, Gtk

    application = Gtk.Application(application_id="local.aven.MaterialFixture", flags=Gio.ApplicationFlags.NON_UNIQUE)

    def activate(app):
        window = Gtk.ApplicationWindow(application=app, title="Aven Material Underlay")
        provider = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_display(
            window.get_display(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
        previous = None

        def refresh():
            nonlocal previous
            color = (root / "color").read_text().strip()
            if color != previous:
                rgb = UNDERLAY[color]
                provider.load_from_string(f"window {{ background-color: rgb({rgb[0]}, {rgb[1]}, {rgb[2]}); }}")
                window.queue_draw()
                (root / "ready").write_text(color)
                previous = color
            return True

        refresh()
        GLib.timeout_add(40, refresh)
        window.maximize()
        window.present()

    application.connect("activate", activate)
    return application.run([])


@contextmanager
def underlay(root):
    (root / "color").write_text("first")
    process = subprocess.Popen(
        [sys.executable, __file__, "--underlay", str(root)],
        env={**os.environ, "GDK_BACKEND": "wayland"},
    )
    try:

        def color(name):
            update = root / "next-color"
            update.write_text(name)
            update.replace(root / "color")
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    break
                status = root / "ready"
                if status.is_file() and status.read_text().strip() == name:
                    return
                time.sleep(0.05)
            raise RuntimeError(f"The owned Wayland underlay did not repaint {name}.")

        color("first")
        yield color
    finally:
        if process.poll() is None:
            process.terminate()
        process.wait(timeout=5)


def exercise(driver, atspi, server, color, personal, report, *, high_contrast):
    def bounds(item):
        rect = item.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return [rect.x, rect.y, rect.width, rect.height]

    def opacity():
        saved = json.loads(driver.workspace_path().read_text())
        return next(space for space in saved["spaces"] if space["id"] == personal)["theme"]["opacity"]

    driver.launch()
    driver.present(PAGE, "document web")
    driver.click("Set fixture draft", "button")
    driver.wait(lambda: driver.text(DRAFT) == DRAFT_TEXT, "the active Chromium document draft")
    (token,) = server.loads["personal"]
    report["geometry"] = {
        "frame": bounds(driver.present("Aven", "frame")),
        "sidebar": bounds(driver.present("Sidebar")),
        "document": bounds(driver.present(PAGE, "document web")),
    }
    if opacity() != 0.55:
        raise RuntimeError("The fixture did not start with its authored translucent Space opacity.")

    def capture_pair(label):
        assert label in CAPTURES
        for name in UNDERLAY:
            color(name)
            driver.wait_for_active_window()
            driver.capture(f"{label}-{name}")
            if (
                driver.text(DRAFT) != DRAFT_TEXT
                or server.loads["personal"] != [token]
                or server.requests.count("/personal") != 1
                or bounds(driver.present(PAGE, "document web")) != report["geometry"]["document"]
            ):
                raise RuntimeError("Changing the underlay affected the live Chromium page or geometry.")

    if high_contrast:
        capture_pair("material-contrast")
    else:
        capture_pair("material-translucent")
        driver.focus("Space Settings", "button")
        driver.key("Space")
        driver.click("Edit Space…", "menu item")
        driver.present("Edit Space", "dialog")
        driver.click("Theme", "button")
        driver.focus("Opacity", "slider")
        for _ in range(7):
            driver.key("Up")
        driver.wait(lambda: opacity() == 1, "opaque Space intensity to save through native controls")
        driver.key("Escape")
        driver.wait(lambda: not driver.find("Edit Space", "dialog"), "the editor to dismiss")
        capture_pair("material-opaque")
    roles = driver.process_roles()
    driver.request_close()
    driver.wait_for_clean_exit(roles)
    return ["owned-underlay-pairs-captured", "live-chromium-draft-preserved", "clean-exit"]


def read_capture(path):
    width, height = map(
        int, subprocess.check_output(["magick", "identify", "-format", "%w %h", path], text=True).split()
    )
    rgb = subprocess.check_output(["magick", path, "-alpha", "off", "-depth", "8", "rgb:-"])
    if len(rgb) != width * height * 3:
        raise RuntimeError(f"Unusable host capture {path}.")
    return rgb, width, height


def find_frame(image, document):
    rgb, width, _ = image
    # The authored CSS color can round down one code value in a compositor capture.
    for marker in (bytes((220, 232, 240)), bytes((219, 231, 239))):
        rows = []
        for y, offset in enumerate(range(0, len(rgb), width * 3)):
            row = rgb[offset : offset + width * 3]
            left, right = row.find(marker), row.rfind(marker)
            while left >= 0 and left % 3:
                left = row.find(marker, left + 1)
            while right >= 0 and right % 3:
                right = row.rfind(marker, 0, right + 2)
            if left >= 0 and abs((right - left) // 3 + 1 - document[2]) <= 8:
                rows.append((left // 3, y))
        if len(rows) >= document[3] * 0.8:
            return min(x for x, _ in rows) - document[0], min(y for _, y in rows) - document[1]
    raise RuntimeError("The expected live renderer background does not cover its accessibility bounds.")


def sample(image, point):
    rgb, width, height = image
    x, y = point
    if not 0 <= x <= width - 12 or not 0 <= y <= height - 12:
        raise RuntimeError("A material sample is outside the captured desktop.")
    offsets = [(row * width + col) * 3 for row in range(y, y + 12) for col in range(x, x + 12)]
    return tuple(median(rgb[offset + channel] for offset in offsets) for channel in range(3))


def measure(directory, contrast_directory=None):
    def pair(path, label):
        result = json.loads((path / "result.json").read_text())
        if result["status"] != "captured":
            raise RuntimeError(f"The native fixture did not complete for {label}.")
        return result["geometry"], [read_capture(path / f"{label}-{key}.png") for key in UNDERLAY]

    geometry, translucent = pair(directory, "material-translucent")
    opaque_geometry, opaque = pair(directory, "material-opaque")
    origin = find_frame(translucent[0], geometry["document"])
    if opaque_geometry != geometry or any(
        find_frame(image, geometry["document"]) != origin for image in translucent + opaque
    ):
        raise RuntimeError("The owned browser moved or its document reflowed during the composition samples.")
    x, y = origin
    _, _, _, frame_height = geometry["frame"]
    doc_x, doc_y, doc_width, doc_height = geometry["document"]
    points = {
        "underlay": (x - 56, y + 250),
        "sidebar": (x + 32, y + frame_height - 155),
        "title": (x + 156, y + 12),
        "page": (x + doc_x + doc_width // 2, y + doc_y + doc_height // 2),
    }

    def values(images, *, alpha):
        colors = {name: [sample(image, point) for image in images] for name, point in points.items()}
        for observed, expected in zip(colors["underlay"], UNDERLAY.values(), strict=True):
            if max(abs(a - b) for a, b in zip(observed, expected, strict=True)) > 12:
                raise RuntimeError(f"The real desktop underlay did not paint its known color: {observed}.")
        for name in ("sidebar", "title", "page"):
            difference = [b - a for a, b in zip(*colors[name], strict=True)]
            if alpha and name in {"sidebar", "title"}:
                if not (difference[0] >= 10 and difference[1] <= -10 and difference[2] <= -10):
                    raise RuntimeError(f"The {name} did not transmit the known underlying color change: {difference}.")
            elif any(abs(channel) > 3 for channel in difference):
                raise RuntimeError(f"The opaque {name} changed with the unrelated underlay: {difference}.")
        return colors

    samples = {"translucent": values(translucent, alpha=True), "opaque": values(opaque, alpha=False)}
    if contrast_directory:
        high_geometry, high = pair(contrast_directory, "material-contrast")
        if high_geometry != geometry:
            raise RuntimeError("High contrast changed fixture geometry. Verify its sample positions independently.")
        samples["high_contrast"] = values(high, alpha=False)
    return {"status": "passed", "frame_origin": origin, "points": points, "samples": samples}


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--underlay":
        raise SystemExit(underlay_window(Path(sys.argv[2])))
    if len(sys.argv) in {3, 4} and sys.argv[1] == "--measure":
        print(json.dumps(measure(Path(sys.argv[2]), Path(sys.argv[3]) if len(sys.argv) == 4 else None), indent=2))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("output", type=Path)
    appearance = parser.add_mutually_exclusive_group()
    appearance.add_argument("--high-contrast", action="store_true")
    appearance.add_argument("--light", action="store_true")
    options = parser.parse_args()
    options.output.mkdir(parents=True, exist_ok=True)
    report = {
        "status": "unavailable",
        "executable": str(options.executable),
        "high_contrast": options.high_contrast,
        "light": options.light,
    }
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-space-material-") as directory,
            editor_pages() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            root = Path(directory)
            underlay_root = root / "underlay"
            underlay_root.mkdir()
            data = root / "profile"
            data.mkdir()
            origin = origin_for(server)
            spaces = seed_editor(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            driver.force_high_contrast = options.high_contrast
            if options.light:
                snapshot = driver.workspace_path()
                saved = json.loads(snapshot.read_text())
                active = next(space for space in saved["spaces"] if space["id"] == spaces["personal"]["id"])
                active["theme"]["appearance"] = "light"
                snapshot.write_text(json.dumps(saved))
            with underlay(underlay_root) as color:
                try:
                    report["checks"] = exercise(
                        driver,
                        atspi,
                        server,
                        color,
                        spaces["personal"]["id"],
                        report,
                        high_contrast=options.high_contrast,
                    )
                finally:
                    try:
                        driver.stop()
                    finally:
                        report["requests"] = server.requests
        report["status"] = "captured"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
