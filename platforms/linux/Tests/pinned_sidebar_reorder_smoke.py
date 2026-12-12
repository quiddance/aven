"""Exercise Aven's ordinary sidebar reorder with a physical Wayland pointer.

The input relay is test-only. Each fixture-owned `sidebar-drag` lease carries
the browser PID, frame-local bounds and source row, plus bounded local pointer
positions. Before press, the host maps those bounds to a fresh owned capture.
It checks the same foreground identity and geometry before each motion or
release, and acknowledges only after checking BTN_LEFT on one continuous
disposable input device. A read while held captures the real insertion cue or
its absence beside the named anchor, using the pre-press capture as a control.
The host archives the sequence and native button/capture receipts. A rejected
request, ownership loss or timeout ends the lease with an up event and no new
press. Abort only clears that lease. The relay adds Shift+F10 for the native row
menu and accepts the named fixture captures.

Behavior references are DESIGN.md, docs/FEATURE_PARITY.md's Drag and archive
scenario, and docs/UI_BEHAVIOR.md's Drag lifecycle and cues. The keyboard menu
labels follow Aven's ordinary-tab Move Up and Move Down actions.
"""

import argparse
import json
import os
import tempfile
from pathlib import Path

from pinned_smoke import PAGES, browser_driver, check_session, origin_for, seed_workspace
from pinned_space_editor_smoke import DRAFT, DRAFT_TEXT, PAGE, PROBE, editor_pages, pointer_witnesses

TITLES = tuple(title for title, _ in PAGES.values())
WORK, SHARED = TITLES[1:]
MOVE_UP = "Move Up"
MOVE_DOWN = "Move Down"
SAVE_ERROR = "Invalid workspace data or action."


def seed_reorder(data, origin):
    rows = seed_workspace(data, origin)
    workspace = data / "Default" / "Workspace.json"
    snapshot = json.loads(workspace.read_text(encoding="utf-8"))
    space = rows["personal"]
    space.update(folders=[], pinsCollapsed=False, splits=[], tabs=[row["tabs"][0] for row in rows.values()])
    snapshot.update(spaces=[space], sidebarPosition="left", sidebarVisible=True)
    workspace.write_text(json.dumps(snapshot), encoding="utf-8")
    return space


def workspace_witness(path):
    with path.open("rb") as stream:
        stat = os.fstat(stream.fileno())
        return stat.st_dev, stat.st_ino, stat.st_mtime_ns, stream.read()


def inside(frame, target):
    x, y, width, height = target
    frame_x, frame_y, frame_width, frame_height = frame
    return frame_x <= x < x + width <= frame_x + frame_width and frame_y <= y < y + height <= frame_y + frame_height


def row_point(rect, quarter):
    x, y, width, height = rect
    return x + width // 2, y + height * quarter // 4


