"""Verify the pinned Linux Space editor with a disposable Wayland Chromium profile."""

import argparse
import json
import tempfile
import threading
import time
import uuid
from collections import Counter
from contextlib import contextmanager
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.request import Request, urlopen

from pinned_smoke import PAGES, Fixture, browser_driver, check_session, origin_for, seed_workspace

PAGE = PAGES["personal"][0]
DRAFT = f"{PAGE} field"
DRAFT_TEXT = "Same live Space editor draft"
EDITOR = "Edit Space"
NAME = "Space name"
PROBE = "Outside click probe"
SEED_TINT = "#AF906B"
DEBOUNCE_SECONDS = 0.160
BUTTON_ROLES = {"button", "push button", "toggle button", "page tab"}
POINTER_EVENTS = ("pointerdown", "pointerup", "click")


class EditorPages(Fixture):
    def do_GET(self):
        if self.path != "/personal":
            super().do_GET()
            return
        self.server.requests.append(self.path)
        token = uuid.uuid4().hex
        self.server.loads["personal"].append(token)
        self.respond(f"""<!doctype html><meta charset=utf-8><title>{PAGE}</title>
<style>
body {{ background: #dce8f0; color: #17222b; font: 20px system-ui; padding: 2rem; }}
#probe {{ position: fixed; top: 76px; right: 22px; width: 120px; min-height: 68px;
          background: #176967; color: white; font: 16px system-ui; border-radius: 8px; }}
</style>
<h1>{PAGE}</h1><label>{DRAFT} <input id=draft></label>
<button id=write>Set fixture draft</button><button id=probe>{PROBE}</button>
<script>
document.getElementById('write').onclick = () => {{
  document.getElementById('draft').value = {json.dumps(DRAFT_TEXT)};
}};
const probe = document.getElementById('probe');
for (const type of ['pointerdown', 'pointerup', 'click']) {{
  probe.addEventListener(type, event => {{
    if (event.isTrusted && event.pointerType === 'mouse' && event.button === 0) {{
      navigator.sendBeacon('/event/pointer/personal/{token}/' + type + '/' +
                           event.clientX + ',' + event.clientY);
    }}
  }});
}}
</script>""")


@contextmanager
def editor_pages():
    with ThreadingHTTPServer(("127.0.0.1", 0), EditorPages) as server:
        server.requests, server.events = [], []
        server.loads = {key: [] for key in PAGES}
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield server
        finally:
            server.shutdown()
            worker.join()


def seed_editor(data, origin):
    spaces = seed_workspace(data, origin)
    spaces["personal"].update(themeColor=SEED_TINT, theme={"appearance": "automatic", "opacity": 0.55, "grain": 0.2})
    spaces["work"].update(themeColor="#678C78", theme={"appearance": "dark"})
    workspace = data / "Default" / "Workspace.json"
    snapshot = json.loads(workspace.read_text(encoding="utf-8"))
    snapshot["spaces"] = list(spaces.values())
    workspace.write_text(json.dumps(snapshot), encoding="utf-8")
    return spaces


def pointer_witnesses(server, token):
    prefix = f"/event/pointer/personal/{token}/"
    return Counter(event.removeprefix(prefix) for event in server.events if event.startswith(prefix))


def self_test():
    with tempfile.TemporaryDirectory(prefix="aven-space-editor-seed-") as directory, editor_pages() as server:
        data = Path(directory)
        origin = origin_for(server)
        spaces = seed_editor(data, origin)
        saved = json.loads((data / "Default" / "Workspace.json").read_text(encoding="utf-8"))
        assert saved["selectedSpaceID"] == spaces["personal"]["id"]
        assert saved["spaces"] == list(spaces.values()) and spaces["personal"]["themeColor"] == SEED_TINT
        assert spaces["work"]["theme"] == {"appearance": "dark"}
        with urlopen(origin + "/personal", timeout=3) as response:
            page = response.read().decode()
        (token,) = server.loads["personal"]
        assert all(part in page for part in (DRAFT, DRAFT_TEXT, PROBE, token, "event.isTrusted"))
        with urlopen(Request(origin + f"/event/pointer/personal/{token}/click/123,456", data=b""), timeout=3):
            pass
        assert pointer_witnesses(server, token) == {"click/123,456": 1}
        assert not pointer_witnesses(server, "another-document")
    print("Pinned Space editor seed and loopback witnesses passed. Chromium was not launched.")


