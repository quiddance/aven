"""Exercise the live Back to pinned URL action in the pinned Linux sidebar."""

import argparse
import json
import tempfile
import threading
import uuid
from http.server import ThreadingHTTPServer
from pathlib import Path

from pinned_regular_window_smoke import PRIMARY, frame_scope, workspace_witness
from pinned_sidebar_pin_smoke import ROOT, SHARED, WORK, seed
from pinned_smoke import PAGES, Fixture, browser_driver, check_session, fixture_id, origin_for

HOME_PIN = "Home pin"
HOME_PAGE = "Home Page"
AWAY_PAGE = "Away Page"
AWAY_FIELD = "Away draft"
FOLDER_PIN = "Folder pin"
FOLDER_AWAY = "Folder Away"
FOLDER_HOME = "Folder Home"
BLOCKED = "Profile-bound pin"
BLOCKED_PAGE = "Profile Test Page"
RETURN = "Back to pinned URL for "
DRAFT = "keep"


class ReturnFixture(Fixture):
    def do_GET(self):
        path = self.path
        titles = {
            "/return-home": HOME_PAGE,
            "/return-away": AWAY_PAGE,
            "/return-folder-away": FOLDER_AWAY,
            "/return-folder-home": FOLDER_HOME,
            "/return-profile-source": BLOCKED_PAGE,
            "/return-profile-destination": "Wrong Profile Reached",
        }
        if path not in titles:
            super().do_GET()
            return
        token = uuid.uuid4().hex
        self.server.requests.append(path)
        self.server.documents.setdefault(path, []).append(token)
        if path == "/return-home" and self.server.gate_home.is_set():
            current = json.loads(self.server.workspace.read_bytes())["spaces"][0]
            self.server.request_workspace = next(tab for tab in current["tabs"] if tab["id"] == self.server.pin_id)
            self.server.approved_request.set()
            if not self.server.release_home.wait(timeout=15):
                self.send_error(408)
                return
        content = ""
        if path == "/return-home":
            content = '<a href="/return-away">Open away page</a>'
        elif path == "/return-away":
            content = f'<label>{AWAY_FIELD} <input id="draft"></label>'
        title = titles[path]
        self.respond(f"""<!doctype html><meta charset=utf-8><title>{title}</title>
<style>body {{ background: #dce8f0; color: #17222b; font: 20px system-ui; padding: 3rem; }}</style>
<h1>{title}</h1>{content}<p>Document {token}</p><p id=session></p>
<script>
const tab = sessionStorage.getItem('aven-pin-session') || '{token}';
sessionStorage.setItem('aven-pin-session', tab);
document.getElementById('session').textContent = 'Tab session ' + tab;
const draft = document.getElementById('draft');
if (draft) {{
  addEventListener('beforeunload', event => {{
    if (!draft.value) return;
    navigator.sendBeacon('/event/check/return/{token}/');
    event.preventDefault();
    event.returnValue = '';
  }});
}}
</script>""")


def seed_return(data, origin):
    path, space = seed(data, origin)
    snapshot = json.loads(path.read_bytes())
    folder = space["folders"][0]["id"]
    pin = next(tab for tab in space["tabs"] if tab["title"] == ROOT)
    pin.update(title=HOME_PIN, pinnedTitle=HOME_PIN, url=origin + "/return-home", pinnedURL=origin + "/return-home")
    folder_pin = next(tab for tab in space["tabs"] if tab["title"] == SHARED)
    folder_pin.update(
        title=FOLDER_AWAY,
        pinnedTitle=FOLDER_PIN,
        url=origin + "/return-folder-away",
        pinnedURL=origin + "/return-folder-home",
    )
    assert folder_pin["folderID"] == folder
    blocked = {
        "id": fixture_id(),
        "url": origin + "/return-profile-source",
        "title": BLOCKED,
        "pinned": True,
        "pinnedURL": origin.replace("127.0.0.1", "localhost") + "/return-profile-destination",
        "pinnedTitle": BLOCKED,
    }
    space["tabs"].append(blocked)
    space["selectedTabID"] = pin["id"]
    snapshot["spaces"] = [space]
    path.write_text(json.dumps(snapshot), encoding="utf-8")
    return path, space, pin, folder_pin, blocked


