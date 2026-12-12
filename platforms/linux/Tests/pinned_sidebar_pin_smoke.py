"""Exercise live Linux sidebar Pin and Remove Pin through the native menu."""

import argparse
import json
import tempfile
import threading
from contextlib import contextmanager
from http.server import ThreadingHTTPServer
from pathlib import Path

from pinned_regular_tab_transfer_smoke import FIELD, TITLE, TransferFixture
from pinned_regular_window_smoke import PRIMARY, frame_scope, workspace_witness
from pinned_smoke import PAGES, browser_driver, check_session, fixture_id, origin_for, seed_workspace

PIN = "Pin"
UNPIN = "Remove Pin"
ROOT = "Saved root pin"
FOLDER = "Folder Reference"
HEADER = "Pinned tabs in " + TITLE
WORK = PAGES["work"][0]
SHARED = PAGES["shared"][0]
PIN_ERROR = "Could not pin the tab. Invalid workspace data or action."
DRAFT = "draft"
WORK_DRAFT = "work"


def seed(data, origin):
    spaces = seed_workspace(data, origin)
    path = data / "Default" / "Workspace.json"
    snapshot = json.loads(path.read_bytes())
    space = spaces["personal"]
    folder = {"id": fixture_id(), "name": "Reference", "collapsed": False, "icon": "📁"}
    root = {"id": fixture_id(), "url": origin + "/allowed", "title": ROOT, "pinned": True}
    root.update(pinnedURL=root["url"], pinnedTitle=ROOT)
    personal, work, shared = (dict(spaces[key]["tabs"][0]) for key in ("personal", "work", "shared"))
    shared.update(pinned=True, pinnedURL=shared["url"], pinnedTitle=SHARED, folderID=folder["id"])
    space.update(folders=[folder], pinsCollapsed=False, splits=[], tabs=[root, shared, personal, work])
    snapshot.update(spaces=[space], sidebarPosition="left", sidebarVisible=True)
    path.write_text(json.dumps(snapshot), encoding="utf-8")
    return path, space


@contextmanager
def refuse_workspace(path):
    backup = path.with_name("Workspace.before-pin.json")
    path.rename(backup)
    try:
        path.mkdir()
        try:
            yield
        finally:
            path.rmdir()
    finally:
        backup.rename(path)


