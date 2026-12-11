"""Exercise Linux Space menus and the grouped editor in a disposable browser."""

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
            tempfile.TemporaryDirectory(prefix="aven-space-menus-") as folder,
            page_fixtures(False) as (server, _),
            (output / "browser.log").open("w") as log,
        ):
            data, origin = Path(folder), origin_for(server)
            spaces = seed_workspace(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)

            def saved():
                return json.loads(driver.workspace_path().read_text())

            def check(name):
                report["checks"].append(name)
                (output / "progress.json").write_text(json.dumps(report))
                print(name, flush=True)

            def menu(label):
                driver.click("New", "button")
                driver.click(label, "menu item")

            def edit(name, value):
                for _ in range(3):
                    driver.focus(name, "entry")
                    driver.input("edit", value)
                    if driver.text(name) == value:
                        return
                raise RuntimeError(f"VM keyboard relay did not enter {value!r}")

            def confirm(label="Create"):
                driver.click(label, "button")

            def context(name):
                item = driver.present(name, "button")
                actions = item.get_action_iface()
                action = next(
                    i for i in range(actions.get_n_actions()) if actions.get_action_name(i) == "showContextMenu"
                )
                assert actions.do_action(action)
                driver.present("Edit Space…", "menu item")

            try:
                driver.launch()
                original = saved()["selectedSpaceID"]
                driver.click("New", "button")
                for title in (
                    "New Folder…",
                    "New Space…",
                    "New Profile…",
                    "New Private Space…",
                    "Manage Spaces…",
                    "Archived Tabs",
                ):
                    driver.present(title, "menu item")
                driver.input("key", "Escape")
                assert saved()["selectedSpaceID"] == original
                check("plus menu exposes creation and Library actions without changing selection")

                menu("New Space…")
                edit("Name", "Canceled Space")
                driver.click("Cancel", "button")
                assert not any(s["name"] == "Canceled Space" for s in saved()["spaces"])
                check("creation cancellation preserves workspace")

                menu("New Folder…")
                edit("Name", "Menu Folder")
                confirm()
                driver.wait(
                    lambda: any(f["name"] == "Menu Folder" for s in saved()["spaces"] for f in s.get("folders", [])),
                    "folder saved",
                )
                check("plus menu creates a folder in the current Space")

                driver.focus("Work Draft", "button")
                driver.shortcut("F10", "shift")
                driver.present("Edit Space…", "menu item")
                driver.click("Edit Space…", "menu item")
                edit("Space name", "Work Styled")
                driver.wait(
                    lambda: any(s["name"] == "Work Styled" for s in saved()["spaces"]), "background Space renamed"
                )
                assert saved()["selectedSpaceID"] == original
                icons = driver.present("Space icons")
                height = icons.get_component_iface().get_extents(atspi.CoordType.WINDOW).height
                assert 0 < height <= 200, height
                driver.capture("space-identity-left")
                driver.click("Theme", "button")
                driver.present("Space theme preview")
                driver.click("Dusk", "button")
                driver.click("Light", "button")
                time.sleep(1)  # Let the native section/theme animation settle before capture.
                driver.capture("space-gradient-draft-light")
                driver.click("Dark", "button")
                time.sleep(1)
                driver.capture("space-gradient-draft-dark")
                driver.input("key", "Escape")
                assert saved()["selectedSpaceID"] == original
                check("footer context menu edits a background Space with bounded icons and live theme preview")

                menu("New Space…")
                edit("Name", "Menu Space")
                driver.present("Profile", "combo box")
                confirm()
                driver.wait(lambda: any(s["name"] == "Menu Space" for s in saved()["spaces"]), "new Space saved")
                created = next(s for s in saved()["spaces"] if s["name"] == "Menu Space")
                driver.wait(lambda: saved()["selectedSpaceID"] == created["id"], "new Space selected")
                assert created["profileID"] == spaces["personal"]["profileID"]
                check("new Space uses the selected existing profile")

                driver.click("Space Settings", "button")
                driver.click("Delete Space…", "menu item")
                driver.present("Delete Space", "dialog")
                time.sleep(0.7)  # Honor Chromium dialog accidental-click protection.
                driver.click("Cancel", "button")
                driver.wait(lambda: not driver.find("Delete Space", "dialog"), "delete confirmation canceled")
                assert any(s["id"] == created["id"] for s in saved()["spaces"])
                driver.click("Space Settings", "button")
                driver.click("Delete Space…", "menu item")
                driver.present("Delete Space", "dialog")
                time.sleep(0.7)  # Honor Chromium dialog accidental-click protection.
                confirm("Delete Space")
                driver.wait(lambda: all(s["id"] != created["id"] for s in saved()["spaces"]), "Space deleted")
                driver.present("Pinned tabs in Shared Work", "button")
                driver.present("Shared Work", "document web")
                check("Space deletion confirms and opens the previously unloaded destination profile")

                before = len(saved()["profiles"])
                menu("New Profile…")
                edit("Name", "Menu Profile")
                confirm()
                driver.wait(lambda: len(saved()["profiles"]) == before + 1, "new profile saved")
                driver.wait(
                    lambda: any(
                        s["name"] == "Menu Profile" and s["id"] == saved()["selectedSpaceID"] for s in saved()["spaces"]
                    ),
                    "new profile Space selected",
                )
                check("new profile creates and opens its separate Space")
                context("Work Styled")
                driver.click("Set Profile", "menu item")
                driver.click("Personal", "check menu item")
                driver.wait(
                    lambda: (
                        next(s for s in saved()["spaces"] if s["name"] == "Work Styled")["profileID"]
                        == spaces["personal"]["profileID"]
                    ),
                    "existing profile assigned",
                )
                context("Work Styled")
                driver.click("Set Profile", "menu item")
                driver.click("New Profile…", "menu item")
                edit("Name", "Assigned Profile")
                confirm()
                driver.wait(lambda: len(saved()["profiles"]) == before + 2, "assigned profile created")
                assigned = next(p for p in saved()["profiles"] if p["name"] == "Assigned Profile")
                driver.wait(
                    lambda: (
                        next(s for s in saved()["spaces"] if s["name"] == "Work Styled")["profileID"] == assigned["id"]
                    ),
                    "new profile assigned",
                )
                check("Space context menu assigns existing and newly created profiles")
                context("Work Styled")
                driver.present("Set Profile", "menu item")
                driver.present("Move Space Left", "menu item")
                selected = saved()["selectedSpaceID"]
                driver.click("Move Space Left", "menu item")
                driver.wait(lambda: saved()["spaces"][0]["name"] == "Work Styled", "Space reordered")
                assert saved()["selectedSpaceID"] == selected
                check("accessible footer context action reorders a background Space without selecting it")
                context("Work Styled")
                driver.click("Export into Folder", "menu item")
                driver.click("Personal Draft", "menu item")
                driver.wait(
                    lambda: any(
                        f["name"] == "Work Styled"
                        for s in saved()["spaces"]
                        if s["id"] == spaces["personal"]["id"]
                        for f in s.get("folders", [])
                    ),
                    "Space exported as a folder",
                )
                driver.wait(
                    lambda: saved()["selectedSpaceID"] == spaces["personal"]["id"], "export destination selected"
                )
                driver.present("Pinned tabs in Personal Draft", "button")
                check("Space context menu exports and displays a different destination Space")
                menu("Archived Tabs")
                driver.present("Search Archived Tabs", "entry")
                driver.click("Back to Browser", "button")
                check("plus menu opens Archive and returns to browsing")
            except Exception:
                (output / "accessibility.txt").write_text(
                    "\n".join(f"{item.get_role_name()}: {item.get_name()}" for item in driver.showing_nodes())
                )
                driver.capture("space-editor")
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
