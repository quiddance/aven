"""Verify native pin and folder disclosure with a disposable pinned Chromium workspace."""

import argparse
import json
import tempfile
from pathlib import Path

from pinned_essentials_smoke import fixture_server
from pinned_essentials_smoke import seed_workspace as seed_essentials
from pinned_smoke import browser_driver, check_session, fixture_id, origin_for

HEADER = "Pinned tabs in Trail"
OPEN = "Folder Reading list"
SAVED = "Folder Saved links"
ROW_ORDER = ("Alder", HEADER, "Cedar", "Fern", OPEN, "Pine", SAVED, "New Tab", "Reading", "Left, pane 1 of 2")


def seed_workspace(data, origin):
    trail, *_other_spaces, tabs = seed_essentials(data, origin)
    for name in ("Cedar", "Fern", "Pine", "Sage", "Repair"):
        del tabs[name]["essential"]
    trail["folders"] = [
        {"id": fixture_id(), "name": "Reading list", "collapsed": False, "icon": "📁"},
        {"id": fixture_id(), "name": "Saved links", "collapsed": True, "icon": "★"},
    ]
    for name, index in (("Pine", 0), ("Repair", 0), ("Sage", 1)):
        tabs[name]["folderID"] = trail["folders"][index]["id"]
    path = data / "Default" / "Workspace.json"
    snapshot = json.loads(path.read_text(encoding="utf-8"))
    snapshot["spaces"][0] = trail
    path.write_text(json.dumps(snapshot), encoding="utf-8")
    return tabs["Pine"]["id"], tabs["Repair"]["id"]


def self_test():
    with tempfile.TemporaryDirectory(prefix="aven-pins-seed-") as directory:
        data = Path(directory)
        selected_later, unsupported = seed_workspace(data, "http://127.0.0.1:9876")
        trail = json.loads((data / "Default" / "Workspace.json").read_text(encoding="utf-8"))["spaces"][0]
        tabs = {tab["title"]: tab for tab in trail["tabs"]}
        assert trail["selectedTabID"] == tabs["Alder"]["id"]
        assert selected_later == tabs["Pine"]["id"]
        assert unsupported == tabs["Repair"]["id"]
        assert trail["splits"][0]["anchor"] == tabs["Left"]["id"]
        assert tabs["Left"]["essential"] and tabs["Alder"]["essential"]
        assert [
            tab["title"]
            for tab in trail["tabs"]
            if tab["pinned"] and not tab.get("essential") and not tab.get("folderID")
        ] == ["Cedar", "Fern"]
        assert [folder["collapsed"] for folder in trail["folders"]] == [False, True]
        assert tabs["Pine"]["folderID"] == trail["folders"][0]["id"]
        assert tabs["Sage"]["folderID"] == trail["folders"][1]["id"]
    print("Pinned pin and folder fixture seed passed.")


