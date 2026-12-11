"""Native split creation, grouping, resizing and page retention in an owned VM fixture."""

import importlib.util
import json
import sys
import tempfile
import time
from pathlib import Path

from pinned_regular_window_smoke import PRIMARY
from pinned_sidebar_reorder_smoke import WORK, seed_reorder
from pinned_smoke import browser_driver, check_session, origin_for
from pinned_space_editor_smoke import DRAFT, PAGE, PROBE, editor_pages


def main():
    executable, output, pointer_module, token_path, origin_path = map(Path, sys.argv[1:6])
    output.mkdir(parents=True, exist_ok=True)
    spec = importlib.util.spec_from_file_location("pointer", pointer_module)
    pointer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pointer)
    token = token_path.read_text().strip()
    report = {"checks": [], "status": "running"}
    check_session(executable)
    atspi, driver_type = browser_driver()
    atspi.init()
    try:
        with (
            tempfile.TemporaryDirectory(prefix="aven-sidebar-reorder-") as folder,
            editor_pages() as server,
            (output / "browser.log").open("w") as log,
        ):
            data, origin = Path(folder), origin_for(server)
            seed_reorder(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)

            def saved():
                return json.loads(driver.workspace_path().read_text())["spaces"][0]

            def group():
                return saved()["splits"][0]

            def check(name):
                report["checks"].append(name)
                print(name, flush=True)

            def bounds(node):
                r = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
                return [r.x, r.y, r.width, r.height]

            def handles():
                return [n for n in driver.showing_nodes() if n.get_name().startswith("Resize panes ")]

            def count(number):
                driver.wait(lambda: len(handles()) == number, f"{number} resize handles")

            def menu(label):
                node = driver.present(PAGE, "document web")
                x, y, w, h = bounds(node)
                location = [offset[0] + x + w // 2, offset[1] + y + 30]
                request = {"case": "outside", "pid": driver.pid, "frame": frame, "point": location}
                pointer.native_request(token, {**request, "phase": "abort"})
                pointer.native_request(token, {**request, "phase": "arm"})
                time.sleep(0.2)
                driver.click("Rearrange Split Tile")
                driver.click(label)
                pointer.native_request(token, {**request, "phase": "abort"})
                time.sleep(0.3)

            def add(path):
                driver.click("New")
                driver.click("Add Split…", "menu item")
                driver.edit("Search or Enter URL", origin + path)
                driver.submit_address()
                time.sleep(0.4)

            def drag(node, delta, *, cancel=False, edge=False):
                rectangle = bounds(node)
                horizontal = node.get_name().endswith("horizontally")
                # Deliberately grab away from the visible center indicator.
                x, y, w, h = rectangle
                point = [offset[0] + x + w // 2, offset[1] + y + h // 2]
                if edge:
                    point[1 if horizontal else 0] = offset[1 if horizontal else 0] + (y if horizontal else x) + 20
                end = list(point)
                end[0 if horizontal else 1] += delta
                request = {"case": "outside", "pid": driver.pid, "frame": frame}

                def native(phase, location=point):
                    return pointer.native_request(token, {**request, "phase": phase, "point": location})

                try:
                    native("arm")
                    driver.wait_for_active_window()
                    before_drag = driver.workspace_path().read_bytes()
                    before_pages = [bounds(driver.present(title, "document web")) for title in (PAGE, WORK)]
                    native("press")
                    for step in range(1, 9):
                        native("move", [round(a + (b - a) * step / 8) for a, b in zip(point, end, strict=True)])
                        time.sleep(0.04)
                    if len(group()["tabIDs"]) == 2:
                        driver.wait(
                            lambda: (
                                [bounds(driver.present(title, "document web")) for title in (PAGE, WORK)]
                                != before_pages
                            ),
                            "live split geometry before release",
                        )
                        assert driver.workspace_path().read_bytes() == before_drag, "held resize wrote the workspace"
                    if cancel:
                        driver.key("Escape")
                        end = [end[0] + 12, end[1] + 12]
                        native("move", end)
                    native("release", end)
                    time.sleep(0.3)
                finally:
                    native("abort")

            try:
                driver.launch()
                driver.frame_scope = PRIMARY
                driver.present(PAGE, "document web")
                driver.edit(DRAFT, "retained split draft")
                frame = bounds(driver.present(PRIMARY, "frame"))
                capture = pointer.native_request(token, {"phase": "capture", "pid": driver.pid})
                driver.input(
                    "tab-drag-origin",
                    {
                        "frame": frame,
                        "document": bounds(driver.present(PAGE, "document web")),
                        "probe": bounds(driver.present(PROBE, "button")),
                        "capture": capture["path"],
                    },
                )
                offset = json.loads(origin_path.read_text())
                add("/work")
                count(1)
                assert len(group()["tabIDs"]) == 2
                before = group()
                drag(handles()[0], 90, cancel=True, edge=True)
                assert group() == before
                drag(handles()[0], 90, edge=True)
                assert group()["sizing"]["primary"] > 0.5
                drag(handles()[0], -90)
                assert "sizing" not in group()
                driver.focus("Resize panes horizontally")
                driver.key("Right")
                first_step = group()["sizing"]["primary"]
                driver.key("Right")
                assert group()["sizing"]["primary"] > first_step
                driver.key("Left")
                driver.key("Left")
                assert "sizing" not in group()
                check(
                    "two panes resize anywhere in the gap; Escape cancels, arrows retain focus and midpoint restores defaults"
                )
                menu("Stacked")
                count(1)
                assert handles()[0].get_name().endswith("vertically")
                drag(handles()[0], 60)
                assert group()["sizing"]["primary"] > 0.5
                add("/shared")
                count(2)
                assert len(group()["tabIDs"]) == 3
                for layout in ("Wide Tile on Bottom", "Tall Tile on Left", "Wide Tile on Top", "Tall Tile on Right"):
                    menu(layout)
                    count(2)
                    assert {n.get_name() for n in handles()} == {"Resize panes horizontally", "Resize panes vertically"}
                    drag(handles()[0], 30)
                check("three-pane rotations expose both the pair and group gaps")
                add("/allowed")
                count(4)
                assert len(group()["tabIDs"]) == 4
                balanced = sorted(handles(), key=lambda n: (bounds(n)[1], bounds(n)[0]))
                top = next(n for n in balanced if n.get_name().endswith("horizontally"))
                drag(top, 70, edge=True)
                count(3)
                assert group()["sizing"]["gridAxis"] == "rows"
                full = next(n for n in handles() if n.get_name().endswith("vertically"))
                drag(full, 45)
                assert group()["sizing"]["primary"] > 0.5
                drag(next(n for n in handles() if n.get_name().endswith("vertically")), -45)
                top = min((n for n in handles() if n.get_name().endswith("horizontally")), key=lambda n: bounds(n)[1])
                drag(top, -70)
                count(4)
                assert "sizing" not in group()
                left = min((n for n in handles() if n.get_name().endswith("vertically")), key=lambda n: bounds(n)[0])
                drag(left, 45)
                count(3)
                assert group()["sizing"]["gridAxis"] == "columns"
                check("four-pane row and column grouping and return to four independent handles")
                driver.click("New")
                disabled = driver.present("Add Split…", "menu item")
                assert not disabled.get_state_set().contains(atspi.StateType.ENABLED)
                # The owned native menu holds activation while its parent frame does not.
                driver.input("key", "Escape")
                driver.wait_for_active_window()
                assert driver.text(DRAFT) == "retained split draft"
                assert len(server.loads["personal"]) == 1
                check("four-pane limit and original live page/draft retained across all layouts and drags")
                report["saved"] = saved()
                driver.capture("split-grid")
                driver.stop()
                driver.launch()
                count(3)
                assert group()["sizing"] == report["saved"]["splits"][0]["sizing"]
                check("split proportions survive a browser restart")
                report["status"] = "passed"
            finally:
                try:
                    (output / "result.json").write_text(json.dumps(report, indent=2))
                finally:
                    driver.stop()
    finally:
        atspi.exit()


if __name__ == "__main__":
    main()