def exercise(driver, atspi, server, seed, report, *, native_pointer, native_resize):
    from workspace_e2e import nodes

    workspace = driver.workspace_path()
    personal = seed["personal"]["id"]
    work = seed["work"]["id"]
    checks = report.setdefault("checks", [])

    def saved():
        return json.loads(workspace.read_text(encoding="utf-8"))

    def space(identifier=personal):
        return next(item for item in saved()["spaces"] if item["id"] == identifier)

    def appearance(identifier=personal):
        return space(identifier).get("theme", {}).get("appearance", "automatic")

    def identity_style(identifier):
        current = space(identifier)
        return {key: current.get(key) for key in ("id", "profileID", "name", "symbol", "themeColor", "theme")}

    def button(name):
        return next(
            (
                node
                for node in driver.showing_nodes()
                if node.get_name() == name and node.get_role_name() in BUTTON_ROLES
            ),
            None,
        )

    def press(name):
        selected = driver.wait(lambda: button(name), f"the native {name} button")
        action = selected.get_action_iface()
        if not action or not action.do_action(0):
            raise RuntimeError(f"Could not activate {name}")

    def selected(name):
        driver.wait(
            lambda: (item := button(name)) and item.get_state_set().contains(atspi.StateType.SELECTED),
            f"the native {name} choice to indicate selection",
        )

    def bounds(node):
        rect = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return rect.x, rect.y, rect.width, rect.height

    def open_editor(name, *, right=False):
        driver.wait_for_active_window()
        frame = bounds(driver.present("Aven", "frame"))
        footer = bounds(driver.wait(lambda: button("Space Settings"), "the visible Space Settings action"))
        driver.focus("Space Settings", "button")
        driver.key("Space")
        driver.click("Edit Space…", "menu item")
        try:
            editor = driver.present(EDITOR, "dialog")
        except RuntimeError:
            owned = driver.find("Aven", "frame")
            active = bool(owned and owned.get_state_set().contains(atspi.StateType.ACTIVE))
            report["editor_open_failure_owned_frame_active"] = active
            if active:
                driver.capture("command-submit-timeout")
            raise
        entry = driver.present(NAME, "entry")
        driver.wait(lambda: driver.field_focused(entry), "initial Identity name focus")
        selected("Identity")
        picked = atspi.Text.get_selection(entry, 0) if atspi.Text.get_n_selections(entry) else None
        if driver.text(NAME) != name or not picked or (picked.start_offset, picked.end_offset) != (0, len(name)):
            raise RuntimeError("Opening the native editor did not focus and select the saved name.")
        x, y, width, height = bounds(editor)
        frame_x, frame_y, frame_width, frame_height = frame
        if (
            min(width, height) <= 0
            or not frame_x <= x < x + width <= frame_x + frame_width
            or not frame_y <= y < y + height <= frame_y + frame_height
            or (footer[0] >= frame_x + frame_width // 2) != right
            or (right and x >= footer[0])
            or (not right and x <= footer[0])
        ):
            raise RuntimeError(
                f"The editor was clipped or misanchored: {bounds(editor)}, frame {frame}, footer {footer}."
            )
        if driver.find(PAGE, "document web") or driver.find(DRAFT, "entry"):
            raise RuntimeError("The editor exposed the live page in the accessibility tree.")
        if button("Save") or button("Cancel"):
            raise RuntimeError("The native autosaving editor showed an explicit save or cancel action.")
        return bounds(editor)

    def close_editor():
        driver.key("Escape")
        driver.wait(lambda: not driver.find(EDITOR, "dialog"), "the native Space editor to dismiss")

    def retained(token):
        driver.present(PAGE, "document web")
        if (
            driver.text(DRAFT) != DRAFT_TEXT
            or server.loads["personal"] != [token]
            or server.requests.count("/personal") != 1
        ):
            raise RuntimeError("The Space editor interrupted or replaced the original Chromium page.")

    def close_browser():
        roles = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(roles)
        driver.stop()

    driver.launch()
    driver.present(PAGE, "document web")
    driver.click("Set fixture draft", "button")
    driver.wait(lambda: driver.text(DRAFT) == DRAFT_TEXT, "the loopback page's live draft")
    (token,) = server.loads["personal"]
    start_name = space()["name"]
    work_style = identity_style(work)
    report["left_editor_bounds"] = open_editor(start_name)
    driver.capture("space-identity-left")
    checks.append("identity-native-selection-modal-and-left-anchor")
    edited_name = "study"
    driver.edit(NAME, edited_name)
    driver.wait(lambda: space()["name"] == edited_name, "the new Space name to autosave")
    checks.append("identity-name-autosave")

    press("Theme")
    selected("Theme")
    before = workspace.read_bytes()
    start = time.monotonic()
    press("Dark")
    if workspace.read_bytes() != before:
        raise RuntimeError("The appearance edit wrote synchronously instead of waiting for the debounce.")
    selected("Dark")
    driver.wait(lambda: appearance() == "dark", "debounced Dark persistence while the editor is still open")
    elapsed = time.monotonic() - start
    if elapsed < DEBOUNCE_SECONDS * 0.8 or not driver.find(EDITOR, "dialog"):
        raise RuntimeError("The delayed appearance write was early or dismissed the editor.")
    report["observed_dark_save_ms"] = round(elapsed * 1000)
    driver.capture("space-appearance")
    close_editor()
    retained(token)
    checks.append("live-dark-preview-and-debounced-durable-save")

    open_editor(edited_name)
    press("Theme")
    driver.wait_for_active_window()
    before = workspace.read_bytes()
    start = time.monotonic()
    press("Light")
    if workspace.read_bytes() != before:
        raise RuntimeError("The Light draft was already written before the immediate Escape request.")
    driver.input("key", "Escape")
    report["escape_ack_ms"] = round((time.monotonic() - start) * 1000)
    driver.wait(lambda: not driver.find(EDITOR, "dialog"), "the immediate Escape to dismiss the editor")
    dismiss_time = time.monotonic() - start
    report["escape_dismiss_ms"] = round(dismiss_time * 1000)
    report["escape_dismissed_before_debounce"] = dismiss_time < DEBOUNCE_SECONDS
    driver.wait(lambda: appearance() == "light", "Escape to flush the new Light appearance")
    retained(token)
    open_editor(edited_name)
    press("Theme")
    selected("Light")
    driver.capture("space-editor")
    checks.append("escape-retains-light-appearance-and-live-document")

    press("Identity")
    driver.edit(NAME, " ")
    driver.present("A blank name keeps the saved name.")
    close_editor()
    if space()["name"] != edited_name:
        raise RuntimeError("A blank name changed the saved Space identity.")
    open_editor(edited_name)
    press("Theme")
    before = workspace.read_bytes()
    driver.edit("Space tint", "x")
    driver.present("Enter a color in #RRGGBB format. The last valid color is kept.")
    close_editor()
    if workspace.read_bytes() != before or space()["themeColor"] != SEED_TINT:
        raise RuntimeError("An invalid tint overwrote the previous valid style.")
    retained(token)
    checks.append("blank-name-and-invalid-tint-preserve-saved-values")

    open_editor(edited_name)
    press("Theme")
    for action, hue, third in (("Dusk", 0.74, False), ("Add Color", 0.74, True), ("Ember", 0.98, True)):
        press(action)
        if action != "Add Color":
            selected(action)
        expected_gradient = {"hue": hue, "spread": 1 / 3, "hasThirdColor": third}
        driver.wait(
            lambda expected=expected_gradient: space()["theme"].get("gradient") == expected,
            f"{action} to save the projected gradient",
        )
        if space().get("themeColor"):
            raise RuntimeError("Selecting a gradient retained a solid tint.")
    close_editor()
    retained(token)
    open_editor(edited_name)
    press("Theme")
    selected("Ember")
    press("Remove Color")
    driver.wait(
        lambda: space()["theme"].get("gradient") == {"hue": 0.98, "spread": 1 / 3, "hasThirdColor": False},
        "Remove Color to preserve the primary and spread",
    )
    press("Sand")
    close_editor()
    if space().get("themeColor") != SEED_TINT or space()["theme"].get("gradient"):
        raise RuntimeError("Returning to a solid tint retained a gradient.")
    retained(token)
    checks.append("gradient-presets-color-count-and-reopen")

    open_editor(edited_name)
    press("Theme")
    before = workspace.read_bytes()
    backup = workspace.with_suffix(".fixture-backup")
    workspace.rename(backup)
    try:
        workspace.mkdir()
        press("Blue")
        driver.wait(
            lambda: next(
                (
                    node.get_name()
                    for node in nodes(driver.present(EDITOR, "dialog"))
                    if node.get_name()
                    and node.get_state_set().contains(atspi.StateType.SHOWING)
                    and (
                        "could not save" in node.get_name().lower()
                        or node.get_name() == "Invalid workspace data or action."
                        or node.get_name() == "Could not read or save the workspace."
                    )
                ),
                None,
            ),
            "the denied write's accessible editor error",
        )
        driver.present(EDITOR, "dialog")
        selected("Blue")
        if backup.read_bytes() != before:
            raise RuntimeError("The denied save changed the original Workspace bytes.")
        driver.capture("reopen-last-blocked")
    finally:
        if workspace.is_dir():
            workspace.rmdir()
        backup.rename(workspace)
    close_editor()
    driver.wait(
        lambda: space()["themeColor"] == "#6276B8", "Escape to retry the retained Blue draft without a new edit"
    )
    retained(token)
    checks.append("denied-atomic-save-and-escape-retry-retain-draft")

    if native_pointer:
        marker = bounds(driver.present(PROBE, "button"))
        frame = bounds(driver.present("Aven", "frame"))
        x, y, width, height = marker
        frame_x, frame_y, frame_width, frame_height = frame
        if (
            min(width, height) <= 0
            or not frame_x <= x < x + width <= frame_x + frame_width
            or not frame_y <= y < y + height <= frame_y + frame_height
        ):
            raise RuntimeError("The trusted pointer probe was outside the owned frame.")
        report["pointer_guard"] = {"frame": frame, "probe": marker, "browser_pid": driver.pid}
        driver.capture("workspace")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        control = driver.wait(
            lambda: counts if sum((counts := pointer_witnesses(server, token)).values()) >= 3 else None,
            "the ordinary trusted pointer down, up, and click",
        )
        events = {key.split("/", 1)[0] for key in control}
        points = {key.split("/", 1)[1] for key in control}
        if events != set(POINTER_EVENTS) or len(points) != 1 or set(control.values()) != {1}:
            raise RuntimeError(f"The uncovered probe did not receive one trusted gesture at one point: {control!r}")
        panel = open_editor(edited_name)
        panel_x, panel_y, panel_w, panel_h = panel
        if not (x >= panel_x + panel_w or panel_x >= x + width or y >= panel_y + panel_h or panel_y >= y + height):
            raise RuntimeError("The Space editor overlaps the guarded exterior pointer probe.")
        report["pointer_guard"]["editor"] = panel
        driver.capture("page-actions-outside")
        driver.wait_for_active_window()
        before = workspace.read_bytes()
        start = time.monotonic()
        press("Star")
        if workspace.read_bytes() != before:
            raise RuntimeError("The Star draft was written before the immediate exterior click request.")
        driver.input("page-actions-exterior", [])
        driver.wait(lambda: not driver.find(EDITOR, "dialog"), "outside click to dismiss the native Space editor")
        report["outside_dismiss_ms"] = round((time.monotonic() - start) * 1000)
        driver.wait(lambda: space()["symbol"] == "star.fill", "outside dismissal to flush the Star draft")
        retained(token)
        driver.capture("space-identity-footer")
        if pointer_witnesses(server, token) != control:
            raise RuntimeError("The outside click passed through the editor to the original Chromium page.")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        driver.wait(lambda: pointer_witnesses(server, token) == control + control, "the same exposed point to recover")
        retained(token)
        report["pointer_css_point"] = next(iter(points))
        checks.append("trusted-same-point-outside-flush-and-click-through-suppression")

    driver.shortcut("s", "ctrl", "shift")
    driver.wait(
        lambda: (
            (item := button("Space Settings")) and bounds(item)[0] > bounds(driver.present("Aven", "frame"))[2] // 2
        ),
        "the Space editor anchor to move to the right dock",
    )
    if native_resize:
        driver.capture("title-bar-right")
        driver.wait_for_active_window()
        driver.input("page-actions-resize", [])
        driver.wait(lambda: 560 <= bounds(driver.present("Aven", "frame"))[2] <= 590, "the owned narrow window")
    report["right_editor_bounds"] = open_editor(edited_name, right=True)
    press("Theme")
    selected("Light")
    driver.capture("space-identity-right-custom")
    press("Dark")
    driver.select_space(2, work)
    driver.wait(lambda: not driver.find(EDITOR, "dialog"), "switching Spaces to dismiss the original editor")
    driver.present(PAGES["work"][0], "document web")
    if appearance() != "dark" or identity_style(work) != work_style:
        raise RuntimeError("Space switching dropped the original Dark draft or edited the other Space.")
    driver.select_space(1, personal)
    retained(token)
    checks.append(
        "right-narrow-editor-and-exact-space-switch" if native_resize else "right-editor-and-exact-space-switch"
    )

    expected = identity_style(personal)
    if expected["theme"].get("grain") != 0.2 or expected["theme"].get("opacity") != 0.55:
        raise RuntimeError("Changing identity and tint lost an existing material override.")
    close_browser()
    driver.launch()
    driver.present(PAGE, "document web")
    if (
        identity_style(personal) != expected
        or identity_style(work) != work_style
        or saved()["selectedSpaceID"] != personal
        or len(server.loads["personal"]) != 2
        or server.loads["personal"][0] != token
    ):
        raise RuntimeError("Relaunch failed to restore the exact saved Space or unrelated Space values.")
    open_editor(edited_name, right=True)
    press("Theme")
    selected("Dark")
    selected("Blue")
    close_editor()
    close_browser()
    checks.extend(("exact-space-style-through-clean-relaunch", "all-owned-processes-exited"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--native-pointer", action="store_true", help="use the guarded exterior-target.json relay")
    parser.add_argument("--native-resize", action="store_true", help="use the guarded resize-target.json relay")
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
            tempfile.TemporaryDirectory(prefix="aven-space-editor-") as directory,
            editor_pages() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            origin = origin_for(server)
            seed = seed_editor(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(
                    driver,
                    atspi,
                    server,
                    seed,
                    report,
                    native_pointer=options.native_pointer,
                    native_resize=options.native_resize,
                )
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