def exercise(driver, atspi, tab_ids, report, *, narrow, pointer):
    pine_id, repair_id = tab_ids
    checks = report["checks"] = []

    def candidates(name):
        return [
            node
            for node in driver.showing_nodes()
            if node.get_name() == name and node.get_role_name() in {"button", "push button"}
        ]

    def bounds(node):
        rect = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return [rect.x, rect.y, rect.width, rect.height]

    def disclosure(name, expanded):
        def matches():
            rows = candidates(name)
            if len(rows) == 1:
                state = rows[0].get_state_set()
                if state.contains(atspi.StateType.EXPANDABLE) and state.contains(atspi.StateType.EXPANDED) == expanded:
                    return rows[0]
            return None

        return driver.wait(matches, f"{name} to report expanded={expanded}")

    def toggle(name, *, expanded):
        row = disclosure(name, not expanded)
        if not row.get_component_iface().grab_focus():
            raise RuntimeError(f"Could not focus {name}")
        driver.wait(lambda: row.get_state_set().contains(atspi.StateType.FOCUSED), f"{name} initial focus")
        driver.key("Space")
        disclosure(name, expanded)
        driver.wait(lambda: row.get_state_set().contains(atspi.StateType.FOCUSED), f"{name} retained focus")

    def pointer_expand(name):
        driver.wait_for_active_window()
        row = disclosure(name, False)
        x, y, width, height = bounds(row)
        _, _, frame_width, frame_height = bounds(driver.present("Aven", "frame"))
        if min(width, height) <= 0 or not 0 <= x < x + width <= frame_width or not 0 <= y < y + height <= frame_height:
            raise RuntimeError(f"Cannot verify {name} bounds in the owned frame.")
        report["pointer_target"] = {"name": name, "window_bounds": [x, y, width, height], "browser_pid": driver.pid}
        # Wayland may report frame-relative bounds for SCREEN as well as WINDOW.
        driver.capture("pins-before-pointer")
        driver.wait_for_active_window()
        driver.input("observed-click", "folder")
        disclosure(name, True)

    def hidden(*names):
        driver.wait(lambda: all(not candidates(name) for name in names), f"{', '.join(names)} hidden")

    def saved_state():
        snapshot = json.loads(driver.workspace_path().read_text(encoding="utf-8"))
        space = next(space for space in snapshot["spaces"] if space["id"] == snapshot["selectedSpaceID"])
        return (
            space["selectedTabID"],
            space.get("pinsCollapsed", False),
            [folder["collapsed"] for folder in space["folders"]],
        )

    def close():
        processes = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(processes)
        driver.stop()

    driver.launch()
    driver.present("Alder", "document web")
    disclosure(HEADER, True)
    disclosure(OPEN, True)
    disclosure(SAVED, False)
    hidden("Sage")
    positions = {}
    for label in ROW_ORDER:
        rows = driver.wait(lambda label=label: candidates(label), f"the native {label} row")
        if len(rows) != 1:
            raise RuntimeError(f"{label} appeared {len(rows)} times in the sidebar.")
        positions[label] = bounds(rows[0])
    vertical = [position[1] for position in positions.values()]
    if (
        vertical != sorted(set(vertical))
        or any(width <= 0 or height <= 0 for _, _, width, height in positions.values())
        or positions["Pine"][0] - positions["Cedar"][0] != 16
    ):
        raise RuntimeError(f"Unexpected pin, folder, or tab geometry: {positions}")
    report["expanded_bounds"] = positions
    if driver.visited != ["/alder"]:
        raise RuntimeError(f"Startup loaded nonselected pin or folder pages: {driver.visited}")
    driver.capture("workspace")
    checks.append("visible-order-and-closed-folder")

    driver.click("Left, pane 1 of 2", "button")
    driver.split_documents("Left", "Right", stacked=False)
    if len(candidates("Left, pane 1 of 2")) != 1 or candidates("Left"):
        raise RuntimeError("A saved split pane was duplicated in the pin or Essential rows.")
    checks.append("existing-split-page-leases")

    requests = driver.visited.copy()
    driver.click("Repair", "button")
    driver.wait(lambda: saved_state()[0] == repair_id, "the unsupported folder tab selected as a blank page")
    driver.present("Search or Enter URL\N{HORIZONTAL ELLIPSIS}", "button")
    if driver.visited != requests:
        raise RuntimeError("Selecting an unsupported folder address issued a fixture request.")
    checks.append("unsupported-folder-tab-selectable")

    driver.click("Pine", "button")
    driver.present("Pine", "document web")
    driver.click("Set Pine draft", "button")
    driver.wait(lambda: driver.text("Pine draft") == "retained in Pine", "a live draft in the folder page")
    toggle(OPEN, expanded=False)
    hidden("Pine", "Repair", "Sage")
    if pointer:
        pointer_expand(SAVED)
        checks.append("physical-pointer-folder-disclosure")
    else:
        toggle(SAVED, expanded=True)
    driver.present("Sage", "button")
    toggle(HEADER, expanded=False)
    hidden("Cedar", "Fern", OPEN, SAVED, "Pine", "Sage")
    for label in ("Alder", "New Tab", "Reading", "Left, pane 1 of 2"):
        driver.present(label, "button")
    if driver.text("Pine draft") != "retained in Pine" or driver.visited.count("/pine") != 1:
        raise RuntimeError("Disclosure replaced, reloaded, or edited the selected folder document.")
    driver.wait(lambda: saved_state() == (pine_id, True, [True, False]), "independent saved disclosure and selection")
    driver.capture("profile-storage")
    checks.append("keyboard-focus-and-retained-hidden-page")

    dock_header = disclosure(HEADER, False)
    driver.shortcut("s", "ctrl", "shift")
    driver.wait(lambda: bounds(dock_header)[0] > positions[HEADER][0] + 100, "the native right sidebar")
    if narrow:
        driver.wait_for_active_window()
        driver.capture("pins-before-resize")
        driver.input("page-actions-resize", [])
        driver.wait(lambda: 560 <= bounds(driver.present("Aven", "frame"))[2] <= 590, "the native narrow window")
        footer = driver.present("Switch Space", "combo box")
        sidebar = driver.present("Sidebar")

        def in_viewport(node):
            _, y, width, height = bounds(node)
            return width > 0 and height > 0 and bounds(sidebar)[1] <= y < y + height <= bounds(footer)[1]

        def reveal(node):
            if not in_viewport(node) and not node.get_component_iface().scroll_to(atspi.ScrollType.ANYWHERE):
                raise RuntimeError(f"{node.get_name()} could not scroll into the sidebar viewport.")
            driver.wait(lambda: in_viewport(node), f"{node.get_name()} within the sidebar viewport")

        header = bounds(disclosure(HEADER, False))
        if header[3] != 28 or not in_viewport(dock_header):
            raise RuntimeError(f"Narrow disclosure was clipped by the fixed footer: {header}")
        toggle(HEADER, expanded=True)
        ordinary = driver.present("Reading", "button")
        reveal(ordinary)
        report["narrow_bounds"] = {"header": header, "ordinary": bounds(ordinary), "footer": bounds(footer)}
        driver.capture("title-bar-right")
        reveal(dock_header)
        toggle(HEADER, expanded=False)
    checks.append("right-dock" + ("-and-narrow" if narrow else ""))

    close()
    driver.launch()
    driver.present("Pine", "document web")
    disclosure(HEADER, False)
    hidden(OPEN, SAVED)
    if saved_state() != (pine_id, True, [True, False]) or driver.visited.count("/pine") != 2:
        raise RuntimeError("The browser did not restore the exact selected tab and disclosure on relaunch.")
    toggle(HEADER, expanded=True)
    disclosure(OPEN, False)
    disclosure(SAVED, True)
    hidden("Pine", "Repair")
    driver.present("Sage", "button")
    if driver.visited.count("/pine") != 2 or "/sage" in driver.visited:
        raise RuntimeError("Opening pins requested or reloaded a saved page.")
    driver.capture("space-appearance")
    close()
    checks.extend(("native-disclosure-relaunch", "clean-exit"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--native-resize", action="store_true")
    parser.add_argument("--native-pointer", action="store_true", help="Use the fixture host's observed pointer action.")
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
            tempfile.TemporaryDirectory(prefix="aven-pinned-pins-") as directory,
            fixture_server() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            tab_ids = seed_workspace(data, origin_for(server))
            driver = driver_type(executable, data, origin_for(server), log, server.requests)
            try:
                exercise(driver, atspi, tab_ids, report, narrow=options.native_resize, pointer=options.native_pointer)
            finally:
                driver.stop()
                report["requests"] = server.requests
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
