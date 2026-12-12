"""Exercise Mac-style Linux split drop previews and pane controls with native input."""

import importlib.util
import json
import sys
import tempfile
import time
import uuid
from pathlib import Path

from pinned_regular_window_smoke import PRIMARY
from pinned_sidebar_reorder_smoke import SHARED, WORK, seed_reorder
from pinned_smoke import browser_driver, check_session, origin_for
from pinned_space_editor_smoke import DRAFT, PAGE, PROBE, EditorPages, editor_pages


class SplitPages(EditorPages):
    def do_GET(self):
        if self.path == "/drag-navigation":
            self.respond("""<!doctype html><title>Held drag source</title>
<script>
const poll = setInterval(async () => {
  if (await (await fetch('/drag-navigation-go')).text() === 'go') {
    clearInterval(poll);
    location.replace('/drag-navigated');
  }
}, 50);
</script>Held drag source""")
        elif self.path == "/drag-navigation-go":
            self.respond("go" if getattr(self.server, "navigate_drag", False) else "wait")
        elif self.path == "/drag-navigated":
            self.respond("<!doctype html><title>Navigated drag source</title>Navigation completed")
        else:
            super().do_GET()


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
            server.RequestHandlerClass = SplitPages
            data, origin = Path(folder), origin_for(server)
            seed = seed_reorder(data, origin)
            path = data / "Default/Workspace.json"
            snapshot = json.loads(path.read_text())
            snapshot["spaces"][0]["tabs"].append(
                {"id": str(uuid.uuid4()).upper(), "title": "Allowed", "url": origin + "/allowed", "pinned": False}
            )
            path.write_text(json.dumps(snapshot))
            driver = driver_type(executable, data, origin, log, server.requests)
            offset = [0, 0]
            frame = []

            def bounds(node):
                r = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
                return [r.x, r.y, r.width, r.height]

            def space():
                return json.loads(driver.workspace_path().read_text())["spaces"][0]

            def group():
                return space()["splits"][0]

            def check(name):
                report["checks"].append(name)
                print(name, flush=True)

            def point(node, x=0.5, y=0.5):
                left, top, width, height = bounds(node)
                return [left + round(width * x), top + round(height * y)]

            def native(phase, location):
                if phase == "arm":
                    pointer.native_request(token, {"case": "outside", "pid": driver.pid, "phase": "abort"})
                return pointer.native_request(
                    token,
                    {
                        "case": "outside",
                        "pid": driver.pid,
                        "frame": frame,
                        "phase": phase,
                        "point": [a + b for a, b in zip(offset, location, strict=True)],
                    },
                )

            def hover(location):
                native("arm", location)
                time.sleep(0.2)

            def capture_view(name):
                capture = pointer.native_request(token, {"phase": "capture", "pid": driver.pid})
                driver.input("tab-drag-capture", {"name": name, "capture": capture["path"]})

            def pane_control(title, name):
                x, y, width, height = bounds(driver.present(title, "document web"))
                return next(
                    (
                        node
                        for node in driver.showing_nodes()
                        if node.get_role_name() == "button"
                        and node.get_name() == name
                        and x <= point(node)[0] < x + width
                        and y <= point(node)[1] < y + height
                    ),
                    None,
                )

            def controls(title):
                # Saved membership precedes the animated native/AX geometry update.
                time.sleep(0.3)
                hover(point(driver.present(title, "document web"), 0.5, 0.08))
                return driver.wait(lambda: pane_control(title, "Rearrange Split Tile"), title + " hover grip")

            def click_control(title, name):
                controls(title)
                button = driver.wait(lambda: pane_control(title, name), title + " " + name)
                location = point(button)
                try:
                    native("arm", location)
                    native("press", location)
                    native("release", location)
                finally:
                    native("abort", location)

            def drag(start, end, *, cancel=False, capture=None):
                before = space()
                try:
                    native("arm", start)
                    driver.wait_for_active_window()
                    time.sleep(0.2)
                    native("press", start)
                    for step in range(1, 13):
                        current = [round(a + (b - a) * step / 12) for a, b in zip(start, end, strict=True)]
                        native("move", current)
                        time.sleep(0.025)
                    time.sleep(0.25)
                    assert space() == before, "preview changed saved state"
                    if capture:
                        capture_view(capture)
                    if cancel:
                        driver.input("key", "Escape")
                    native("release", end)
                    time.sleep(0.35)
                finally:
                    native("abort", end)
                if cancel:
                    assert space() == before, "cancel changed saved state"

            try:
                driver.launch()
                driver.frame_scope = PRIMARY
                driver.click("Allowed", "button")
                driver.present("Allowed Profile Address", "document web")
                for title in (WORK, SHARED, PAGE):
                    driver.click(title, "button")
                    driver.present(title, "document web")
                driver.edit(DRAFT, "split drop retained draft")
                frame = bounds(driver.present(PRIMARY, "frame"))
                document = bounds(driver.present(PAGE, "document web"))
                capture = pointer.native_request(token, {"phase": "capture", "pid": driver.pid})
                driver.input(
                    "tab-drag-origin",
                    {
                        "frame": frame,
                        "document": document,
                        "probe": bounds(driver.present(PROBE, "button")),
                        "capture": capture["path"],
                    },
                )
                offset = json.loads(origin_path.read_text())

                def row(title):
                    return driver.wait(
                        lambda: next(
                            (
                                node
                                for node in driver.showing_nodes()
                                if node.get_role_name() == "button"
                                and (node.get_name() == title or node.get_name().startswith(title + ", pane "))
                            ),
                            None,
                        ),
                        title + " sidebar row",
                    )

                edge = point(row(PAGE), 0.5, 0.02)
                drag(point(row(WORK)), edge)
                assert not space()["splits"]
                order = [tab["title"] for tab in space()["tabs"]]
                assert order.index(WORK) < order.index(PAGE)
                check("row-edge drops reorder instead of creating a split")

                start, end = point(row(WORK)), point(row(PAGE), 0.75)
                drag(start, end, cancel=True, capture="split-row-preview")
                assert not space()["splits"]
                drag(start, end)
                driver.wait(lambda: len(space()["splits"]) == 1, "row split commit")
                assert len(group()["tabIDs"]) == 2 and group()["layout"] == "sideBySide"
                check("tab-row center drop previews a segmented row, cancels cleanly and joins the exact two pages")

                pane_ids = group()["tabIDs"]
                pane_titles = {tab["id"]: tab["title"] for tab in space()["tabs"]}
                for index, tab_id in enumerate(pane_ids):
                    title = pane_titles[tab_id]
                    driver.click(row(title).get_name(), "button")
                    driver.wait(lambda tab_id=tab_id: space()["selectedTabID"] == tab_id, "focused split segment")
                    hover([frame[2] // 2, 15])
                    driver.wait(
                        lambda title=title: not driver.find("Close " + row(title).get_name(), "button"),
                        "split close hidden outside row",
                    )
                    capture_view("split-row-focused-" + str(index))
                selected = space()["selectedTabID"]
                hover(point(row(PAGE)))
                for tab_id in pane_ids:
                    title = pane_titles[tab_id]
                    close = driver.present("Close " + row(title).get_name(), "button")
                    assert bounds(close)[2:] == [21, 21], bounds(close)
                    assert bounds(row(title))[3] == 29, bounds(row(title))
                assert space()["selectedTabID"] == selected, "row hover selected a pane"
                capture_view("split-row-hover")
                driver.click(SHARED, "button")
                hover([frame[2] // 2, 15])
                capture_view("split-row-inactive")
                driver.click(row(pane_titles[selected]).get_name(), "button")
                check("split row focus, shared hover reveal and reserved close bounds retain selection")
                grip = controls(PAGE)
                assert space()["selectedTabID"] == selected, "hover selected another pane"
                assert driver.find("Unsplit Tile", "button") and driver.find("Close Tile", "button")
                capture_view("split-hover-controls")
                driver.click("Rearrange Split Tile", "button")
                current_layout = driver.present("Side by Side")
                assert current_layout.get_state_set().contains(atspi.StateType.CHECKED)
                assert not driver.find("Three Columns"), "incompatible layout offered"
                driver.input("key", "Escape")
                assert space()["selectedTabID"] == selected, "layout menu selected another pane"
                driver.click("Rearrange Split Tile", "button")
                driver.click("Stacked")
                driver.wait(lambda: group()["layout"] == "stacked", "layout menu applies")
                assert space()["selectedTabID"] == selected
                controls(PAGE)
                driver.click("Rearrange Split Tile", "button")
                driver.click("Side by Side")
                driver.wait(lambda: group()["layout"] == "sideBySide", "layout menu restores")
                assert space()["selectedTabID"] == selected
                hover([frame[2] // 2, 15])
                driver.wait(lambda: not driver.find("Rearrange Split Tile", "button"), "hover controls hidden")
                check("three hover controls appear only over the pane without changing selection")

                board_x, board_y, board_w, board_h = document
                top = [board_x + board_w // 2, board_y + board_h // 6]
                grip = controls(PAGE)
                drag(point(grip), top, cancel=True, capture="split-pane-preview")
                assert group()["layout"] == "sideBySide"
                grip = controls(PAGE)
                drag(point(grip), top)
                driver.wait(lambda: group()["layout"] == "stacked", "grip rearrange")
                check(
                    "pane grip previews live content and a vacant slot; Escape restores, dropping composes stacked panes"
                )

                right = [board_x + board_w * 5 // 6, board_y + board_h // 2]
                drag(point(row(SHARED)), right, cancel=True, capture="split-content-preview")
                assert len(group()["tabIDs"]) == 2
                drag(point(row(SHARED)), right)
                driver.wait(lambda: len(group()["tabIDs"]) == 3, "third content drop")
                assert group()["layout"] == "trailingColumn"
                check("standalone content drop composes the Mac three-pane layout without writing during preview")

                click_control(PAGE, "Rearrange Split Tile")
                driver.click("Three Columns")
                driver.wait(lambda: group()["layout"] == "columns", "three-column setup")
                bottom = [board_x + board_w // 2, board_y + board_h * 5 // 6]
                drag(point(controls(SHARED)), bottom, cancel=True, capture="three-column-cancel")
                assert group()["layout"] == "columns"
                report["three_column_drag"] = {"start": point(controls(SHARED)), "end": bottom, "before": group()}
                drag(report["three_column_drag"]["start"], bottom, capture="three-column-held")
                report["three_column_drag"]["after"] = group()
                capture_view("three-column-released")
                driver.wait(lambda: group()["layout"] == "bottomRow", "three columns to two top and one bottom")
                time.sleep(0.4)
                assert group()["layout"] == "bottomRow", "release reverted the previewed split layout"
                check("three-column pane drop retains two top panes and one wide bottom pane after release")

                allowed = next(tab for tab in space()["tabs"] if tab["url"].endswith("/allowed"))
                drag(point(row(allowed["title"])), [board_x + board_w * 5 // 6, board_y + board_h * 5 // 6])
                driver.wait(lambda: len(group()["tabIDs"]) == 4, "fourth content drop")
                assert group()["layout"] == "grid"
                assert driver.text(DRAFT) == "split drop retained draft"
                assert all(len(server.loads[key]) == 1 for key in ("personal", "work", "shared"))
                capture_view("split-drop-grid")
                check("four-pane composition retains original page loads, draft and tab identities")

                grip = controls(SHARED)
                drag(point(grip), [100, frame[3] - 110])
                driver.wait(lambda: len(group()["tabIDs"]) == 3, "pane moved back to sidebar")
                drag(point(row(SHARED)), point(row(PAGE), 0.75))
                driver.wait(lambda: len(group()["tabIDs"]) == 4, "row joins existing split")
                assert driver.text(DRAFT) == "split drop retained draft"
                check("pane grip detaches into the sidebar; a row drop joins an existing split without reloading")

                before_ids = {tab["id"] for tab in space()["tabs"]}
                identities = {tab["title"]: tab["id"] for tab in space()["tabs"]}
                click_control(SHARED, "Unsplit Tile")
                driver.wait(lambda: len(group()["tabIDs"]) == 3, "unsplit hover control")
                assert {tab["id"] for tab in space()["tabs"]} == before_ids
                assert identities[SHARED] not in group()["tabIDs"]
                click_control(WORK, "Close Tile")
                driver.wait(lambda: len(group()["tabIDs"]) == 2, "close hover control")
                assert {tab["id"] for tab in space()["tabs"]} == before_ids - {identities[WORK]}
                driver.wait(lambda: driver.text(DRAFT) == "split drop retained draft", "live draft after pane close")
                assert all(len(server.loads[key]) == 1 for key in ("personal", "work", "shared"))
                check("Unsplit keeps the tab; Close removes only its own pane through the regular close path")
                remaining_ids = {tab["id"] for tab in space()["tabs"]}
                hover(point(row(PAGE)))
                close_name = "Close " + row(allowed["title"]).get_name()
                close = driver.present(close_name, "button")
                location = point(close)
                hover(location)
                capture_view("split-row-close-hover")
                try:
                    native("press", location)
                    native("release", location)
                finally:
                    native("abort", location)
                driver.wait(lambda: not space()["splits"], "last split pair dissolves after sidebar close")
                assert {tab["id"] for tab in space()["tabs"]} == remaining_ids - {allowed["id"]}
                driver.wait(lambda: driver.text(DRAFT) == "split drop retained draft", "draft after sidebar close")
                check("hovered sidebar close removes only its exact pane and retains the other live page")
                driver.shortcut("l", "ctrl")
                driver.edit("Search or Enter URL", origin + "/drag-navigation")
                driver.key("Return")
                driver.present("Held drag source", "document web")
                before_ids = {tab["id"] for tab in space()["tabs"]}
                start, end = point(row("Held drag source")), point(row(SHARED), 0.75)
                try:
                    native("arm", start)
                    native("press", start)
                    for step in range(1, 13):
                        native("move", [round(a + (b - a) * step / 12) for a, b in zip(start, end, strict=True)])
                        time.sleep(0.025)
                    server.navigate_drag = True
                    driver.present("Navigated drag source", "document web")
                    native("release", end)
                    time.sleep(0.35)
                    driver.wait_for_active_window()
                    assert not space()["splits"]
                    assert {tab["id"] for tab in space()["tabs"]} == before_ids
                    check("navigation during a held tab drag cancels release without a crash or split commit")
                finally:
                    native("abort", end)
                report["status"] = "passed"
                report["seed_ids"] = [tab["id"] for tab in seed["tabs"]]
            except Exception as error:
                report.update(status="failed", error=str(error))
                raise
            finally:
                try:
                    (output / "result.json").write_text(json.dumps(report, indent=2))
                finally:
                    driver.stop()
    finally:
        atspi.exit()


if __name__ == "__main__":
    main()
