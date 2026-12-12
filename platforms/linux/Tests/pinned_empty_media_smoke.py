"""Check empty browsing and quiet Media states in a disposable Linux browser."""

import json
import sys
import tempfile
import time
from pathlib import Path

from pinned_smoke import browser_driver, check_session, origin_for, page_fixtures, seed_workspace


def main():
    executable, output = map(Path, sys.argv[1:3])
    output.mkdir(parents=True, exist_ok=True)
    report = {"checks": [], "status": "running"}
    check_session(executable)
    atspi, driver_type = browser_driver()
    atspi.init()
    try:
        with (
            tempfile.TemporaryDirectory(prefix="aven-empty-media-") as folder,
            page_fixtures(False) as (server, _),
            (output / "browser.log").open("w") as log,
        ):
            data, origin = Path(folder), origin_for(server)
            seed_workspace(data, origin)
            path = data / "Default" / "Workspace.json"
            workspace = json.loads(path.read_text())
            workspace["spaces"][0]["tabs"] = []
            workspace["spaces"][0].pop("selectedTabID")
            path.write_text(json.dumps(workspace))
            driver = driver_type(executable, data, origin, log, server.requests)

            def check(name):
                report["checks"].append(name)
                (output / "progress.json").write_text(json.dumps(report))
                print(name, flush=True)

            def bounds(name, role=None):
                r = driver.present(name, role).get_component_iface().get_extents(atspi.CoordType.WINDOW)
                return r.x, r.y, r.width, r.height

            def media_geometry():
                x, y, width, height = bounds("Search Media & Clipboard", "entry")
                library = bounds("Library")
                assert y - library[1] == 20, (y, library)
                for heading, action in (
                    ("Clipboard", "Clipboard History Options"),
                    ("Recent Files", "Refresh Media Folders"),
                ):
                    left = bounds(heading, "heading")
                    right = bounds(action, "button")
                    assert left[0] == x, (heading, left, x)
                    assert right[0] + right[2] == x + width, (action, right, x, width)
                    assert left[1] > y + height
                return x, width

            try:
                driver.launch()
                action = "Search or enter a URL (Ctrl+T)"
                for appearance in ("Dark", "Light"):
                    driver.click("Space Settings", "button")
                    driver.click("Edit Space…", "menu item")
                    driver.click("Theme", "button")
                    driver.click(appearance, "button")
                    driver.input("key", "Escape")
                    time.sleep(0.8)
                    heading = bounds("A little room to explore.", "heading")
                    button = bounds(action, "button")
                    assert heading[0] + heading[2] / 2 == button[0] + button[2] / 2
                    assert heading[1] + heading[3] < button[1]
                    driver.capture("browser-empty-" + appearance.lower())
                    driver.shortcut("m", "ctrl", "shift")
                    driver.present("Search Media & Clipboard", "entry")
                    time.sleep(0.8)
                    media_geometry()
                    driver.present("Copy text, images or files")
                    driver.capture("media-empty-" + appearance.lower())
                    driver.click("Back to Browser", "button")
                    driver.present(action, "button")
                    check(appearance + " empty view and aligned Media layout")

                driver.focus(action, "button")
                driver.input("key", "Return")
                driver.present("Search or Enter URL", "entry")
                driver.input("key", "Escape")
                driver.shortcut("t", "ctrl")
                driver.present("Search or Enter URL", "entry")
                driver.input("key", "Escape")
                check("empty action and Ctrl+T open the focused command bar; Escape returns")

                driver.shortcut("m", "ctrl", "shift")
                driver.edit("Search Media & Clipboard", "no-such-media-aven-fixture")
                for name in ("No clipboard matches", "No matching files"):
                    box = bounds(name)
                    x, width = media_geometry()
                    assert (box[0], box[2], box[3]) == (x, width, 72), box
                driver.capture("media-no-matches")
                check("empty search results use aligned placeholder boxes")
                driver.edit("Search Media & Clipboard", "")
                driver.click("Clipboard History Options", "button")
                driver.click("Pause Clipboard History", "menu item")
                driver.present("Clipboard history is paused.")
                driver.click("Clipboard History Options", "button")
                driver.click("Resume Clipboard History", "menu item")
                driver.wait(lambda: not driver.find("Clipboard history is paused."), "clipboard resumed")
                check("clipboard pause and resume keep their explicit state")
                driver.click("Back to Browser", "button")

                driver.select_space(2, workspace["spaces"][1]["id"])
                driver.present("Work Draft", "document web")
                assert not driver.find("A little room to explore.", "heading")
                driver.edit("Work Draft field", "media retained draft")
                loads = len(server.loads["work"])
                driver.click("Downloads", "button")
                driver.present("Search Downloads", "entry")
                driver.click("Media", "button")
                driver.present("Search Media & Clipboard", "entry")
                time.sleep(0.8)
                driver.click("Back to Browser", "button")
                assert driver.text("Work Draft field") == "media retained draft"
                assert len(server.loads["work"]) == loads
                driver.edit("Work Draft field", "")
                check("Media returns to the same live page and draft; empty view stays hidden")
            except Exception:
                (output / "accessibility.txt").write_text(
                    "\n".join(f"{item.get_role_name()}: {item.get_name()}" for item in driver.showing_nodes())
                )
                driver.capture("media-no-matches")
                raise
            finally:
                driver.stop()
        report["status"] = "passed"
    except Exception as error:
        report.update(status="failed", error=str(error))
        raise
    finally:
        (output / "result.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