def exercise(driver, atspi, server, path, space, pin, folder_pin, blocked, report):
    from workspace_e2e import nodes

    checks = report["checks"] = []

    def workspace():
        state = json.loads(path.read_bytes())
        current = state["spaces"][0]
        if (
            state["selectedSpaceID"] != space["id"]
            or current["profileID"] != space["profileID"]
            or [tab["id"] for tab in current["tabs"]] != [tab["id"] for tab in space["tabs"]]
            or state.get("archivedTabs")
        ):
            raise RuntimeError("The return changed the Space, profile, order, identity, or archive.")
        return current

    def saved(original):
        current = next(tab for tab in workspace()["tabs"] if tab["id"] == original["id"])
        for key in ("pinned", "pinnedURL", "pinnedTitle", "folderID", "profileID"):
            if current.get(key) != original.get(key):
                raise RuntimeError(f"Return changed {key} for {original['title']}.")
        return current

    def row_bounds(name):
        button = driver.present(name, "button")
        return button.get_component_iface().get_extents(atspi.CoordType.WINDOW)

    def bounds_rect(bounds):
        return (bounds.x, bounds.y, bounds.width, bounds.height)

    def focus_return(name):
        label = RETURN + name
        driver.focus(label, "button")
        button = driver.present(label, "button")
        if not driver.field_focused(button) or not button.get_state_set().contains(atspi.StateType.SENSITIVE):
            raise RuntimeError("The native return icon was unavailable to the keyboard.")
        return button.get_component_iface().get_extents(atspi.CoordType.WINDOW)

    def return_prompt(choice, capture):
        with frame_scope(driver, None):
            page_label = driver.prompt(choice, capture, keyboard=True, page_origin=driver.origin)
        report.setdefault("native_prompts", []).append(
            {"initial_focus": "Cancel", "page": page_label, "action": choice}
        )

    def cancel_ordinary_prompt():
        dialog = expect_prompt()
        buttons = [
            item for item in nodes(dialog) if item.get_role_name() in {"button", "push button"} and item.get_name()
        ]
        leave = next(item for item in buttons if item.get_name() == "Leave")
        driver.wait(lambda: driver.field_focused(leave), "ordinary navigation's Leave default")
        if any(item.get_name().startswith("Page: ") for item in nodes(dialog)):
            raise RuntimeError("The canceled Return marked the ordinary navigation prompt.")
        report["ordinary_prompt"] = {"initial_focus": "Leave", "page": None, "action": "Cancel"}
        driver.capture("sidebar-return-ordinary-prompt")
        button = next(item for item in buttons if item.get_name() == "Cancel")
        if not button.get_component_iface().grab_focus():
            raise RuntimeError("Could not focus the ordinary unload Cancel action.")
        driver.wait(lambda: driver.field_focused(button), "the ordinary Cancel button focus")
        driver.input("key", "Space")
        with frame_scope(driver, None):
            driver.wait(lambda: not driver.find("Leave site?"), "the real Chromium unload prompt to dismiss")

    def expect_prompt():
        with frame_scope(driver, None):
            return driver.wait(
                lambda: next(
                    (
                        item
                        for item in driver.showing_nodes()
                        if item.get_name() == "Leave site?"
                        and item.get_role_name() in {"frame", "alert", "dialog"}
                        and item.get_state_set().contains(atspi.StateType.ACTIVE)
                    ),
                    None,
                ),
                "the active Chromium navigation prompt",
            )

    driver.launch()
    driver.frame_scope = PRIMARY
    driver.present(HOME_PAGE, "document web")
    root_session = server.documents["/return-home"][0]
    home = row_bounds(HOME_PIN)
    home_reset = row_bounds("Reset Pin " + HOME_PIN)
    for name in (HOME_PIN, FOLDER_AWAY, BLOCKED):
        if driver.find(RETURN + name, "button"):
            raise RuntimeError("A pin at home or awaiting its first presentation offered a live return action.")
    driver.capture("sidebar-return-initial-home")
    checks.append("home-and-unpresented-pins-have-no-return-action")

    driver.click("Open away page", "link")
    driver.present(AWAY_PAGE, "document web")
    driver.wait(lambda: saved(pin)["url"] == driver.origin + "/return-away", "the committed away address")
    driver.edit(AWAY_FIELD, DRAFT)
    token = server.documents["/return-away"][0]
    driver.present("Tab session " + root_session)
    before = workspace_witness(path)
    requests = list(server.requests)
    return_bounds = focus_return(AWAY_PAGE)
    away = row_bounds(AWAY_PAGE)
    reset = row_bounds("Reset Pin " + AWAY_PAGE)
    if not (
        home.x == return_bounds.x < away.x < reset.x
        and home.y == return_bounds.y == away.y == reset.y
        and home.height == away.height
        and bounds_rect(home_reset) == bounds_rect(reset)
    ):
        raise RuntimeError("The return did not use the title's leading space with the original row and Reset geometry.")
    driver.capture("sidebar-return-focused")

    driver.key("Space")
    event = f"/event/check/return/{token}/"
    driver.wait(lambda: server.events.count(event) == 1, "beforeunload from the exact original document")
    expect_prompt()
    if workspace_witness(path) != before or server.requests != requests:
        raise RuntimeError("Return wrote the Workspace or requested the pin address before the native veto.")
    return_prompt("Cancel", "sidebar-return-veto-prompt")
    driver.wait_for_active_window()
    driver.present("Document " + token)
    if driver.text(AWAY_FIELD) != DRAFT or workspace_witness(path) != before or server.requests != requests:
        raise RuntimeError("Veto changed the exact page draft, saved Workspace, or server requests.")
    focus_return(AWAY_PAGE)
    driver.capture("sidebar-return-after-veto")
    checks.append("veto-kept-exact-workspace-original-live-draft-and-independent-row-controls")

    driver.click("Back", "button")
    driver.wait(lambda: server.events.count(event) == 2, "the ordinary Back to the same destination")
    cancel_ordinary_prompt()
    driver.wait_for_active_window()
    driver.present("Document " + token)
    if driver.text(AWAY_FIELD) != DRAFT or workspace_witness(path) != before or server.requests != requests:
        raise RuntimeError("Ordinary Back's native Cancel changed the document, Workspace, or requests.")
    checks.append("same-destination-ordinary-back-kept-its-native-prompt-after-the-return-cancelled")

    focus_return(AWAY_PAGE)
    server.gate_home.set()
    try:
        driver.key("Space")
        driver.wait(lambda: server.events.count(event) == 3, "the original page's unload retry")
        expect_prompt()
        if workspace_witness(path) != before or server.requests != requests:
            raise RuntimeError("Retry wrote or requested its destination before approval.")
        return_prompt("Leave", "sidebar-return-approval-prompt")
        driver.wait(server.approved_request.is_set, "the approved request with its response held")
        if (
            server.request_workspace["url"] != saved(pin)["url"]
            or saved(pin)["url"] != driver.origin + "/return-away"
            or workspace_witness(path) != before
            or server.requests != [*requests, "/return-home"]
        ):
            raise RuntimeError("The approved request wrote its address before Chromium committed.")
        driver.capture("sidebar-return-awaiting-commit")
    finally:
        server.release_home.set()
    driver.present(HOME_PAGE, "document web")
    driver.wait(lambda: saved(pin)["url"] == pin["pinnedURL"], "the committed saved address")
    driver.present("Tab session " + root_session)
    if workspace()["selectedTabID"] != pin["id"] or driver.find(RETURN + HOME_PIN, "button"):
        raise RuntimeError("Return selected another tab or still offered return at the pinned destination.")
    if bounds_rect(row_bounds(HOME_PIN)) != bounds_rect(home) or bounds_rect(
        row_bounds("Reset Pin " + HOME_PIN)
    ) != bounds_rect(home_reset):
        raise RuntimeError("The pin at its saved address kept a leading tile or changed Reset geometry.")
    driver.capture("sidebar-return-committed")
    checks.append("approval-wrote-only-after-native-commit-and-kept-the-existing-tab-session")
    checks.append("leading-button-only-takes-space-while-available-with-fixed-row-height-and-reset")

    driver.click("Back", "button")
    driver.present(AWAY_PAGE, "document web")
    driver.wait(
        lambda: saved(pin)["url"] == driver.origin + "/return-away", "native Back to the original history entry"
    )
    driver.present("Tab session " + root_session)
    driver.edit(AWAY_FIELD, "")
    driver.present(RETURN + AWAY_PAGE, "button")
    checks.append("native-back-kept-away-history-in-the-same-tab")

    driver.click(BLOCKED, "button")
    driver.present(BLOCKED_PAGE, "document web")
    driver.present("Reset Pin " + BLOCKED_PAGE, "button")
    if (
        driver.find(RETURN + BLOCKED_PAGE, "button")
        or row_bounds(BLOCKED_PAGE).x != home.x
        or "/return-profile-destination" in server.requests
    ):
        raise RuntimeError("A wrong-profile pinned destination was exposed or requested.")
    saved(blocked)
    driver.capture("sidebar-return-profile-unavailable")
    checks.append("different-profile-destination-is-unavailable-with-separate-reset")

    driver.click(FOLDER_AWAY, "button")
    driver.present(FOLDER_AWAY, "document web")
    folder_session = server.documents["/return-folder-away"][0]
    driver.click(WORK, "button")
    driver.present(WORK, "document web")
    requests = list(server.requests)
    folder_return = focus_return(FOLDER_AWAY)
    folder_away = row_bounds(FOLDER_AWAY)
    folder_reset = row_bounds("Reset Pin " + FOLDER_AWAY)
    driver.key("Space")
    driver.present(FOLDER_HOME, "document web")
    driver.wait(lambda: saved(folder_pin)["url"] == folder_pin["pinnedURL"], "the background folder return to commit")
    driver.present("Tab session " + folder_session)
    if workspace()["selectedTabID"] != folder_pin["id"] or server.requests != [*requests, "/return-folder-home"]:
        raise RuntimeError("The background pin failed to select and navigate on its own existing page.")
    folder_home = row_bounds(FOLDER_PIN)
    if (
        not home.x < folder_return.x == folder_home.x < folder_away.x
        or (folder_home.y, folder_home.height) != (folder_away.y, folder_away.height)
        or bounds_rect(folder_reset) != bounds_rect(row_bounds("Reset Pin " + FOLDER_PIN))
    ):
        raise RuntimeError("The folder pin lost its indent, row height, or trailing Reset geometry.")
    driver.capture("sidebar-return-folder")
    checks.append("background-folder-return-kept-tab-session-and-placement-then-selected-that-pin")

    processes = driver.process_roles()
    driver.request_close()
    driver.wait_for_clean_exit(processes)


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
            tempfile.TemporaryDirectory(prefix="aven-sidebar-return-") as root,
            ThreadingHTTPServer(("127.0.0.1", 0), ReturnFixture) as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            server.requests, server.events, server.documents = [], [], {}
            server.loads = {key: [] for key in PAGES}
            server.gate_home, server.release_home, server.approved_request = (threading.Event() for _ in range(3))
            threading.Thread(target=server.serve_forever, daemon=True).start()
            data, origin = Path(root), origin_for(server)
            path, space, pin, folder_pin, blocked = seed_return(data, origin)
            server.workspace, server.pin_id = path, pin["id"]
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, path, space, pin, folder_pin, blocked, report)
            finally:
                server.release_home.set()
                driver.stop()
                server.shutdown()
                report.update(requests=server.requests, documents=server.documents, events=server.events)
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
