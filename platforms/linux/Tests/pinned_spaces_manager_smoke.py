"""Verify the Linux Library Spaces board in a disposable real browser."""

import json
import os
import sys
import tempfile
import time
from pathlib import Path

from pinned_smoke import browser_driver, check_session, fixture_id, origin_for, page_fixtures, seed_workspace
from workspace_e2e import nodes


def seed(data, origin, *, locked):
    spaces = seed_workspace(data, origin)
    path = data / "Default" / "Workspace.json"
    workspace = json.loads(path.read_text())
    personal = workspace["spaces"][0]
    folder = {"id": fixture_id(), "name": "Reference", "collapsed": False, "icon": "folder"}
    personal["folders"] = [folder]
    personal["pinsCollapsed"] = False
    for name, essential, folder_id in (
        ("Essential One", True, None),
        ("Essential Two", True, None),
        ("Essential Three", True, None),
        ("Essential Four", True, None),
        ("Essential Five", True, None),
        ("Essential Six", True, None),
        ("Folder Pin", False, folder["id"]),
        ("Loose Pin", False, None),
    ):
        tab = {
            "id": fixture_id(),
            "url": origin + "/allowed",
            "title": name,
            "pinnedTitle": name,
            "pinnedURL": origin + "/allowed",
            "pinned": True,
            "essential": essential,
        }
        if folder_id:
            tab["folderID"] = folder_id
        personal["tabs"].append(tab)
    if locked:
        workspace["version"] = 3
        private_profile, credential = fixture_id(), fixture_id()
        # Metadata-only unavailable vault: this test never authenticates or mounts it.
        vault = data / "Aven Vaults" / credential
        vault.mkdir(parents=True, mode=0o700)
        (vault / "journal.sqlite").touch(mode=0o600)
        workspace["profiles"].append({"id": private_profile, "name": "Private Profile"})
        workspace["spaces"].append(
            {
                "id": fixture_id(),
                "name": "Private Space",
                "symbol": "lock.fill",
                "profileID": private_profile,
                "tabs": [],
                "protection": {"method": "password", "credentialID": credential, "storageVersion": 2},
            }
        )
    path.write_text(json.dumps(workspace))
    return spaces