def exercise(driver, atspi, server, seed, report):
    workspace = driver.workspace_path()
    checks = report.setdefault("checks", [])
    identities = {tab["title"]: (tab["id"], tab["url"]) for tab in seed["tabs"]}
    report["tab_ids"] = {title: identity[0] for title, identity in identities.items()}
    rendered_order = (WORK, SHARED, PAGE)
    moved_up = (WORK, PAGE, SHARED)

    def bounds(node):
        rect = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return rect.x, rect.y, rect.width, rect.height

    def saved_order():
        state = json.loads(workspace.read_text(encoding="utf-8"))
        space = state["spaces"][0]
        if (
            len(state["spaces"]) != 1
            or state["selectedSpaceID"] != seed["id"]
            or any(space.get(key) != seed[key] for key in ("id", "selectedTabID", "profileID"))
            or {tab["title"]: (tab["id"], tab["url"]) for tab in space["tabs"]} != identities
            or any(tab["pinned"] for tab in space["tabs"])
        ):
            raise RuntimeError("The reorder changed the Space, selected tab, profile, or ordinary tab identities.")
        return tuple(tab["title"] for tab in space["tabs"])

    def wait_order(order, *, saved=True):
        def visible_in_order():
            rows = [driver.find(title, "button") for title in order]
            if not all(rows):
                return False
            rectangles = [bounds(row) for row in rows]
            return (
                all(width > 0 and height > 0 for _, _, width, height in rectangles)
                and all(
                    upper[1] + upper[3] <= lower[1]
                    for upper, lower in zip(rectangles[:-1], rectangles[1:], strict=True)
                )
                and rows[order.index(PAGE)].get_state_set().contains(atspi.StateType.SELECTED)
            )

        if saved:
            driver.wait(lambda: saved_order() == order, f"Swift ordinary tab order {order!r}")
        driver.wait(visible_in_order, f"native ordinary row order and selection {order!r}")

    def retained(token):
        driver.present(PAGE, "document web")
        if (
            driver.text(DRAFT) != DRAFT_TEXT
            or server.loads["personal"] != [token]
            or server.loads["work"]
            or server.loads["shared"]
            or server.requests.count("/personal") != 1
            or pointer_witnesses(server, token)
        ):
            raise RuntimeError("Reordering replaced the live selected page, changed its draft, or clicked through.")

    def physical_drag(case, anchor, *, after=False, cancel=None, cue="present"):
        driver.wait_for_active_window()
        frame = bounds(driver.present("Aven", "frame"))
        source = bounds(driver.present(PAGE, "button"))
        target = bounds(driver.present(anchor, "button"))
        if not inside(frame, source) or not inside(frame, target) or source == target:
            raise RuntimeError("The drag source and anchor must be distinct rows within the owned frame.")
        start = row_point(source, 2)
        destination = row_point(target, 3 if after else 1)
        prefix = f"sidebar-reorder-{case}"
        baseline = workspace_witness(workspace)
        driver.capture(f"{prefix}-before")

        def relay(phase, **details):
            if phase != "abort":
                driver.wait_for_active_window()
                if bounds(driver.present("Aven", "frame")) != frame:
                    raise RuntimeError("The owned frame changed during the pending native drag.")
            driver.input(
                "sidebar-drag",
                {"case": case, "phase": phase, "pid": driver.pid, "frame": frame, "source": source, **details},
            )

        def held(stage, mode, point):
            current = driver.present(anchor, "button")
            anchor_bounds = bounds(current)
            if not inside(frame, anchor_bounds):
                raise RuntimeError("The native anchor left the owned frame while the drag was held.")
            relay(
                "read",
                capture=f"{prefix}-{stage}",
                point=point,
                cue=mode,
                anchor={"name": anchor, "bounds": anchor_bounds, "after": after},
            )
            if workspace_witness(workspace) != baseline:
                raise RuntimeError("The Workspace changed before native primary-button release.")

        try:
            relay("press", point=start, capture=f"{prefix}-before")
            relay("move", point=destination)
            held("held", cue, destination)
            if cancel == "outside":
                marker = bounds(driver.present(PROBE, "button"))
                document = bounds(driver.present(PAGE, "document web"))
                if not inside(document, marker) or not inside(frame, document):
                    raise RuntimeError("The invalid release probe was outside the selected page.")
                destination = row_point(marker, 2)
                relay("move", point=destination)
                held("outside", "absent", destination)
            elif cancel == "escape":
                driver.key("Escape")
                held("escaped", "absent", destination)
            relay("release", point=destination)
        except Exception:
            try:
                relay("abort")
            except Exception as error:
                report["drag_abort_error"] = str(error)
            raise
        driver.capture(f"{prefix}-after")

    def no_change(case, anchor, *, after=False, cancel=None, cue="present"):
        before = workspace_witness(workspace)
        physical_drag(case, anchor, after=after, cancel=cancel, cue=cue)
        wait_order(rendered_order)
        if workspace_witness(workspace) != before:
            raise RuntimeError(f"The {case} interaction rewrote the Workspace.")
        retained(token)

    def move_by_keyboard(command):
        def selected_item():
            for node in driver.showing_nodes():
                if node.get_role_name() == "menu item":
                    states = node.get_state_set()
                    if states.contains(atspi.StateType.FOCUSED) or states.contains(atspi.StateType.SELECTED):
                        return node.get_name()
            return None

        driver.focus(PAGE, "button")
        driver.shortcut("F10", "shift")
        driver.present(MOVE_UP, "menu item")
        driver.present(MOVE_DOWN, "menu item")
        options = [node for node in driver.showing_nodes() if node.get_role_name() == "menu item"]
        for _ in range(len(options) + 1):
            item = driver.present(command, "menu item")
            if not item.get_state_set().contains(atspi.StateType.SENSITIVE):
                raise RuntimeError(f"The valid ordinary row action {command!r} was disabled.")
            selection = selected_item()
            if selection == command:
                driver.input("key", "Return")
                return
            driver.input("key", "Down")
            driver.wait(
                lambda previous=selection: (current := selected_item()) and current != previous,
                "the next owned native menu item to be selected",
            )
        raise RuntimeError(f"The native menu did not select {command!r} from the keyboard.")

    def expect_focus():
        driver.wait(
            lambda: (row := driver.find(PAGE, "button")) and driver.field_focused(row),
            "keyboard reorder focus to return to the same ordinary row",
        )

    def close():
        roles = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(roles)
        driver.stop()

    driver.launch()
    driver.present(PAGE, "document web")
    (token,) = server.loads["personal"]
    driver.click("Set fixture draft", "button")
    driver.wait(lambda: driver.text(DRAFT) == DRAFT_TEXT, "the live selected-tab draft")
    wait_order(TITLES)
    retained(token)
    physical_drag("valid", SHARED, after=True)
    wait_order(rendered_order)
    retained(token)
    report["after_drop"] = saved_order()
    checks.append("held-cue-preceded-physical-drop-and-swift-commit")

    no_change("outside", WORK, cancel="outside")
    no_change("escape", WORK, cancel="escape")
    no_change("equivalent", SHARED, after=True, cue="either")
    checks.append("outside-release-escape-and-equivalent-drop-kept-order-and-disk")

    move_by_keyboard(MOVE_UP)
    wait_order(moved_up)
    expect_focus()
    move_by_keyboard(MOVE_DOWN)
    wait_order(rendered_order)
    expect_focus()
    retained(token)
    checks.append("keyboard-move-up-and-down-restored-row-focus")

    before = workspace_witness(workspace)
    backup = workspace.with_suffix(".fixture-backup")
    workspace.rename(backup)
    try:
        workspace.mkdir()
        move_by_keyboard(MOVE_UP)
        driver.present(SAVE_ERROR)
        if workspace_witness(backup) != before:
            raise RuntimeError("The denied reorder changed the original Workspace file.")
        expect_focus()
        wait_order(rendered_order, saved=False)
        retained(token)
    finally:
        if workspace.is_dir():
            workspace.rmdir()
        backup.rename(workspace)
    move_by_keyboard(MOVE_UP)
    wait_order(moved_up)
    expect_focus()
    driver.wait(lambda: not driver.find(SAVE_ERROR), "the reorder save error to clear after retry")
    retained(token)
    checks.append("rejected-write-kept-native-rows-and-live-page-for-retry")

    close()
    driver.launch()
    driver.present(PAGE, "document web")
    wait_order(moved_up)
    report["after_relaunch"] = saved_order()
    if (
        len(server.loads["personal"]) != 2
        or server.loads["personal"][0] != token
        or any(server.loads[key] for key in ("work", "shared"))
    ):
        raise RuntimeError("Relaunch lost the selected page or loaded a background tab.")
    close()
    checks.append("clean-relaunch-restored-the-moved-ordinary-order")


