"""Check the pinned Ubuntu Views Essentials grid against an isolated Swift workspace."""

import argparse
import json
import tempfile
import threading
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.request import urlopen

from pinned_smoke import browser_driver, check_session, fixture_id, origin_for

ESSENTIALS = ("Alder", "Cedar", "Fern", "Pine", "Sage", "Repair")
LEGACY_ESSENTIALS = tuple(f"Legacy {index:02d}" for index in range(1, 34))
PAGES = {
    title.lower().replace(" ", "-"): title
    for title in (*ESSENTIALS, *LEGACY_ESSENTIALS, "Reading", "Left", "Right", "Workbench", "History")
}


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        title = PAGES.get(self.path.removeprefix("/"))
        if not title:
            self.send_error(404)
            return
        self.server.requests.append(self.path)
        page = f"""<!doctype html><title>{title}</title><h1>{title}</h1>
<label>{title} draft <input id=draft></label>
<button onclick="draft.value = 'retained in {title}'">Set {title} draft</button>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(page)))
        self.end_headers()
        self.wfile.write(page)

    def log_message(self, *_args):
        pass


@contextmanager
def fixture_server():
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        server.requests = []
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join()


def seed_workspace(data, origin):
    profile = fixture_id()
    tabs = {
        title: {"id": fixture_id(), "title": title, "url": f"{origin}/{key}", "pinned": False}
        for key, title in PAGES.items()
    }
    # Left keeps its saved Essential flag inside the split. Swift projects only the split row.
    tabs["Repair"]["url"] = "chrome://aven-unsupported-settings/"
    for title in (*ESSENTIALS, *LEGACY_ESSENTIALS, "Left"):
        tab = tabs[title]
        tab.update(pinned=True, essential=True, pinnedURL=tab["url"], pinnedTitle=tab["title"])
    tabs["Cedar"]["icon"] = "🧭"

    def space(title, members):
        return {
            "id": fixture_id(),
            "name": title,
            "symbol": "house.fill",
            "profileID": profile,
            "tabs": [tabs[name] for name in members],
            "selectedTabID": tabs[members[0]]["id"] if members else None,
        }

    home = space("Trail", ("Alder", "Reading", "Cedar", "Left", "Fern", "Pine", "Right", "Sage", "Repair"))
    home["splits"] = [
        {
            "id": fixture_id(),
            "tabIDs": [tabs["Left"]["id"], tabs["Right"]["id"]],
            "anchor": tabs["Left"]["id"],
            "layout": "sideBySide",
        }
    ]
    work = space("Studio", ("Workbench",))
    empty = space("Empty", ())
    legacy = space("Legacy", (*LEGACY_ESSENTIALS, "History"))
    workspace = {
        "version": 1,
        "profiles": [{"id": profile, "name": "Fixture"}],
        "spaces": [home, work, empty, legacy],
        "selectedSpaceID": home["id"],
    }
    output = data / "Default" / "Workspace.json"
    output.parent.mkdir()
    output.write_text(json.dumps(workspace), encoding="utf-8")
    return home, work, empty, legacy, tabs


def self_test():
    with tempfile.TemporaryDirectory(prefix="aven-essentials-seed-") as root, fixture_server() as server:
        home, work, empty, legacy, tabs = seed_workspace(Path(root), origin_for(server))
        split = home["splits"][0]
        names = [tab["title"] for tab in home["tabs"] if tab.get("essential") and tab["id"] not in split["tabIDs"]]
        assert tuple(names) == ESSENTIALS
        assert tabs["Left"]["essential"] and split["anchor"] == tabs["Left"]["id"]
        assert len(work["tabs"]) == 1 and not empty["tabs"]
        assert sum(tab.get("essential", False) for tab in legacy["tabs"]) == len(LEGACY_ESSENTIALS)
        assert tabs["Repair"]["url"] == tabs["Repair"]["pinnedURL"] == "chrome://aven-unsupported-settings/"
        for path, title in PAGES.items():
            with urlopen(f"{origin_for(server)}/{path}", timeout=4) as response:
                assert f"<title>{title}</title>".encode() in response.read()
        assert len(server.requests) == len(PAGES)
    print("Pinned Essentials fixture seed and loopback pages passed. Chromium was not launched.")


def exercise(driver, atspi, nodes, seed, report, *, narrow):
    home, work, empty, legacy, tabs = seed
    observations = report["essentials"] = {}
    buttons = {"button", "push button"}

    def bounds(node):
        rectangle = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return [rectangle.x, rectangle.y, rectangle.width, rectangle.height]

    def tile(title):
        group = driver.present("Essentials")
        return next(node for node in nodes(group) if node.get_role_name() in buttons and node.get_name() == title)

    def group_facts(capture):
        group = driver.present("Essentials")
        children = [node for node in nodes(group) if node.get_role_name() in buttons]
        if tuple(node.get_name() for node in children) != ESSENTIALS:
            raise RuntimeError("Native Essential tiles are missing, duplicated, out of order, or contain a split pane.")
        geometry = [bounds(node) for node in children]
        first_row = geometry[:4]
        if (
            len({row[1] for row in first_row}) != 1
            or max(row[2] for row in first_row) - min(row[2] for row in first_row) > 1
            or any(row[3] != 52 or row[2] <= 0 for row in geometry)
            or any(left[0] + left[2] + 8 != right[0] for left, right in zip(first_row, first_row[1:], strict=False))
            or geometry[4][:2] != [first_row[0][0], first_row[0][1] + 60]
            or geometry[5][:2] != [first_row[1][0], first_row[1][1] + 60]
        ):
            raise RuntimeError(f"Essentials tiles did not wrap in a four-column native grid: {geometry}")
        for node in children:
            if (
                sum(
                    item.get_name() == node.get_name() and item.get_role_name() in buttons
                    for item in driver.showing_nodes()
                )
                != 1
            ):
                raise RuntimeError(f"Essential {node.get_name()} also appears in the ordinary list.")
        add = driver.present("New Tab", "button")
        reading = driver.present("Reading", "button")
        if not geometry[4][1] + geometry[4][3] <= bounds(add)[1] < bounds(reading)[1]:
            raise RuntimeError("The Essentials grid must precede New Tab and ordinary rows.")
        facts = {
            "frame": bounds(driver.present("Aven", "frame")),
            "tiles": dict(zip(ESSENTIALS, geometry, strict=True)),
            "new_tab": bounds(add),
            "reading": bounds(reading),
        }
        observations[capture] = facts
        driver.capture(capture)
        return facts

    def current_tab(title):
        return driver.wait(
            lambda: any(
                space["id"] == home["id"] and space["selectedTabID"] == tabs[title]["id"]
                for space in json.loads(driver.workspace_path().read_text(encoding="utf-8"))["spaces"]
            ),
            f"the persisted selection of {title}",
        )

    driver.launch()
    driver.present("Alder", "document web")
    left = group_facts("workspace")
    if driver.visited != ["/alder"]:
        raise RuntimeError(f"Startup eagerly requested a background fixture: {driver.visited}")

    driver.click("Set Alder draft", "button")
    driver.wait(lambda: driver.text("Alder draft") == "retained in Alder", "the initial live Essential draft")
    node = tile("Sage")
    if not node.get_component_iface().grab_focus():
        raise RuntimeError("The wrapped Essential could not take keyboard focus.")
    driver.wait(
        lambda: node.get_state_set().contains(atspi.StateType.FOCUSED), "the wrapped tile to own keyboard focus"
    )
    driver.key("Space")
    driver.present("Sage", "document web")
    current_tab("Sage")
    driver.wait(
        lambda: node.get_state_set().contains(atspi.StateType.SELECTED), "the wrapped tile to announce selection"
    )

    requests = driver.visited.copy()
    driver.click("Repair", "button")
    current_tab("Repair")
    driver.present("Search or Enter URL\N{HORIZONTAL ELLIPSIS}", "button")
    if driver.visited != requests:
        raise RuntimeError("Selecting an unsupported saved Essential issued a fixture request.")
    driver.shortcut("l", "ctrl")
    driver.edit("Search or Enter URL", f"{driver.origin}/repair")
    driver.submit_address()
    driver.present("Repair", "document web")
    current_tab("Repair")
    if driver.visited.count("/repair") != 1:
        raise RuntimeError("The unsupported Essential could not be repaired in the same tab.")

    driver.click("Left, pane 1 of 2", "button")
    driver.split_documents("Left", "Right", stacked=False)
    current_tab("Left")
    driver.capture("split-side-by-side")
    driver.select_space(2, work["id"])
    driver.present("Workbench", "document web")
    driver.wait(lambda: driver.find("Workbench", "button") and not driver.find("Essentials"), "ordinary-only sidebar")
    driver.select_space(3, empty["id"])
    driver.wait(lambda: not driver.find("Essentials") and not driver.find("Workbench", "button"), "empty sidebar")
    driver.present("New Tab", "button")
    driver.select_space(1, home["id"])
    driver.split_documents("Left", "Right", stacked=False)
    driver.click("Alder", "button")
    current_tab("Alder")
    driver.present("Alder", "document web")
    driver.wait(lambda: driver.text("Alder draft") == "retained in Alder", "the original Essential draft to return")
    if driver.visited.count("/alder") != 1:
        raise RuntimeError("The existing Essential document was reloaded.")

    driver.shortcut("s", "ctrl", "shift")
    driver.wait(lambda: bounds(tile("Alder"))[0] > left["tiles"]["Alder"][0] + 100, "the right sidebar dock")
    group_facts("space-appearance")
    checks = [
        "launch-order-wrap",
        "keyboard-selection",
        "repair-unsupported-essential",
        "ordinary-and-empty",
        "split-lease",
        "retained-essential",
        "right-dock",
    ]
    if narrow:
        driver.wait_for_active_window()
        driver.input("page-actions-resize", [])
        driver.wait(lambda: 560 <= bounds(driver.present("Aven", "frame"))[2] <= 590, "native narrow resize")
        group_facts("title-bar-right")
        checks.append("narrow-dock")

        driver.select_space(4, legacy["id"])
        driver.present(LEGACY_ESSENTIALS[0], "document web")
        sidebar = driver.present("Sidebar")
        footer = driver.present("Spaces")

        def in_viewport(node):
            _, y, width, height = bounds(node)
            return width > 0 and height > 0 and bounds(sidebar)[1] <= y < y + height <= bounds(footer)[1]

        grid = [bounds(tile(title)) for title in LEGACY_ESSENTIALS[:12]]
        overflow = bounds(tile(LEGACY_ESSENTIALS[12]))
        expected_overflow = [grid[0][0], grid[0][1] + 180, grid[3][0] + grid[3][2] - grid[0][0]]
        if overflow[:3] != expected_overflow or any(
            row != [grid[index % 4][0], grid[0][1] + 60 * (index // 4), grid[index % 4][2], 52]
            for index, row in enumerate(grid)
        ):
            raise RuntimeError(f"Expected three rows of four tiles followed by full-width overflow: {grid}, {overflow}")
        last = tile(LEGACY_ESSENTIALS[-1])
        observations["legacy_before_scroll"] = {
            "last_tile_bounds": bounds(last),
            "sidebar_bounds": bounds(sidebar),
            "footer_bounds": bounds(footer),
        }
        if in_viewport(last):
            raise RuntimeError("The legacy fixture did not exceed one scroll viewport.")
        if not last.get_component_iface().scroll_to(atspi.ScrollType.ANYWHERE):
            raise RuntimeError("The last imported Essential could not scroll into view.")
        driver.wait(lambda: in_viewport(last), "the scrolled tile to have real bounds above the footer")
        driver.click(LEGACY_ESSENTIALS[-1], "button")
        driver.present(LEGACY_ESSENTIALS[-1], "document web")
        frame = driver.present("Aven", "frame")
        history = next(
            node for node in nodes(frame) if node.get_role_name() in buttons and node.get_name() == "History"
        )
        if not history.get_component_iface().scroll_to(atspi.ScrollType.ANYWHERE):
            raise RuntimeError("The ordinary rows below imported Essentials could not scroll into view.")
        driver.wait(lambda: in_viewport(history), "the ordinary row to have real bounds above the footer")
        driver.capture("profile-storage")
        driver.click("History", "button")
        driver.present("History", "document web")
        checks.append("legacy-overflow-scroll")
    processes = driver.process_roles()
    driver.request_close()
    driver.wait_for_clean_exit(processes)
    return [*checks, "clean-exit"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--native-resize", action="store_true", help="Use the fixture host's guarded resize action.")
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
        from workspace_e2e import nodes

        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-pinned-essentials-") as directory,
            fixture_server() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            seed = seed_workspace(data, origin_for(server))
            driver = driver_type(executable, data, origin_for(server), log, server.requests)
            try:
                report["checks"] = exercise(driver, atspi, nodes, seed, report, narrow=options.native_resize)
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
