"""Exercise inline tab renaming in the pinned Linux primary sidebar."""

import argparse
import json
import tempfile
import threading
import uuid
from http.server import ThreadingHTTPServer
from pathlib import Path

from pinned_regular_tab_transfer_smoke import FIELD, TITLE
from pinned_regular_window_smoke import PRIMARY, frame_scope, workspace_witness
from pinned_sidebar_pin_smoke import ROOT, SHARED, WORK, refuse_workspace, seed
from pinned_smoke import PAGES, Fixture, browser_driver, check_session, origin_for

RENAME = "Rename…"
ERROR = "Could not rename the tab. Invalid workspace data or action."
NOTE = "draft note"
RETRY = "draft label"
ROOT_NAME = "root note"
FOLDER_NAME = "folder note"
SECOND = "Second Document"
LIVE = "Updated Personal Draft"
DRAFT = "kept"


class RenameFixture(Fixture):
    def do_GET(self):
        if self.path == "/rename-other":
            self.server.requests.append(self.path)
            self.respond(f"<!doctype html><title>{SECOND}</title><h1>{SECOND}</h1>")
            return
        if self.path != "/personal":
            super().do_GET()
            return
        self.server.requests.append(self.path)
        token = uuid.uuid4().hex
        self.server.loads["personal"].append(token)
        self.respond(f"""<!doctype html><meta charset=utf-8><title>{TITLE}</title>
<style>body {{ background: #dce8f0; color: #17222b; font: 20px system-ui; padding: 3rem; }}</style>
<h1>{TITLE}</h1><label>{FIELD} <input></label><p>Document {token}</p>
<button onclick="document.title = '{LIVE}'">Update website title</button>
<a href="/rename-other">Open second document</a>""")


