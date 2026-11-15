"""Check that native sidebar position and visibility persist independently."""

import argparse
import json
import tempfile
from pathlib import Path

from pinned_smoke import PAGES, browser_driver, check_session, origin_for, seed_workspace
from pinned_space_editor_smoke import DRAFT, DRAFT_TEXT, PAGE, editor_pages


def seed_sidebar(data, origin):
    spaces = seed_workspace(data, origin)
    path = data / "Default" / "Workspace.json"
    snapshot = json.loads(path.read_text(encoding="utf-8"))
    for space in snapshot["spaces"]:
        space.update(folders=[], pinsCollapsed=False, splits=[])
    snapshot.update(sidebarPosition="right", sidebarVisible=False)
    path.write_text(json.dumps(snapshot), encoding="utf-8")
    return spaces


def exercise(driver, atspi, server, spaces, report):
    from workspace_e2e import nodes

    workspace = driver.workspace_path()
    checks = report.setdefault("checks", [])

    def saved():
        return json.loads(workspace.read_text(encoding="utf-8"))

    def bounds(node):
        rect = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return rect.x, rect.y, rect.width, rect.height

    def expect_sidebar(*, visible, right):
        label = "Hide Sidebar" if visible else "Show Sidebar"
        driver.present(label, "button")

        def positioned():
            sidebar = driver.find("Sidebar")
            if not visible:
                return sidebar is None
            if sidebar is None:
                return False
            x, _, width, height = bounds(sidebar)
            frame_width = bounds(driver.present("Aven", "frame"))[2]
            return width > 0 and height > 0 and x == (frame_width - width if right else 0)

        side = ("right" if right else "left") if visible else "hidden"
        driver.wait(positioned, f"the {side} native sidebar")
        state = saved()
        if state["sidebarVisible"] is not visible or state["sidebarPosition"] != ("right" if right else "left"):
            raise RuntimeError(
                f"The saved sidebar flags differ from the native presentation: {state.get('sidebarPosition')!r}."
            )

    def close():
        processes = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(processes)
        driver.stop()

    driver.launch()
    expect_sidebar(visible=False, right=True)
    driver.present(PAGE, "document web")
    driver.click("Set fixture draft", "button")
    driver.wait(lambda: driver.text(DRAFT) == DRAFT_TEXT, "the original live draft")
    (token,) = server.loads["personal"]
    before = saved()
    report["startup_flags"] = [before["sidebarVisible"], before["sidebarPosition"]]
    checks.append("preseeded-right-and-hidden-at-startup")

    # Moving the hidden sidebar must not show it. The native title control then
    # reveals the new side through the same persistence path as Ctrl+S.
    driver.shortcut("s", "ctrl", "shift")
    driver.wait(lambda: saved()["sidebarPosition"] == "left", "the hidden dock move to save")
    expect_sidebar(visible=False, right=False)
    driver.focus("Show Sidebar", "button")
    driver.key("Space")
    expect_sidebar(visible=True, right=False)
    driver.shortcut("s", "ctrl", "shift")
    expect_sidebar(visible=True, right=True)
    driver.capture("title-bar-right")
    driver.focus(DRAFT, "entry")
    driver.shortcut("s", "ctrl")
    expect_sidebar(visible=False, right=True)
    after = saved()
    if before != after:
        report["changed_workspace_keys"] = sorted(
            key for key in before.keys() | after.keys() if before.get(key) != after.get(key)
        )
        raise RuntimeError("The round trip changed data beyond sidebar presentation.")
    if driver.text(DRAFT) != DRAFT_TEXT or server.loads["personal"] != [token]:
        raise RuntimeError("Sidebar controls replaced the original page or draft.")
    driver.wait(
        lambda: any(
            node.get_state_set().contains(atspi.StateType.FOCUSED)
            for node in nodes(driver.present(PAGE, "document web"))
        ),
        "the live document to retain focus with the sidebar hidden",
    )
    checks.append("independent-title-and-keyboard-commits-preserve-draft")

    held = workspace.with_suffix(".fixture-backup")
    bytes_before = workspace.read_bytes()
    workspace.rename(held)
    try:
        workspace.mkdir()
        driver.shortcut("s", "ctrl")
        warning = driver.present("Invalid workspace data or action.")
        if driver.find("Sidebar") or held.read_bytes() != bytes_before:
            raise RuntimeError("A failed sidebar preference write changed live layout or saved data.")
        driver.capture("reopen-last-blocked")
        notice = warning
        while notice and notice.get_role_name() not in {"alert", "dialog", "frame"}:
            notice = notice.get_parent()
        acknowledge = next(
            (
                node
                for node in nodes(notice)
                if node.get_name() == "OK" and node.get_role_name() in {"button", "push button"}
            ),
            None,
        )
        if not acknowledge or not acknowledge.get_action_iface().do_action(0):
            raise RuntimeError("Could not dismiss the owned save failure warning.")
        driver.wait(lambda: not driver.find("Invalid workspace data or action."), "the save warning to dismiss")
    finally:
        if workspace.is_dir():
            workspace.rmdir()
        held.rename(workspace)
    expect_sidebar(visible=False, right=True)
    checks.append("denied-save-keeps-current-layout-and-exact-workspace")

    personal, work = (spaces[key]["id"] for key in ("personal", "work"))
    driver.select_space(2, work)
    driver.present(PAGES["work"][0], "document web")
    expect_sidebar(visible=False, right=True)
    driver.select_space(1, personal)
    driver.present(PAGE, "document web")
    if driver.text(DRAFT) != DRAFT_TEXT or server.loads["personal"] != [token]:
        raise RuntimeError("The Space switch replaced the original page or draft.")
    checks.append("preferences-are-shared-between-spaces")
    close()

    driver.launch()
    expect_sidebar(visible=False, right=True)
    driver.present(PAGE, "document web")
    if saved()["selectedSpaceID"] != personal or len(server.loads["personal"]) != 2:
        raise RuntimeError("Relaunch failed to restore the original selected Space and one new page.")
    driver.shortcut("s", "ctrl")
    expect_sidebar(visible=True, right=True)
    driver.capture("space-identity-footer")
    close()
    checks.extend(("relaunch-restores-hidden-right-and-show-recovers-dock", "all-owned-processes-exited"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("output", type=Path)
    options = parser.parse_args()
    options.output.mkdir(parents=True, exist_ok=True)
    report = {"status": "unavailable", "executable": str(options.executable)}
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-sidebar-preferences-") as directory,
            editor_pages() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            origin = origin_for(server)
            spaces = seed_sidebar(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, spaces, report)
            finally:
                try:
                    driver.stop()
                finally:
                    report.update(requests=server.requests, loads=server.loads)
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
