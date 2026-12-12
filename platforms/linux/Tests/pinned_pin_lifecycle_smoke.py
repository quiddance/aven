"""Verify native pin reset, removal, and relaunch in a disposable pinned browser."""

import argparse
import json
import tempfile
from pathlib import Path

from pinned_pin_disclosure_smoke import seed_workspace as seed_disclosure
from pinned_smoke import PAGES, browser_driver, check_session, origin_for, page_fixtures

PIN = "Pine"
DRAFT = "keep this live pin draft"
RESET = "Reset Pin Work Draft"
CLOSE_PIN = "Close Pinned Tab Pine"


def seed_workspace(data, origin, ordinary_origin):
    pin_id, _ = seed_disclosure(data, origin)
    path = data / "Default" / "Workspace.json"
    snapshot = json.loads(path.read_text(encoding="utf-8"))
    space = snapshot["spaces"][0]
    pin = next(tab for tab in space["tabs"] if tab["id"] == pin_id)
    ordinary = next(tab for tab in space["tabs"] if tab["title"] == "Reading")
    pin.update(url=f"{origin}/shared", pinnedURL=f"{origin}/shared")
    ordinary.update(url=f"{ordinary_origin}/personal", title=PAGES["personal"][0])
    space["selectedTabID"] = ordinary["id"]
    path.write_text(json.dumps(snapshot), encoding="utf-8")
    return space, pin, ordinary


def self_test():
    with tempfile.TemporaryDirectory(prefix="aven-pin-lifecycle-seed-") as directory:
        data = Path(directory)
        pinned_origin = "http://127.0.0.1:9876"
        ordinary_origin = "http://127.0.0.1:9877"
        space, pin, ordinary = seed_workspace(data, pinned_origin, ordinary_origin)
        snapshot = json.loads((data / "Default" / "Workspace.json").read_text(encoding="utf-8"))
        assert snapshot["selectedSpaceID"] == space["id"]
        assert snapshot["spaces"][0] == space and space["selectedTabID"] == ordinary["id"]
        assert pin["title"] == pin["pinnedTitle"] == PIN
        assert pin["url"] == pin["pinnedURL"] == f"{pinned_origin}/shared"
        assert pin["pinned"] and pin["folderID"] == space["folders"][0]["id"]
        assert not space["folders"][0]["collapsed"]
        assert not ordinary["pinned"] and ordinary["url"] == f"{ordinary_origin}/personal"
        assert not snapshot.get("archivedTabs")
    print("Pinned pin lifecycle fixture seed passed. Chromium was not launched.")