def exercise(driver, atspi, server, path, space, report):
    checks = report["checks"] = []
    ids = {tab["title"]: tab["id"] for tab in space["tabs"]}
    report["tab_ids"] = ids

    def button(name):
        return driver.present(name, "button")

    def focused(name):
        driver.wait(lambda: driver.field_focused(button(name)), f"{name} row focus")

    def row_menu(name):
        driver.focus(name, "button")
        driver.shortcut("F10", "shift")

    def item(name):
        return driver.find(name, "menu item")

    def choose(command):
        def enabled():
            target = item(command)
            return target and target.get_state_set().contains(atspi.StateType.SENSITIVE)

        with frame_scope(driver, None):
            driver.wait(enabled, command)
            driver.click(command, "menu item")
            driver.wait(lambda: not item(command), "the native tab menu to close")

    def saved():
        snapshot = json.loads(path.read_bytes())
        current = snapshot["spaces"][0]
        if snapshot["selectedSpaceID"] != space["id"] or current["profileID"] != space["profileID"]:
            raise RuntimeError("The pin action changed the Space or its profile.")
        if {tab["title"]: tab["id"] for tab in current["tabs"]} != ids:
            raise RuntimeError("A saved tab identity changed during the pin action.")
        return current, {tab["title"]: tab for tab in current["tabs"]}

    def expect_rows(*sequence):
        def positions():
            tops = [button(name).get_component_iface().get_extents(atspi.CoordType.WINDOW).y for name in sequence]
            return tops == sorted(set(tops))

        driver.wait(positions, f"native row order {sequence!r}")

    def expect_placement(name, pinned, *, selected_row_visible=True):
        def placed():
            current, tabs = saved()
            tab = tabs[name]
            return (
                current["selectedTabID"] == ids[TITLE]
                and tab["pinned"] == pinned
                and not tab.get("folderID")
                and (tab.get("pinnedURL") == tab["url"] if pinned else not tab.get("pinnedURL"))
                and current["tabs"][-1]["id"] == ids[name]
            )

        driver.wait(placed, f"{name} placement and retained selection to save")
        if selected_row_visible:
            driver.wait(lambda: button(TITLE).get_state_set().contains(atspi.StateType.SELECTED), "native selection")

    def personal():
        driver.present(TITLE, "document web")
        driver.present("Document " + token)
        if driver.text(FIELD) != DRAFT:
            raise RuntimeError("The active page lost its original draft.")

    def select(name):
        driver.click(name, "button")
        driver.present(name, "document web")

    def close():
        processes = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(processes)
        driver.stop()

    driver.launch()
    driver.frame_scope = PRIMARY
    driver.present(TITLE, "document web")
    driver.present("History two")
    token = server.loads["personal"][0]
    expect_rows(ROOT, FOLDER, SHARED, "New Tab", TITLE, WORK)
    row_menu(ROOT)
    with frame_scope(driver, None):
        if item(PIN) or item(UNPIN):
            raise RuntimeError("An unpresented root pin opened a placement menu.")
    row_menu(WORK)
    with frame_scope(driver, None):
        driver.wait(lambda: item("Move Up"), "the existing reorder menu")
        if item(PIN) or item(UNPIN):
            raise RuntimeError("An unpresented tab offered a live pin action.")
        driver.input("key", "Escape")
        driver.wait(lambda: not item("Move Up"), "the cancelled menu to close")
    checks.append("unpresented-row-kept-reorder-without-pin-action")
    row_menu(WORK)
    choose("Move Up")
    expect_rows("New Tab", WORK, TITLE)
    if [tab["id"] for tab in saved()[0]["tabs"]][-2:] != [ids[WORK], ids[TITLE]]:
        raise RuntimeError("The existing keyboard move-up action did not save the new order.")
    row_menu(WORK)
    choose("Move Down")
    expect_rows("New Tab", TITLE, WORK)
    if [tab["id"] for tab in saved()[0]["tabs"]][-2:] != [ids[TITLE], ids[WORK]]:
        raise RuntimeError("The existing keyboard move-down action did not restore the order.")
    checks.append("existing-keyboard-reorder-still-commits-and-restores-the-order")

    driver.edit(FIELD, DRAFT)
    before = workspace_witness(path)
    requests = list(server.requests)
    row_menu(TITLE)
    with refuse_workspace(path):
        choose(PIN)
        driver.present(PIN_ERROR)
        driver.capture("sidebar-pin-save-refused")
    focused(TITLE)
    personal()
    expect_rows("New Tab", TITLE, WORK)
    if workspace_witness(path) != before or server.requests != requests:
        raise RuntimeError("The failed save changed the durable workspace or requested another page.")
    checks.append("refused-workspace-path-kept-exact-active-row-document-and-focus")

    row_menu(TITLE)
    choose(PIN)
    expect_placement(TITLE, True)
    expect_rows(ROOT, TITLE, FOLDER, SHARED, "New Tab", WORK)
    focused(TITLE)
    personal()
    driver.wait(lambda: not driver.find(PIN_ERROR), "the previous save message to clear")
    driver.present("Reset Pin " + TITLE, "button")
    driver.capture("sidebar-pin-active")
    driver.click("Back", "button")
    driver.present("History one")
    driver.click("Forward", "button")
    driver.present("History two")
    if server.requests != requests:
        raise RuntimeError("Pinning or using the original history requested another document.")
    checks.append("active-pin-kept-selection-live-document-and-history")

    row_menu(TITLE)
    choose(UNPIN)
    expect_placement(TITLE, False)
    expect_rows(ROOT, FOLDER, SHARED, "New Tab", WORK, TITLE)
    driver.present("Close " + TITLE, "button")
    focused(TITLE)
    personal()
    driver.capture("sidebar-pin-removed-active")
    checks.append("active-remove-pin-restored-ordinary-row-with-the-same-draft")

    driver.click(HEADER, "button")
    driver.wait(lambda: not driver.find(ROOT, "button"), "the root pins to collapse")
    row_menu(TITLE)
    choose(PIN)
    expect_placement(TITLE, True, selected_row_visible=False)
    focused(HEADER)
    personal()
    if not saved()[0]["pinsCollapsed"] or driver.find(TITLE, "button"):
        raise RuntimeError("Pin expanded a collapsed section or left a duplicate ordinary row.")
    driver.capture("sidebar-pin-collapsed-focus")
    driver.click(HEADER, "button")
    expect_rows(ROOT, TITLE, FOLDER, SHARED, "New Tab", WORK)
    row_menu(TITLE)
    choose(UNPIN)
    expect_placement(TITLE, False)
    expect_rows(ROOT, FOLDER, SHARED, "New Tab", WORK, TITLE)
    checks.append("collapsed-pin-section-stayed-collapsed-and-received-focus")

    select(WORK)
    driver.edit(WORK + " field", WORK_DRAFT)
    select(SHARED)
    select(TITLE)
    requests = list(server.requests)
    loads = {key: list(items) for key, items in server.loads.items()}
    row_menu(WORK)
    choose(PIN)
    expect_placement(WORK, True)
    expect_rows(ROOT, WORK, FOLDER, SHARED, "New Tab", TITLE)
    focused(WORK)
    personal()
    driver.capture("sidebar-pin-background")
    row_menu(WORK)
    choose(UNPIN)
    expect_placement(WORK, False)
    expect_rows(ROOT, FOLDER, SHARED, "New Tab", TITLE, WORK)
    focused(WORK)
    personal()
    select(WORK)
    if driver.text(WORK + " field") != WORK_DRAFT:
        raise RuntimeError("Pin and Remove Pin lost the background draft.")
    driver.edit(WORK + " field", "")
    select(TITLE)
    checks.append("background-root-pin-and-remove-preserved-both-documents-and-selection")

    row_menu(SHARED)
    choose(UNPIN)
    expect_placement(SHARED, False)
    expect_rows(ROOT, FOLDER, "New Tab", TITLE, WORK, SHARED)
    focused(SHARED)
    personal()
    if saved()[0]["folders"] != space["folders"]:
        raise RuntimeError("Removing a leaf pin changed the folder.")
    checks.append("presented-folder-leaf-became-an-ordinary-tab-without-changing-folder")

    row_menu(WORK)
    choose(PIN)
    expect_placement(WORK, True)
    expect_rows(ROOT, WORK, FOLDER, "New Tab", TITLE, SHARED)
    personal()
    if (
        server.requests != requests
        or server.loads != loads
        or any(event.startswith(("/event/check/", "/event/retired/")) for event in server.events)
    ):
        raise RuntimeError("Pin placement loaded a new page or triggered the old document's unload path.")
    driver.edit(FIELD, "")
    close()
    driver.launch()
    driver.frame_scope = PRIMARY
    driver.present(TITLE, "document web")
    expect_placement(WORK, True)
    expect_rows(ROOT, WORK, FOLDER, "New Tab", TITLE, SHARED)
    if server.loads["work"] != loads["work"] or server.loads["shared"] != loads["shared"]:
        raise RuntimeError("Relaunch loaded an untouched background row.")
    driver.capture("sidebar-pin-restored")
    close()
    checks.append("pin-and-remove-order-and-identities-restored-after-clean-relaunch")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("output", type=Path)
    options = parser.parse_args()
    options.output.mkdir(parents=True, exist_ok=True)
    report = {"status": "unavailable"}
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-sidebar-pin-") as root,
            ThreadingHTTPServer(("127.0.0.1", 0), TransferFixture) as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            server.requests, server.events = [], []
            server.loads = {key: [] for key in PAGES}
            threading.Thread(target=server.serve_forever, daemon=True).start()
            data = Path(root)
            origin = origin_for(server)
            path, space = seed(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, path, space, report)
            finally:
                driver.stop()
                server.shutdown()
                report.update(requests=server.requests, loads=server.loads, events=server.events)
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