def self_test():
    with tempfile.TemporaryDirectory(prefix="aven-sidebar-reorder-seed-") as directory:
        data = Path(directory)
        origin = "http://127.0.0.1:8000"
        space = seed_reorder(data, origin)
        workspace = data / "Default" / "Workspace.json"
        snapshot = json.loads(workspace_witness(workspace)[-1])
        assert snapshot["spaces"] == [space] and snapshot["selectedSpaceID"] == space["id"]
        assert len({tab["id"] for tab in space["tabs"]}) == 3 and space["selectedTabID"] == space["tabs"][0]["id"]
        assert tuple(tab["title"] for tab in space["tabs"]) == TITLES
        assert [tab["url"] for tab in space["tabs"]] == [f"{origin}/{key}" for key in PAGES]
        assert not any(tab["pinned"] for tab in space["tabs"]) and not space["splits"]
    frame, row = (0, 0, 1240, 820), (8, 100, 302, 37)
    assert inside(frame, row) and not inside(frame, (-1, 100, 302, 37))
    assert row_point(row, 1)[1] < row_point(row, 2)[1] < row_point(row, 3)[1]
    print("Pinned ordinary reorder seed and local pointer bounds passed. Chromium was not launched.")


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
            tempfile.TemporaryDirectory(prefix="aven-sidebar-reorder-") as directory,
            editor_pages() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            origin = origin_for(server)
            seed = seed_reorder(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, seed, report)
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
