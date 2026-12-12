"""Verify one live regular tab moves between its two pinned Linux hosts."""

import argparse
import json
import tempfile
import threading
import uuid
from contextlib import contextmanager, nullcontext
from http.server import ThreadingHTTPServer
from pathlib import Path

from pinned_regular_window_smoke import CHILD, PRIMARY, frame_scope, seed_regular_windows, workspace_witness
from pinned_smoke import BLOCKED_PATH, Fixture, browser_driver, check_session, fixture_id, origin_for

TITLE = "Personal Draft"
FIELD = TITLE + " field"
CHILD_TITLE = "Shared Work"
AUXILIARY_TITLE = "Allowed Profile Address"
COMMAND = "Show in New Window"
DRAFT = "borrowed draft"


class TransferFixture(Fixture):
    def do_GET(self):
        if self.path == "/transfer-probe":
            self.server.requests.append(self.path)
            self.send_response(204)
            self.end_headers()
            return
        if self.path != "/personal":
            super().do_GET()
            return
        self.server.requests.append(self.path)
        token = uuid.uuid4().hex
        self.server.loads["personal"].append(token)
        self.respond(
            f"""<!doctype html><meta charset=utf-8><title>{TITLE}</title>
<style>body {{ background: #dce8f0; color: #17222b; font: 20px system-ui; padding: 3rem; }}</style>
<h1>{TITLE}</h1><label>{FIELD} <input id=draft></label>
<p>Document {token}</p><p id=step></p>
<a id=probe href=/transfer-probe>Check same profile</a>
<a target=_blank href=http://localhost:{self.server.server_port}{BLOCKED_PATH}>Open in another profile</a>
<script>
history.replaceState("History one", "");
history.pushState("History two", "", "#two");
const update = () => step.textContent = history.state;
window.addEventListener("popstate", update); update();
let eligibleForUnload = true;
probe.onclick = () => {{
    eligibleForUnload = false;
    setTimeout(() => eligibleForUnload = true, 800);
}};
const record = name => navigator.sendBeacon("/event/" + name + "/personal/{token}/");
window.addEventListener("beforeunload", event => {{
    if (draft.value && eligibleForUnload) {{
        record("check"); event.preventDefault(); event.returnValue = "";
    }}
}});
window.addEventListener("pagehide", () => record("retired"));
</script>"""
        )


def seed(data, origin):
    seed_regular_windows(data, origin)
    path = data / "Default" / "Workspace.json"
    workspace = json.loads(path.read_text())
    personal = workspace["spaces"][0]
    personal["tabs"].append({"id": fixture_id(), "url": origin + "/allowed", "title": AUXILIARY_TITLE, "pinned": False})
    personal["tabs"].append({"id": fixture_id(), "url": origin + "/probe", "title": "Transfer pin", "pinned": True})
    path.write_text(json.dumps(workspace), encoding="utf-8")
    return path, personal["id"], personal["selectedTabID"]