def exercise(driver, atspi, server, path, space, report):
    checks = report["checks"] = []
    menu_routes = report["menu_routes"] = []
    key_retries = report["completion_key_retries"] = []
    ids = {tab["title"]: tab["id"] for tab in space["tabs"]}
    report["tab_ids"] = ids

    def saved():
        snapshot = json.loads(path.read_bytes())
        current = snapshot["spaces"][0]
        if (
            snapshot["selectedSpaceID"] != space["id"]
            or current["profileID"] != space["profileID"]
            or [tab["id"] for tab in current["tabs"]] != [tab["id"] for tab in space["tabs"]]
        ):
            raise RuntimeError("Rename changed Space, profile, or stable tab order.")
        return current, {tab["id"]: tab for tab in current["tabs"]}

    def tab(original):
        return saved()[1][ids[original]]

    def assert_selected():
        if saved()[0]["selectedTabID"] != ids[TITLE]:
            raise RuntimeError("Rename selected a different tab.")

    def focus_is(name, role="button"):
        driver.wait(lambda: driver.field_focused(driver.present(name, role)), f"{name} focus")

    def edit_row(name, close_label):
        row = driver.present(name, "button")
        original_bounds = row.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        driver.focus(name, "button")
        if not menu_routes:
            driver.shortcut("F10", "shift")
            menu_routes.append("Shift+F10")
        else:
            # Address the Views row directly if repeated Parallels shortcuts
            # reach Chromium's page context menu instead of the native sidebar.
            actions = row.get_action_iface()
            action = next(
                (
                    index
                    for index in range(actions.get_n_actions())
                    if actions.get_action_name(index) == "showContextMenu"
                ),
                None,
            )
            if action is None or not actions.do_action(action):
                raise RuntimeError(f"The native row {name!r} had no accessible context menu action.")
            menu_routes.append("AT-SPI showContextMenu")
        with frame_scope(driver, None):
            driver.click(RENAME, "menu item")
            driver.wait(lambda: not driver.find(RENAME, "menu item"), "the native menu to close")
        editor = "Rename " + name
        field = driver.present(editor, "entry")
        focus_is(editor, "entry")
        actual = field.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        if (actual.y, actual.height) != (original_bounds.y, original_bounds.height):
            raise RuntimeError("The rename input did not stay in the same sidebar row.")
        if driver.text(editor) != name or driver.find(name, "button") or driver.find(close_label, "button"):
            raise RuntimeError("Rename did not replace the row controls with its displayed title.")
        return editor

    def leave_editor(editor, name):
        driver.wait(lambda: not driver.find(editor, "entry"), "the inline editor to close")
        driver.present(name, "button")

    def complete(editor, key, name):
        driver.key(key)
        try:
            driver.wait(lambda: not driver.find(editor, "entry"), f"{key} to dismiss the editor", timeout=2)
        except RuntimeError:
            field = driver.find(editor, "entry")
            if not field or not driver.field_focused(field):
                raise
            key_retries.append(key)
            driver.key(key)
        leave_editor(editor, name)

    def personal(title, token):
        driver.present(title, "document web")
        driver.present("Document " + token)
        if driver.text(FIELD) != DRAFT:
            raise RuntimeError("The live page lost its original draft.")
        assert_selected()

    def close():
        processes = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(processes)
        driver.stop()

    driver.launch()
    driver.frame_scope = PRIMARY
    driver.present(TITLE, "document web")
    driver.edit(FIELD, DRAFT)
    token = server.loads["personal"][0]
    requests = list(server.requests)
    original_url = tab(TITLE)["url"]
    editor = edit_row(TITLE, "Close " + TITLE)
    driver.edit(editor, "  " + NOTE + "  ")
    driver.capture("sidebar-rename-inline")
    complete(editor, "Return", NOTE)
    focus_is(NOTE)
    ordinary = tab(TITLE)
    if (ordinary["title"], ordinary["customTitle"], ordinary["customTitleURL"]) != (TITLE, NOTE, original_url):
        raise RuntimeError("Enter failed to save the trimmed custom title at the current URL.")
    assert_selected()
    personal(TITLE, token)
    if server.requests != requests:
        raise RuntimeError("An inline rename requested another page.")
    checks.append("enter-trimmed-and-saved-in-place-kept-live-document-draft-and-row-focus")

    before = workspace_witness(path)
    editor = edit_row(NOTE, "Close " + NOTE)
    driver.edit(editor, "discard")
    complete(editor, "Escape", NOTE)
    focus_is(NOTE)
    if workspace_witness(path) != before:
        raise RuntimeError("Escape wrote a draft title to disk.")
    personal(TITLE, token)
    checks.append("escape-cancelled-and-restored-the-row-without-a-workspace-write")

    for draft in ("   ", NOTE):
        editor = edit_row(NOTE, "Close " + NOTE)
        if draft != NOTE:
            driver.edit(editor, draft)
        complete(editor, "Return", NOTE)
        focus_is(NOTE)
        if workspace_witness(path) != before:
            raise RuntimeError("A blank or unchanged title rewrote the saved workspace.")
    checks.append("whitespace-and-unchanged-were-no-ops-on-the-exact-file")

    editor = edit_row(NOTE, "Close " + NOTE)
    driver.edit(editor, RETRY)
    with refuse_workspace(path):
        complete(editor, "Return", NOTE)
        driver.present(ERROR)
        driver.capture("sidebar-rename-save-refused")
    focus_is(NOTE)
    personal(TITLE, token)
    if workspace_witness(path) != before or server.requests != requests:
        raise RuntimeError("A refused rename changed the file or the original document.")
    checks.append("refused-disposable-workspace-path-kept-title-draft-page-and-focus")

    editor = edit_row(NOTE, "Close " + NOTE)
    driver.edit(editor, RETRY)
    driver.focus(WORK, "button")
    leave_editor(editor, RETRY)
    focus_is(WORK)
    if driver.find(ERROR) or tab(TITLE)["customTitle"] != RETRY or server.requests != requests:
        raise RuntimeError("Eligible blur failed to save in place or retained an old error.")
    personal(TITLE, token)
    checks.append("eligible-blur-retried-successfully-and-left-focus-with-the-new-control")

    driver.click("Update website title", "button")
    personal(LIVE, token)
    driver.wait(lambda: tab(TITLE)["title"] == LIVE, "the live Chromium title to save")
    driver.present(RETRY, "button")
    driver.click("Open second document", "link")
    driver.present(SECOND, "document web")
    driver.present(SECOND, "button")
    if tab(TITLE)["customTitleURL"] != original_url:
        raise RuntimeError("Navigation moved the ordinary tab's URL-scoped custom title.")
    driver.click("Back", "button")
    driver.wait(lambda: driver.find(TITLE, "document web") or driver.find(LIVE, "document web"), "original document")
    driver.present(RETRY, "button")
    assert_selected()
    checks.append("website-title-updated-and-ordinary-custom-title-disappeared-away-and-returned")

    for original, page_title, custom in ((ROOT, "Allowed Profile Address", ROOT_NAME), (SHARED, SHARED, FOLDER_NAME)):
        driver.click(original, "button")
        driver.present(page_title, "document web")
        driver.click(RETRY, "button")
        driver.present(RETRY, "button")
        requests = list(server.requests)
        editor = edit_row(original, "Reset Pin " + original)
        driver.edit(editor, custom)
        complete(editor, "Return", custom)
        focus_is(custom)
        assert_selected()
        pin = tab(original)
        if (
            pin["customTitle"] != custom
            or pin.get("customTitleURL")
            or not pin["pinned"]
            or requests != server.requests
        ):
            raise RuntimeError("A background pin rename changed its scope, placement, or page request.")
        if pin.get("folderID") != next(item for item in space["tabs"] if item["id"] == ids[original]).get("folderID"):
            raise RuntimeError("Rename changed the pin's original folder.")
    driver.capture("sidebar-rename-pins")
    checks.append("presented-background-root-and-folder-pins-kept-placement-and-used-unscoped-titles")

    close()
    driver.launch()
    driver.frame_scope = PRIMARY
    driver.present(TITLE, "document web")
    for name in (RETRY, ROOT_NAME, FOLDER_NAME):
        driver.present(name, "button")
    assert_selected()
    driver.capture("sidebar-rename-restored")
    close()
    checks.append("ordinary-root-and-folder-names-restored-after-clean-relaunch")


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
            tempfile.TemporaryDirectory(prefix="aven-sidebar-rename-") as root,
            ThreadingHTTPServer(("127.0.0.1", 0), RenameFixture) as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            server.requests, server.events = [], []
            server.loads = {key: [] for key in PAGES}
            threading.Thread(target=server.serve_forever, daemon=True).start()
            data, origin = Path(root), origin_for(server)
            path, space = seed(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, path, space, report)
            finally:
                driver.stop()
                server.shutdown()
                report.update(requests=server.requests, loads=server.loads)
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