def main():
    executable, output = map(Path, sys.argv[1:3])
    output.mkdir(parents=True, exist_ok=True)
    locked = os.access("/dev/tpmrm0", os.R_OK | os.W_OK)
    report = {"checks": [], "status": "running", "skipped": []}
    if not locked:
        report["skipped"].append("Locked card: encrypted Spaces require a TPM device, unavailable on this VM")
    check_session(executable)
    atspi, driver_type = browser_driver()
    atspi.init()
    try:
        with (
            tempfile.TemporaryDirectory(prefix="aven-spaces-manager-") as folder,
            page_fixtures(False) as (server, _),
            (output / "browser.log").open("w") as log,
        ):
            data, origin = Path(folder), origin_for(server)
            spaces = seed(data, origin, locked=locked)
            driver = driver_type(executable, data, origin, log, server.requests)

            def saved():
                return json.loads(driver.workspace_path().read_text())

            def check(name):
                report["checks"].append(name)
                (output / "progress.json").write_text(json.dumps(report))
                print(name, flush=True)

            def bounds(name, role=None):
                r = driver.present(name, role).get_component_iface().get_extents(atspi.CoordType.WINDOW)
                return [r.x, r.y, r.width, r.height]

            def focus(name):
                # Native focus must reveal controls beyond either scroll viewport.
                board = driver.present("Manage Spaces")
                control = next(n for n in nodes(board) if n.get_name() == name and n.get_role_name() == "button")
                assert control.get_component_iface().grab_focus()
                return driver.present(name, "button")

            def edit(name, value):
                for _ in range(3):
                    driver.focus(name, "entry")
                    driver.input("edit", value)
                    if driver.text(name) == value:
                        return
                raise RuntimeError(f"Keyboard relay failed entering {value!r}")

            def open_manager():
                driver.click("New", "button")
                driver.click("Manage Spaces…", "menu item")
                driver.present("Essentials in Personal Draft")
                time.sleep(1)

            try:
                driver.launch()
                original = saved()["selectedSpaceID"]
                edit("Personal Draft field", "board retained")
                open_manager()
                assert not driver.find("New Space name", "entry")
                first, second = bounds("Essential One", "button"), bounds("Essential Two", "button")
                pin, child = bounds("Loose Pin", "button"), bounds("Folder Pin", "button")
                edit_button = bounds("Edit Personal Draft", "button")
                footer = bounds("Space options: Personal Draft", "button")
                card = bounds("Personal Draft Space")
                assert first[1] == second[1] and first[3] == second[3] == 52, (first, second)
                assert abs(first[2] - second[2]) <= 1 and second[0] > first[0], (first, second)
                fifth = bounds("Essential Five", "button")
                assert fifth[0] == first[0] and fifth[1] == first[1] + 60 and fifth[2:] == first[2:], fifth
                assert pin[3] == child[3] == 37 and child[1] > first[1], (pin, child)
                assert edit_button[1] < first[1] < footer[1] and footer[1] > card[1] + card[3] - 60
                report["geometry"] = dict(card=card, first=first, second=second, pin=pin, footer=footer)
                driver.capture("spaces-manager-board")
                check("board has profile headers, equal Essentials tiles, tab rows and anchored footer controls")

                driver.click("Reference", "button")
                driver.wait(lambda: not driver.find("Folder Pin", "button"), "folder content collapsed")
                assert saved()["selectedSpaceID"] == original
                driver.click("Reference", "button")
                driver.present("Folder Pin", "button")
                check("folder disclosure updates manager projection without changing the selected Space")

                if locked:
                    focus("Open to Unlock")
                    locked = bounds("Private Space Space")
                    unlock = bounds("Open to Unlock", "button")
                    assert locked[1] + locked[3] / 3 < unlock[1] < locked[1] + 2 * locked[3] / 3
                    assert not driver.find("Essentials in Private Space")
                    assert (
                        not driver.present("Edit Private Space", "button")
                        .get_state_set()
                        .contains(atspi.StateType.ENABLED)
                    )
                    driver.capture("spaces-manager-locked")
                    focus("Edit Personal Draft")
                    check("locked Space centers its unlock state and omits tab content and editing")

                for appearance in ("Light", "Dark"):
                    driver.click("Edit Personal Draft", "button")
                    driver.click("Theme", "button")
                    driver.click(appearance, "button")
                    driver.input("key", "Escape")
                    driver.wait(
                        lambda appearance=appearance: (
                            next(s for s in saved()["spaces"] if s["id"] == original).get("theme", {}).get("appearance")
                            == appearance.lower()
                        ),
                        "board appearance saved",
                    )
                    time.sleep(1)
                    driver.capture("spaces-manager-" + appearance.lower())
                check("manager remains usable and legible after live light and dark appearance changes")

                driver.click("Space options: Work Draft", "button")
                for title in ("Edit Space…", "Set Profile", "New Folder…", "Move Space Left", "Make Space Private…"):
                    driver.present(title, "menu item")
                driver.capture("spaces-manager-menu")
                driver.click("New Folder…", "menu item")
                edit("Name", "Board Folder")
                driver.click("Create", "button")
                driver.present("Board Folder", "button")
                assert saved()["selectedSpaceID"] == original
                check("card menu creates a folder in a background Space")

                driver.click("Edit Work Draft", "button")
                edit("Space name", "Work Board")
                driver.wait(lambda: any(s["name"] == "Work Board" for s in saved()["spaces"]), "Space renamed")
                driver.input("key", "Escape")
                driver.present("Edit Work Board", "button")
                assert saved()["selectedSpaceID"] == original
                check("card pencil edits a background Space without selecting it")

                driver.click("Move left: Work Board", "button")
                driver.wait(lambda: saved()["spaces"][0]["name"] == "Work Board", "column reordered")
                assert saved()["selectedSpaceID"] == original
                driver.focus("Space options: Work Board", "button")
                driver.shortcut("F10", "shift")
                driver.present("Edit Space…", "menu item")
                driver.input("key", "Escape")
                check("footer reorder preserves selection and supports keyboard context menus")

                focus("New Space")
                driver.click("New Space", "button")
                edit("Name", "Canceled Board")
                time.sleep(0.7)
                driver.click("Cancel", "button")
                assert not any(s["name"] == "Canceled Board" for s in saved()["spaces"])
                driver.click("New Space", "button")
                edit("Name", "Board Space")
                driver.present("Profile", "combo box")
                driver.click("Create", "button")
                driver.wait(lambda: any(s["name"] == "Board Space" for s in saved()["spaces"]), "Space created")
                created = next(s for s in saved()["spaces"] if s["name"] == "Board Space")
                assert created["profileID"] == spaces["personal"]["profileID"]
                focus("Edit Board Space")
                check("trailing plus cancels safely and creates a Space with the chosen profile")

                focus("Personal Draft")
                driver.click("Personal Draft", "button")
                driver.present("Personal Draft", "document web")
                assert driver.text("Personal Draft field") == "board retained"
                check("manager tab selection returns to the retained live page")
            except Exception:
                (output / "accessibility.txt").write_text(
                    "\n".join(f"{item.get_role_name()}: {item.get_name()}" for item in driver.showing_nodes())
                )
                driver.capture("spaces-manager-board")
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