def exercise(driver, atspi, server, path, space_id, tab_id, report, *, baseline):
    @contextmanager
    def refuse_workspace_path():
        backup = path.with_name("Workspace.before-transfer.json")
        path.rename(backup)
        try:
            path.mkdir()
            try:
                yield
            finally:
                path.rmdir()
        finally:
            backup.rename(path)

    def frames():
        with frame_scope(driver, None):
            return {
                node.get_name()
                for node in driver.showing_nodes()
                if node.get_role_name() == "frame" and node.get_name() in {PRIMARY, CHILD}
            }

    def expect_frames(expected):
        driver.wait(lambda: frames() == expected, f"the owned windows {expected!r}")

    def item(name):
        return driver.find(name, "menu item")

    def context(row):
        driver.focus(row, "button")
        driver.shortcut("F10", "shift")

    def tab_menu_order():
        driver.click("Aven Menu", "button")
        with frame_scope(driver, None):
            driver.click("Tabs", "menu item")
            for name in (TITLE, AUXILIARY_TITLE):
                driver.present(name, "check menu item")
            order = list(
                dict.fromkeys(
                    node.get_name()
                    for node in driver.showing_nodes()
                    if node.get_role_name() == "check menu item" and node.get_name() in {TITLE, AUXILIARY_TITLE}
                )
            )
            driver.input("key", "Escape")
            if item("Tabs"):
                driver.input("key", "Escape")
            driver.wait(lambda: not item("Tabs"), "the Aven menu to close")
        return order

    def select_transfer(*, refuse_save=False):
        def selected():
            return next(
                (
                    node.get_name()
                    for node in driver.showing_nodes()
                    if node.get_role_name() == "menu item"
                    and any(
                        node.get_state_set().contains(state)
                        for state in (atspi.StateType.SELECTED, atspi.StateType.FOCUSED)
                    )
                ),
                None,
            )

        context(TITLE)
        with frame_scope(driver, None):
            driver.wait(lambda: item(COMMAND), COMMAND)
            for _ in range(5):
                previous = selected()
                if previous == COMMAND:
                    break
                driver.input("key", "Down")
                driver.wait(
                    lambda previous=previous: (next_item := selected()) and next_item != previous,
                    "the next keyboard-selected menu item",
                )
            else:
                raise RuntimeError("The owned transfer command did not receive keyboard selection.")
            with refuse_workspace_path() if refuse_save else nullcontext():
                driver.input("key", "Return")
                driver.wait(lambda: not item(COMMAND), "the selected command to dismiss its native menu", timeout=3)
                if refuse_save:
                    driver.present("Could not open a new window")

    def workspace():
        return json.loads(path.read_bytes())

    def saved_tab(state):
        personal = next(space for space in state["spaces"] if space["id"] == space_id)
        tabs = [tab for tab in personal["tabs"] if tab["id"] == tab_id]
        if len(tabs) != 1:
            raise RuntimeError("The borrowed tab no longer has exactly one saved identity.")
        return personal, tabs[0]

    def document(window, *, draft=True, focus=False):
        driver.frame_scope = window
        driver.wait_for_active_window()
        driver.present(TITLE, "document web")
        driver.present("Document " + token)
        if draft and driver.text(FIELD) != DRAFT:
            raise RuntimeError("The exact document no longer holds the original draft.")
        if focus:
            driver.wait(lambda: driver.field_focused(driver.present(FIELD, "entry")), "the retained field focus")

    def no_borrowed_unload():
        if len(server.loads["personal"]) != 1 or any(
            path.startswith(("/event/check/personal/", "/event/retired/personal/")) for path in server.events
        ):
            raise RuntimeError("A window operation reloaded or unloaded the borrowed page.")

    def switch(name):
        driver.shortcut("`", "alt")
        driver.frame_scope = name
        driver.wait_for_active_window()

    def close_child(action):
        driver.click("Close Window", "button")
        child_token = server.loads["shared"][0]
        event = f"/event/check/shared/{child_token}/"
        votes = 1 if action == "Cancel" else 2
        driver.wait(lambda: server.events.count(event) == votes, "the child's own beforeunload check")
        with frame_scope(driver, None):
            driver.prompt(
                action, capture=f"tab-transfer-child-{action.lower()}", keyboard=True, page_origin=driver.origin
            )

    def renderers():
        return {pid: info["start"] for pid, info in driver.process_roles().items() if info["role"] == "renderer"}

    checks = report.setdefault("checks", [])
    driver.launch()
    driver.frame_scope = PRIMARY
    driver.present(TITLE, "document web")
    token = server.loads["personal"][0]
    driver.present("History two")
    if baseline:
        context(TITLE)
        with frame_scope(driver, None):
            driver.wait(lambda: item("Move Down"), "the existing ordinary tab context menu")
            if item(COMMAND):
                raise RuntimeError("The control build already offers live tab transfer.")
            driver.input("key", "Escape")
            driver.wait(lambda: not item("Move Down"), "the control menu to close")
        checks.append("control-menu-opens-without-transfer-command")
        return

    context(AUXILIARY_TITLE)
    with frame_scope(driver, None):
        driver.wait(lambda: item("Move Up"), "the inactive tab's reorder command")
        if item(COMMAND):
            raise RuntimeError("An inactive tab offered to transfer.")
        driver.input("key", "Escape")
        driver.wait(lambda: not item("Move Up"), "the inactive tab menu to close")
    checks.append("inactive-tab-has-reorder-without-transfer")
    driver.click(AUXILIARY_TITLE, "button")
    driver.present(AUXILIARY_TITLE, "document web")
    driver.click(TITLE, "button")
    document(PRIMARY, draft=False)
    original_order = tab_menu_order()
    report["original_tabs_menu_order"] = original_order
    if original_order != [TITLE, AUXILIARY_TITLE]:
        raise RuntimeError(f"Unexpected original Tabs menu order {original_order!r}.")
    driver.edit(FIELD, DRAFT)
    initial = workspace_witness(path)
    requests = list(server.requests)
    loaded = renderers()
    driver.capture("tab-transfer-primary")

    select_transfer(refuse_save=True)
    with frame_scope(driver, None):
        driver.wait(
            lambda: any(
                "Invalid workspace data or action." in node.get_name()
                and "The tab is still open here." in node.get_name()
                for node in driver.showing_nodes()
            ),
            "the source warning to explain the failed save and retained tab",
        )
        driver.capture("tab-transfer-denied")
        driver.click("OK")
    document(PRIMARY)
    driver.wait(
        lambda: (
            driver.field_focused(driver.present(TITLE, "button"))
            or driver.field_focused(driver.present(FIELD, "entry"))
        ),
        "focus in the retained primary tab row or draft field",
    )
    expect_frames({PRIMARY})
    if workspace_witness(path) != initial or server.requests != requests or renderers() != loaded:
        raise RuntimeError("Failed transfer altered the source Workspace or renderer.")
    no_borrowed_unload()
    checks.append("workspace-path-refusal-kept-original-window-renderer-and-workspace")

    driver.focus(FIELD, "entry")
    select_transfer()
    document(CHILD, focus=True)
    expect_frames({PRIMARY, CHILD})
    with frame_scope(driver, PRIMARY):
        peer = driver.present(TITLE + " · In another window", "button")
        if driver.find(TITLE, "document web") or peer.get_state_set().contains(atspi.StateType.SENSITIVE):
            raise RuntimeError("The original window still has a second host for the borrowed page.")
    source_space, source_tab = saved_tab(json.loads(initial[-1]))
    target_space, target_tab = saved_tab(workspace())
    if (
        source_space["selectedTabID"] != target_space["selectedTabID"]
        or source_space["profileID"] != target_space["profileID"]
        or {k: v for k, v in source_tab.items() if k != "lastVisitedAt"}
        != {k: v for k, v in target_tab.items() if k != "lastVisitedAt"}
        or server.requests != requests
        or renderers() != loaded
    ):
        raise RuntimeError("Transfer changed durable selection, route, request count, or renderer identity.")
    no_borrowed_unload()
    driver.capture("tab-transfer-child")
    checks.append("same-document-hosted-only-in-child-with-retained-profile-history-and-focus")

    driver.click("Back", "button")
    driver.present("History one")
    driver.click("Forward", "button")
    driver.present("History two")
    driver.click("Check same profile", "link")
    driver.wait(lambda: server.requests.count("/transfer-probe") == 1, "the borrowed page's allowed navigation route")
    document(CHILD)
    driver.click("Open in another profile", "link")
    document(CHILD)
    if BLOCKED_PATH in server.requests:
        raise RuntimeError("The borrowed renderer escaped the correct profile route.")
    no_borrowed_unload()
    checks.append("borrowed-owner-routes-history-and-page-navigation")

    driver.open("/shared", CHILD_TITLE)
    driver.edit(CHILD_TITLE + " field", "child draft")
    close_snapshot = workspace_witness(path)
    close_requests = list(server.requests)
    close_child("Cancel")
    driver.wait_for_active_window()
    driver.present(CHILD_TITLE, "document web")
    if driver.text(CHILD_TITLE + " field") != "child draft" or workspace_witness(path) != close_snapshot:
        raise RuntimeError("Veto did not retain the child-owned page or saved Workspace.")
    driver.click(TITLE, "button")
    document(CHILD)
    driver.focus(FIELD, "entry")
    no_borrowed_unload()
    checks.append("child-owned-beforeunload-veto-kept-exact-borrowed-page")

    close_snapshot = workspace_witness(path)
    close_child("Leave")
    document(PRIMARY, focus=True)
    expect_frames({PRIMARY})
    no_borrowed_unload()
    child_token = server.loads["shared"][0]
    driver.wait(lambda: f"/event/retired/shared/{child_token}/" in server.events, "approved child page retirement")
    if workspace_witness(path) != close_snapshot or server.requests != close_requests:
        raise RuntimeError("Returning the original page wrote Workspace or reopened either page.")
    driver.capture("tab-transfer-return")
    checks.append("approved-child-close-returned-original-focused-document")

    select_transfer()
    document(CHILD)
    switch(PRIMARY)
    driver.click(AUXILIARY_TITLE, "button")
    driver.present(AUXILIARY_TITLE, "document web")
    switch(CHILD)
    driver.click("Close Window", "button")
    driver.frame_scope = PRIMARY
    driver.wait_for_active_window()
    expect_frames({PRIMARY})
    driver.present(AUXILIARY_TITLE, "document web")
    if driver.find(TITLE, "document web"):
        raise RuntimeError("The returned page stole a newer primary selection.")
    returned_order = tab_menu_order()
    report["returned_tabs_menu_order"] = returned_order
    if returned_order != original_order:
        raise RuntimeError("Returning the tab changed the primary Tabs menu order.")
    checks.append("returned-page-kept-its-primary-tabs-menu-order")
    driver.click(TITLE, "button")
    document(PRIMARY)
    driver.present("History two")
    no_borrowed_unload()
    processes = driver.process_roles()
    driver.request_close()
    with frame_scope(driver, None):
        driver.prompt("Leave", keyboard=True, page_origin=driver.origin)
    driver.wait_for_clean_exit(processes)
    checks.append("returned-page-preserved-newer-primary-selection-and-exited-cleanly")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--baseline", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    report = {"status": "unavailable", "baseline": args.baseline}
    try:
        executable = args.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-regular-tab-transfer-") as root,
            ThreadingHTTPServer(("127.0.0.1", 0), TransferFixture) as server,
            (args.output / "browser.log").open("xb") as log,
        ):
            server.requests = []
            server.loads = {"personal": [], "shared": []}
            server.events = []
            threading.Thread(target=server.serve_forever, daemon=True).start()
            data = Path(root)
            origin = origin_for(server)
            path, space, tab = seed(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, path, space, tab, report, baseline=args.baseline)
            finally:
                driver.stop()
                server.shutdown()
                report.update(requests=server.requests, events=server.events, loads=server.loads, tab_id=tab)
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (args.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
