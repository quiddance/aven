"""Run Spaces and encrypted-profile lifecycle checks in a disposable Linux browser."""

import json
import os
import sys
import tempfile
from pathlib import Path

from pinned_smoke import (
    browser_driver,
    check_session,
    origin_for,
    page_fixtures,
    process_start,
    seed_workspace,
    wait_until,
)
from workspace_e2e import nodes


def main():
    executable = Path(sys.argv[1])
    output = Path(sys.argv[2])
    output.mkdir(parents=True, exist_ok=True)
    report = {"checks": []}
    check_session(executable)
    atspi, driver_type = browser_driver()
    atspi.init()
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    config.mkdir(parents=True, exist_ok=True)
    with (
        tempfile.TemporaryDirectory(prefix="aven-linux-spaces-", dir=config) as folder,
        page_fixtures(False) as (server, _),
        (output / "browser.log").open("w") as log,
    ):
        data = Path(folder)
        data.chmod(0o700)
        origin = origin_for(server)
        seed_workspace(data, origin)
        driver = driver_type(executable, data, origin, log, server.requests)

        def saved():
            return json.loads(driver.workspace_path().read_text())

        def edit(name, value):
            driver.focus(name, "password text" if "password" in name.lower() else "entry")
            driver.input("edit", value)

        def check(name):
            report["checks"].append(name)
            (output / "progress.json").write_text(json.dumps(report))
            print(name, flush=True)

        def manager():
            driver.click("Downloads", "button")
            driver.click("Spaces", "button")
            driver.present("Manage Spaces")

        try:
            driver.launch()
            manager()
            selected = saved()["selectedSpaceID"]
            driver.click("Edit Work Draft", "button")
            edit("Space name", "Work renamed")
            driver.wait(
                lambda: any(s["name"] == "Work renamed" for s in saved()["spaces"]),
                "inactive Space name saved",
            )
            assert saved()["selectedSpaceID"] == selected
            driver.key("Escape")
            check("drawer edits inactive Space without selecting it")
            driver.present("New Space name")
            edit("New Space name", "Ordinary fixture")
            driver.click("Create Space", "button")
            driver.wait(
                lambda: any(s["name"] == "Ordinary fixture" for s in saved()["spaces"]), "ordinary Space persisted"
            )
            check("drawer creates ordinary Space")
            driver.click("New Private Space…", "button")
            driver.present("New Private Space")
            edit("Space name", "Confidential fixture")
            edit("Password", "Fixture password 62cc")
            edit("Confirm password", "Fixture password 62cc")
            driver.click("Create Private Space", "button")
            recovery = Path.home() / "Aven recovery key.avenkey"
            assert not recovery.exists(), "Use a disposable recovery destination for this fixture"
            chooser = driver.wait(
                lambda: next(
                    (node for node in nodes(atspi.get_desktop(0)) if node.get_name() == "Save recovery key"), None
                ),
                "recovery save chooser",
            )
            save = next(
                node
                for node in nodes(chooser)
                if node.get_role_name() in ("push button", "button") and node.get_name() == "Save"
            )
            assert save.get_action_iface().do_action(0)
            driver.wait(
                lambda: (
                    any(s.get("protection") for s in saved()["spaces"])
                    or driver.find("Could not open the private Space. Check your password or use your recovery key.")
                ),
                "encrypted Space commit",
                timeout=30,
            )
            private = next(s for s in saved()["spaces"] if s.get("protection"))
            profile = private["profileID"]
            mount = data / ("Profile " + profile)
            assert os.path.ismount(mount)
            assert private["protection"]["storageVersion"] == 2
            assert recovery.stat().st_size == 90
            recovery.replace(output / "fixture-recovery.avenkey")
            assert "Confidential fixture" not in driver.workspace_path().read_text()
            check("private enrollment mounts storage and redacts public Workspace")
            driver.wait(lambda: not driver.find("Create Private Space", "button"), "private form dismisses")
            driver.present("Lock Space", "button")
            driver.focus("Lock Space", "button")
            driver.capture("workspace")
            driver.key("Space")
            driver.wait(lambda: not os.path.ismount(mount), "private profile actually unmounted", timeout=35)
            assert mount.stat().st_mode & 0o777 == 0
            check("lock destroys Chromium profile and seals mount")
            driver.click("Unlock…", "button")
            driver.present("Unlock Private Space")
            edit("Password", "Incorrect password 92cc")
            driver.click("Unlock", "button")
            driver.present("Could not open the private Space. Check your password or use your recovery key.")
            assert not os.path.ismount(mount)
            edit("Password", "Fixture password 62cc")
            driver.click("Unlock", "button")
            driver.wait(lambda: os.path.ismount(mount), "correct password mounts vault", timeout=20)
            driver.wait(lambda: not driver.find("Unlock", "button"), "unlock form dismissed", timeout=20)
            check("wrong password rejected; correct password restores Space")
            driver.click("Back to Browser", "button")
            driver.shortcut("t", "ctrl")
            driver.edit("Search or Enter URL", origin + "/personal")
            driver.submit_address()
            driver.wait(lambda: any(mount.rglob("Cookies")), "private Chromium cookie store")
            assert "Confidential fixture" not in driver.workspace_path().read_text()
            cache = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache"))
            assert not (cache / data.name / mount.name).exists()
            check("private browsing writes profile inside encrypted mount")
            driver.request_close()
            wait_until(lambda: process_start(driver.pid) != driver.browser_start, "normal browser exit", timeout=35)
            assert not os.path.ismount(mount)
            check("normal quit waits for encrypted storage sealing")
            report["status"] = "passed"
        except Exception as error:
            report["error"] = str(error)
            for f in data.rglob("chrome_debug.log"):
                print(
                    "DIAGNOSTICS", "\n".join(x for x in f.read_text().splitlines() if "Private Space" in x), flush=True
                )
            try:
                report["visible"] = [(n.get_role_name(), n.get_name()) for n in driver.showing_nodes()]
            except Exception:
                pass
            raise
        finally:
            try:
                driver.stop()
            finally:
                for p in data.glob("Profile *"):
                    if not os.path.ismount(p):
                        p.chmod(0o700)
                (output / "result.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