def exercise(driver, server, seed, report):
    space_seed, pin, ordinary = seed
    workspace = driver.workspace_path()
    checks = report["checks"] = []
    ordinary_title = PAGES["personal"][0]
    pin_page_title = PAGES["shared"][0]
    active_pin_title = PAGES["work"][0]
    active_pin_field = f"{active_pin_title} field"

    def saved():
        return json.loads(workspace.read_text(encoding="utf-8"))

    def current_space(snapshot):
        return next(space for space in snapshot["spaces"] if space["id"] == space_seed["id"])

    def saved_pin():
        return next((tab for tab in current_space(saved())["tabs"] if tab["id"] == pin["id"]), None)

    def close_window():
        processes = driver.process_roles()
        report.setdefault("processes", []).append(processes)
        driver.request_close()
        driver.wait_for_clean_exit(processes)
        driver.stop()

    driver.launch()
    driver.present(ordinary_title, "document web")
    driver.present(CLOSE_PIN, "button")
    driver.present("Close Pinned Tab Cedar", "button")
    if server.loads["shared"] or server.loads["work"]:
        raise RuntimeError("Restoring the ordinary tab requested an unloaded pin.")

    # Selecting an unsupported address still presents that exact placeholder.
    driver.present("Close Pinned Tab Repair", "button")
    driver.click("Repair", "button")
    driver.present("Reset Pin Repair", "button")
    driver.click(ordinary_title, "button")
    driver.present(ordinary_title, "document web")
    driver.present("Reset Pin Repair", "button")
    if server.loads["shared"] or server.loads["work"]:
        raise RuntimeError("Presenting a blank pin requested an unrelated saved address.")
    checks.append("presented-blank-pin-remains-resettable-while-hidden")

    driver.click(PIN, "button")
    driver.present(pin_page_title, "document web")
    driver.shortcut("l", "ctrl")
    driver.edit("Search or Enter URL", f"{driver.origin}/work")
    driver.submit_address()
    driver.present(active_pin_title, "document web")
    driver.edit(active_pin_field, DRAFT)
    driver.wait(lambda: saved_pin()["url"] == f"{driver.origin}/work", "the pin's current address to save")
    original = {key: list(loads) for key, loads in server.loads.items()}
    if any(len(loads) != 1 for loads in original.values()):
        raise RuntimeError(f"Expected one load for each fixture route before reset: {original!r}")
    token = original["work"][0]
    check = f"/event/check/work/{token}/"
    retired = f"/event/retired/work/{token}/"
    driver.click(ordinary_title, "button")
    driver.present(ordinary_title, "document web")
    before = workspace.read_bytes()

    driver.focus(RESET, "button")
    driver.key("Space")
    driver.wait(lambda: check in server.events, "the exact hidden pin's unload check")
    report["prompt_labels"] = [
        driver.prompt("Cancel", capture="unload-background", keyboard=True, page_origin=driver.origin)
    ]
    driver.wait_for_active_window()
    driver.present(ordinary_title, "document web")
    if workspace.read_bytes() != before or retired in server.events or server.loads != original:
        raise RuntimeError("Cancel changed the Workspace, retired the hidden pin, or reloaded a page.")
    driver.click(active_pin_title, "button")
    driver.present(active_pin_title, "document web")
    driver.wait(lambda: driver.text(active_pin_field) == DRAFT, "the cancelled pin's same live draft")
    if server.loads != original or retired in server.events:
        raise RuntimeError("Selecting the pin after Cancel lost its original document token.")
    checks.append("hidden-pin-veto-kept-original-draft-and-workspace")

    driver.click(ordinary_title, "button")
    driver.present(ordinary_title, "document web")
    count = server.events.count(check)
    driver.click(RESET, "button")
    driver.wait(lambda: server.events.count(check) > count, "the same hidden pin's unload retry")
    report["prompt_labels"].append(
        driver.prompt("Leave", capture="unload-retry-1", keyboard=True, page_origin=driver.origin)
    )
    driver.wait(lambda: retired in server.events, "the original edited document to retire")
    driver.wait_for_active_window()
    driver.present(CLOSE_PIN, "button")
    driver.present(ordinary_title, "document web")
    pin_after_reset = saved_pin()
    if (
        pin_after_reset is None
        or any(pin_after_reset[key] != pin[key] for key in ("id", "url", "title", "folderID", "pinned", "pinnedURL"))
        or current_space(saved())["selectedTabID"] != ordinary["id"]
        or saved().get("archivedTabs")
        or server.loads != original
    ):
        raise RuntimeError("Approving Reset Pin changed its saved placement or loaded its saved address.")
    checks.append("approved-reset-retired-original-page-and-left-saved-pin")

    before = workspace.read_bytes()
    backup = workspace.with_suffix(".fixture-backup")
    workspace.rename(backup)
    try:
        workspace.mkdir()
        driver.click(CLOSE_PIN, "button")
        driver.present("Invalid workspace data or action.")
        driver.capture("reopen-last-blocked")
        if backup.read_bytes() != before or server.loads != original:
            raise RuntimeError("The denied archive changed the saved Workspace or loaded a page.")
        driver.click("OK")
        driver.wait_for_active_window()
        driver.present(CLOSE_PIN, "button")
    finally:
        if workspace.is_dir():
            workspace.rmdir()
        backup.rename(workspace)
    checks.append("denied-archive-kept-unloaded-pin-for-retry")

    driver.focus(CLOSE_PIN, "button")
    driver.key("Space")
    driver.wait(lambda: saved_pin() is None, "the unloaded pin to leave the saved Workspace")
    driver.wait(lambda: not driver.find(CLOSE_PIN, "button"), "the native pinned row to disappear")
    driver.present(ordinary_title, "document web")
    archive = saved().get("archivedTabs", [])
    if len(archive) != 1:
        raise RuntimeError(f"Expected one archive record, found {len(archive)}.")
    record = archive[0]
    normalized = record["tab"]
    if (
        record["spaceID"] != space_seed["id"]
        or record["profileID"] != space_seed["profileID"]
        or any(normalized[key] != pin[key] for key in ("id", "url", "title"))
        or any(normalized.get(key) for key in ("pinned", "pinnedURL", "pinnedTitle", "folderID", "essential"))
        or server.loads != original
        or current_space(saved())["selectedTabID"] != ordinary["id"]
    ):
        raise RuntimeError("Closing the unloaded pin archived the wrong destination or changed the active page.")
    report["archived_pin"] = record
    checks.append("unloaded-pin-archived-once-at-saved-address-without-loading")

    close_window()
    driver.launch()
    driver.present(ordinary_title, "document web")
    if (
        saved_pin() is not None
        or saved().get("archivedTabs") != archive
        or server.loads["shared"] != original["shared"]
        or server.loads["work"] != original["work"]
        or len(server.loads["personal"]) != 2
    ):
        raise RuntimeError("A clean relaunch did not preserve the archived pin and the selected ordinary page.")
    checks.append("clean-relaunch-preserved-the-archive")

    driver.click("New Tab", "button")
    driver.edit("Search or Enter URL", PIN)

    def archive_result():
        return next(
            (
                node
                for node in driver.showing_nodes()
                if node.get_role_name() == "button"
                and (name := node.get_name())
                and name.startswith(f"{PIN} · ")
                and name.endswith(" · Closed Tab")
            ),
            None,
        )

    result = driver.wait(archive_result, "the archived pin's ranked Closed Tab result")
    driver.capture("archive-list")
    action = result.get_action_iface()
    if not action or not action.do_action(0):
        raise RuntimeError("Could not open the archived saved address from the ranked result.")
    driver.present(pin_page_title, "document web")
    resumed = current_space(saved())
    tab = next(tab for tab in resumed["tabs"] if tab["id"] == resumed["selectedTabID"])
    if (
        len(server.loads["shared"]) != 2
        or server.loads["work"] != original["work"]
        or tab["id"] == pin["id"]
        or tab["url"] != pin["pinnedURL"]
        or tab["pinned"]
        or tab.get("folderID")
    ):
        raise RuntimeError("Opening the Closed Tab result did not create an ordinary page at the saved destination.")
    driver.capture("archive-return")
    close_window()
    checks.extend(("closed-tab-result-opened-saved-address", "clean-exit"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    options = parser.parse_args()
    if options.self_test:
        self_test()
        return
    if not options.executable or not options.output:
        parser.error("executable and output are required for guest mode")

    options.output.mkdir(parents=True, exist_ok=True)
    report = {"status": "unavailable", "executable": str(options.executable)}
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-pin-lifecycle-") as directory,
            page_fixtures(True) as fixtures,
            (options.output / "browser.log").open("xb") as log,
        ):
            server, ordinary_origin = fixtures
            data = Path(directory)
            origin = origin_for(server)
            seed = seed_workspace(data, origin, ordinary_origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, server, seed, report)
            finally:
                try:
                    driver.stop()
                finally:
                    report.update(requests=server.requests, loads=server.loads, events=server.events)
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
