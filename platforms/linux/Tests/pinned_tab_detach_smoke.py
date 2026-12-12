"""Physical Wayland drags using a bounded, fixture-owned native pointer relay.

The external relay resolves the owned frame from the page/probe screenshot;
the supplied pointer module provides native_request(token, request), with a
single-device press/move/release lease and timeout cleanup. Its capture phase
returns the path of a fresh compositor screenshot for the owned fixture PID.
It must reject
non-fixture processes and screen coordinates outside the verified display.
"""

import importlib.util
import json
import sys
import tempfile
import time
from pathlib import Path

from pinned_regular_window_smoke import CHILD, PRIMARY
from pinned_sidebar_reorder_smoke import seed_reorder
from pinned_smoke import browser_driver, check_session, origin_for
from pinned_space_editor_smoke import DRAFT, PAGE, PROBE, editor_pages


def main():
    executable, output, pointer_module, token_path, origin_path = map(Path, sys.argv[1:6])
    output.mkdir(parents=True, exist_ok=True)
    spec = importlib.util.spec_from_file_location("pointer", pointer_module)
    pointer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pointer)
    token = token_path.read_text().strip()
    report = {"checks": [], "pointer": [], "status": "running"}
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

            def capture(name):
                image = pointer.native_request(token, {"phase": "capture", "pid": driver.pid})
                driver.input("tab-drag-capture", {"name": name, "capture": image["path"]})

            def check(name):
                report["checks"].append(name)
                print(name, flush=True)

            def bounds(name, role):
                r = driver.present(name, role).get_component_iface().get_extents(atspi.CoordType.WINDOW)
                return [r.x, r.y, r.width, r.height]

            def saved():
                workspace = json.loads(driver.workspace_path().read_text())
                for space in workspace["spaces"]:
                    for tab in space["tabs"]:
                        tab.pop("lastVisitedAt", None)
                return workspace

            def drag(title, *, cancel=False, page_drop=False, reenter=False, frame_name=PRIMARY, destination=None):
                driver.wait_for_active_window()
                frame = bounds(frame_name, "frame")
                row = bounds(title, "button")
                document = bounds(PAGE, "document web")
                origin_capture = pointer.native_request(token, {"phase": "capture", "pid": driver.pid})
                driver.input(
                    "tab-drag-origin",
                    {
                        "frame": frame,
                        "document": document,
                        "probe": bounds(PROBE, "button"),
                        "capture": origin_capture["path"],
                    },
                )
                offset = json.loads(origin_path.read_text())
                start = [offset[0] + row[0] + row[2] // 2, offset[1] + row[1] + row[3] // 2]
                across = [offset[0] + document[0] + 180, start[1] + 120]
                outside = [offset[0] + frame[2] + 36, across[1]]
                if destination is not None:
                    x, y, width, height = destination
                    candidates = [
                        (x + 12, y + height // 2),
                        (x + width // 2, y + height - 12),
                        (x + width - 12, y + height // 2),
                        (x + width // 2, y + 12),
                    ]
                    destination = next(
                        (
                            list(point)
                            for point in candidates
                            if not (
                                offset[0] <= point[0] < offset[0] + frame[2]
                                and offset[1] <= point[1] < offset[1] + frame[3]
                            )
                        ),
                        None,
                    )
                    if destination is None:
                        raise RuntimeError("The destination fixture has no exposed drop region")
                request = {"case": "outside", "pid": driver.pid, "frame": frame}

                def native(phase, point=start):
                    receipt = pointer.native_request(token, {**request, "phase": phase, "point": point})
                    report["pointer"].append(receipt)
                    return receipt

                try:
                    native("arm")
                    driver.wait_for_active_window()
                    native("press")
                    for step in range(1, 11):
                        point = [round(a + (b - a) * step / 10) for a, b in zip(start, across, strict=True)]
                        native("move", point)
                        time.sleep(0.04)
                    time.sleep(0.3)
                    driver.capture("tab-drag-page")
                    if not page_drop:
                        native("move", outside)
                        driver.capture("tab-drag-outside")
                    if reenter:
                        native("move", across)
                        time.sleep(0.2)
                        native("move", outside)
                        time.sleep(0.2)
                    if cancel:
                        driver.input("key", "Escape")
                        driver.capture("tab-drag-cancel")
                    if destination is not None:
                        native("move", destination)
                        time.sleep(0.4)
                    native("release", destination or (across if page_drop else outside))
                finally:
                    native("abort")
                return offset

            try:
                driver.launch()
                driver.frame_scope = PRIMARY
                driver.present(PAGE, "document web")
                driver.click("Work Draft", "button")
                driver.present("Work Draft", "document web")
                driver.edit("Work Draft field", "background retained")
                driver.click(PAGE, "button")
                driver.edit(DRAFT, "active retained")
                initial = saved()
                drag("Work Draft", cancel=True)
                driver.frame_scope = None
                assert not driver.find(CHILD, "frame")
                driver.frame_scope = PRIMARY
                if saved() != initial:
                    print(json.dumps({"initial": initial, "after": saved()}), flush=True)
                assert saved() == initial
                check("Escape after leaving the window cancels without changing the workspace")
                drag(PAGE, page_drop=True)
                assert saved() == initial
                assert driver.text(DRAFT) == "active retained"
                check("release over the page does not navigate or reorder tabs")

                original_frame = bounds(PRIMARY, "frame")
                loads = {key: list(value) for key, value in server.loads.items()}
                original = drag(PAGE, reenter=True)
                driver.frame_scope = None
                driver.present(CHILD, "frame")
                driver.frame_scope = CHILD
                driver.present(PAGE, "document web")
                assert driver.text(DRAFT) == "active retained"
                assert dict(server.loads) == loads
                assert not driver.find("Switch Space", "combo box")
                assert not driver.find("Drag tabs here for Essentials", None)
                assert not driver.find("Work Draft", "button")
                capture("tab-drag-child")
                check("detached window has only its live tab, no Spaces, pins or Essentials")
                driver.frame_scope = PRIMARY
                assert not driver.find(PAGE, "document web")
                for node in driver.showing_nodes():
                    if node.get_name() != PAGE or node.get_role_name() != "button":
                        continue
                    ancestry = []
                    while node:
                        ancestry.append(node.get_name())
                        node = node.get_parent()
                    # The Space selector shares this fixture tab's name.
                    assert "Spaces" in ancestry
                driver.frame_scope = CHILD
                drag(PAGE, frame_name=CHILD, destination=[*original, *original_frame[2:]])
                driver.frame_scope = None
                driver.wait(lambda: not driver.find(CHILD, "frame"), "empty detached source closed")
                driver.frame_scope = PRIMARY
                driver.present(PAGE, "document web")
                assert driver.text(DRAFT) == "active retained"
                assert dict(server.loads) == loads
                assert not any("/event/check/" in event for event in server.events)
                check("native interwindow drop retains the document and closes its empty source")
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
