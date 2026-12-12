"""Exercise the Linux Views shell through AT-SPI and an isolated HTTP fixture."""

import argparse
import hashlib
import json
import os
import platform
import sqlite3
import subprocess
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, GLib  # noqa: E402 -- Require the AT-SPI 2.0 typelib before loading it.

PAGES = {
    "/": b"""<!doctype html><title>Aven Draft Fixture</title><label>Draft <input id=draft></label>
<script>
addEventListener('beforeunload', e => { if (draft.value) { e.preventDefault(); e.returnValue = ''; } });
</script>""",
    "/report": b"<!doctype html><title>Aven Report Fixture</title><h1>Report</h1>",
    "/recent-work": b"<!doctype html><title>Aven Work Fixture</title><label>Work draft <input></label>",
    "/notes": b"<!doctype html><title>Aven Notes Fixture</title><h1>Notes</h1>",
    "/split-left": b"""<!doctype html><title>Aven Split Left</title>
<style>body { background: #f3e9d9; font: 17px sans-serif; }</style>
<h1>Left pane</h1><label>Left draft <input></label>""",
    "/split-right": b"""<!doctype html><title>Aven Split Right</title>
<style>body { background: #dfedf4; font: 17px sans-serif; }</style>
<h1>Right pane</h1><label>Right draft <input></label>""",
    "/quick-source": b"""<!doctype html><title>Aven Quick Source</title>
<style>body { background: #dfedf4; font: 18px sans-serif; } a { display: block; width: max-content; padding: 14px; }</style>
<h1>Source page</h1><label>Source draft <input></label>
<a href='/quick-target'>Preview this link</a>
<a href='/quick-promotion-start'>Preview for promotion</a>
<a href='/route'>Preview redirect</a>
<a id=assigned href='/must-not-reach'>Preview assigned link</a>
<script>assigned.href = 'http://localhost:' + location.port + '/must-not-reach';</script>""",
    "/settings-source?mode=full": b"""<!doctype html><title>Aven Settings Source</title>
<style>body { background: #dfedf4; font: 18px sans-serif; } a { display: block; width: max-content; padding: 14px; }</style>
<h1>Settings fixture</h1><label>Settings draft <input></label>
<a href='/quick-target'>Preview settings link</a>
<a id=assigned href='/must-not-reach'>Preview assigned settings link</a>
<script>assigned.href = 'http://localhost:' + location.port + '/must-not-reach';</script>""",
    "/wp": b"""<!doctype html><title>Aven Website Profiles Source</title>
<h1>Website Profiles fixture</h1><label>Website Profiles draft <input id=draft></label>
<button onclick="draft.value = 'kept through website profiles'">Set website draft</button>""",
    "/wp-route-source": b"""<!doctype html><title>Aven Website Profile Route Source</title>
<h1>Website Profile route fixture</h1><label>Website Profiles draft <input id=draft></label>
<button onclick="draft.value = 'kept through website profiles'">Set website draft</button>
<button onclick="navigate()">Attempt redirected navigation</button>
<p id=progress></p><script>
let attempts = 0;
async function navigate() {
  attempts += 1;
  await fetch('/wp-route-attempt?sequence=' + attempts);
  progress.textContent = 'Navigation attempt ' + attempts;
  location.assign('/wp-route-redirect');
}
</script>""",
    "/wp-route-seed": b"""<!doctype html><title>Aven Website Profile Context Seed</title>
<p id=state></p><script>
document.cookie = 'aven_rule_context=work; Path=/';
state.textContent = document.cookie.includes('aven_rule_context=work') ? 'Work context marker stored' : 'Missing marker';
</script>""",
    "/gs": b"""<!doctype html><title>Aven Glance Source</title>
<label>Glance parent draft <input id=draft></label>
<button onclick="draft.value = 'kept in parent'">Set parent draft</button>
<script>document.cookie = 'aven_glance_context=work; Path=/';</script>""",
    "/gp": b"""<!doctype html><title>Aven Glance Protected</title>
<label>Glance draft <input id=draft></label><p id=profile></p>
<button onclick="draft.value = 'kept in glance'">Set Glance draft</button>
<script>
profile.textContent = document.cookie.includes('aven_glance_context=work') ? 'Work cookie retained' : 'Work cookie missing';
addEventListener('beforeunload', e => { if (draft.value) { e.preventDefault(); e.returnValue = ''; } });
</script>""",
    "/gb": b"<!doctype html><title>Unexpected Glance request</title>",
    "/wp-route-target": b"""<!doctype html><title>Aven Website Profile Route Target</title>
<h1>Website Profile destination</h1>""",
    "/quick-target": b"""<!doctype html><title>Aven Quick Target</title>
<style>body { background: #f3e9d9; font: 18px sans-serif; }</style>
<h1>Preview page</h1><label>Preview draft <input id=draft></label>
<script>
addEventListener('beforeunload', e => { if (draft.value) { e.preventDefault(); e.returnValue = ''; } });
</script>""",
    "/quick-promotion-start": b"""<!doctype html><title>Aven Preview Start</title>
<a href='/quick-promotion-form'>Continue to a form</a>""",
    "/quick-promotion-form": b"""<!doctype html><title>Aven Preview Draft</title>
<label>Promotion draft <input id=draft></label>
<script>addEventListener('beforeunload', e => { if (draft.value) { e.preventDefault(); e.returnValue = ''; } });</script>""",
    "/downloads": b"""<!doctype html><title>Aven Downloads Fixture</title>
<label>Draft <input></label><a href='/attachment'>Download fixture</a>
<a href='/slow-attachment'>Download slow fixture</a>""",
    "/find": b"""<!doctype html><title>Aven Find Fixture</title>
<label>Draft <input></label><p>nebula cloud</p><p>nebula star</p><p>nebula dust</p>
<p>telescope</p>""",
    "/page-actions": b"""<!doctype html><title>Aven Page Actions Fixture</title>
<label>Page draft <input id=draft></label>
<button onclick="draft.value='kept through zoom'">Set zoom draft</button>
<label>Page viewport <input id=viewport readonly></label>
<label>Outside count <input id=count value=0 readonly></label>
<div style="position:fixed;left:8px;top:40%;width:150px;height:60px"
     onclick="count.value=Number(count.value)+1">Outside target</div>
<a href="/page-actions-slow">Navigate slowly</a>
<a href="/page-actions-fail">Failed document</a>
<script>
const widthField = document.getElementById('viewport');
function report() {
  widthField.value = window.innerWidth;
  fetch('/page-actions-width?' + window.innerWidth);
}
addEventListener('resize', report); report();
</script>""",
    "/storage": b"""<!doctype html><title>Aven Profile Storage</title>
<button onclick="saveMarker('Personal')">Save Personal marker</button>
<p id=state></p><script>
function saveMarker(marker) {
    localStorage.setItem('marker', marker);
    document.cookie = 'marker=' + marker + '; Max-Age=3600; Path=/';
    location.reload();
}
state.textContent = 'Storage: ' + (localStorage.getItem('marker') || 'empty') + ', cookie: '
    + (document.cookie.split('; ').find(cookie => cookie.startsWith('marker='))?.slice(7) || 'empty');
</script>""",
    "/work-storage": b"""<!doctype html><title>Aven Work Storage</title>
<button onclick="localStorage.setItem('marker', 'Work');
document.cookie = 'marker=Work; Max-Age=3600; Path=/'; location.reload()">Save Work marker</button>
<p id=state></p><script>
state.textContent = 'Work storage: ' + (localStorage.getItem('marker') || 'empty') + ', cookie: '
    + (document.cookie.split('; ').find(cookie => cookie.startsWith('marker='))?.slice(7) || 'empty');
</script>""",
    "/profile-link": b"""<!doctype html><title>Aven Link Fixture</title>
<a href='/route'>Follow Profile Link</a>""",
    "/must-not-reach": b"<!doctype html><title>Blocked Request Reached</title>",
    "/allowed-profile": b"<!doctype html><title>Assigned Profile Loaded</title>",
    "/regular-private-fixture": b"""<!doctype html><title>Aven Regular Private Control</title>
<h1>Regular test page</h1><label>Regular draft <input></label>
<script>
document.cookie = 'aven_regular_private_control=yes; Max-Age=3600; Path=/';
localStorage.setItem('aven_regular_private_control', 'yes');
</script>""",
    "/aven-private-draft-sentinel": b"""<!doctype html><title>Aven Private Draft</title>
<h1>Private test page</h1><p id=state></p><label>Private draft <input id=draft></label>
<button onclick="saveMarker()">Set private site data</button>
<a href="/must-not-reach" target="_blank">Open forbidden private popup</a>
<a href="mailto:aven-private-fixture@example.invalid">Open external protocol</a>
<a href="/aven-private-fixture-attachment">Download private fixture</a>
<script>
function showMarker() {
  const cookie = document.cookie.includes('aven_private_cookie_sentinel=present');
  const storage = localStorage.getItem('aven_private_storage_sentinel') === 'present';
  const regular = document.cookie.includes('aven_regular_private_control=yes')
    || localStorage.getItem('aven_regular_private_control') === 'yes';
  state.textContent = 'Private data: ' + (cookie && storage ? 'present' : 'empty')
    + ', regular data: ' + (regular ? 'present' : 'empty');
}
function saveMarker() {
  document.cookie = 'aven_private_cookie_sentinel=present; Max-Age=3600; Path=/';
  localStorage.setItem('aven_private_storage_sentinel', 'present');
  showMarker();
}
showMarker();
addEventListener('beforeunload', e => { if (draft.value) { e.preventDefault(); e.returnValue = ''; } });
</script>""",
    "/aven-private-second-sentinel": b"<!doctype html><title>Aven Private Second</title><h1>Second private page</h1>",
}
ATTACHMENT = b"Aven Chromium download fixture\n"
SLOW_CHUNK = b"A" * 65536
SLOW_CHUNKS = 512


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.visited.append(self.path)
        if self.path.startswith("/page-actions-width?"):
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/page-actions-slow":
            self.server.page_actions_release.wait(12)
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/page-actions-fail":
            self.close_connection = True
            return
        if self.path.startswith("/wp-route-"):
            self.server.profile_requests.append((self.path, self.headers.get("Cookie", "")))
            if self.path.startswith("/wp-route-attempt?"):
                self.send_response(204)
                self.end_headers()
                return
            if self.path == "/wp-route-redirect":
                self.send_response(302)
                self.send_header("Location", f"http://localhost:{self.server.server_port}/wp-route-target")
                self.end_headers()
                return
        if getattr(self.server, "archive_workspace", None) and self.path == "/work-storage":
            contents = json.loads(self.server.archive_workspace.read_text(encoding="utf-8"))
            selected = next((space for space in contents["spaces"] if space["id"] == contents["selectedSpaceID"]), {})
            self.server.archive_requests.append((selected.get("selectedTabID"), len(contents.get("archivedTabs", []))))
        if self.path in {"/attachment", "/aven-private-fixture-attachment"}:
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="aven-fixture.txt"')
            self.send_header("Content-Length", str(len(ATTACHMENT)))
            self.end_headers()
            self.wfile.write(ATTACHMENT)
            return
        if self.path == "/slow-attachment":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="aven-slow.txt"')
            self.send_header("Content-Length", str(len(SLOW_CHUNK) * SLOW_CHUNKS))
            self.end_headers()
            try:
                for _ in range(SLOW_CHUNKS):
                    self.wfile.write(SLOW_CHUNK)
                    time.sleep(0.05)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if self.path == "/route":
            self.send_response(302)
            self.send_header("Location", f"http://localhost:{self.server.server_port}/must-not-reach")
            self.end_headers()
            return
        content = PAGES.get(self.path)
        if content is None:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *_args):
        pass


def nodes(root, depth=0):
    if not root or depth > 28:
        return
    try:
        yield root
        for index in range(root.get_child_count()):
            yield from nodes(root.get_child_at_index(index), depth + 1)
    except (RuntimeError, TypeError, AttributeError):
        return


class Driver:
    def __init__(self, executable, data, origin, results, visited):
        self.executable = executable
        self.data = data
        self.origin = origin
        self.results = results
        self.visited = visited
        self.unit = None
        self.pid = None
        self.frame_scope = None
        self.input_sequence = 0
        self.input_path = Path(results.name).parent / "input.json"
        self.ack_path = self.input_path.with_name("input-ack")

    def unit_state(self):
        return subprocess.check_output(
            ["systemctl", "--user", "show", "--property=ActiveState", "--value", self.unit],
            text=True,
        ).strip()

    def wait(self, check, description, timeout=10):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            state = self.unit_state()
            if state not in {"active", "activating"}:
                raise RuntimeError(f"Aven exited during {description}: {state}")
            try:
                result = check()
            except GLib.Error:
                result = None  # Chromium can replace accessible nodes between D-Bus calls.
            if result:
                return result
            time.sleep(0.05)
        raise RuntimeError(f"Timed out waiting for {description}")

    def showing_nodes(self):
        desktop = Atspi.get_desktop(0)
        for index in range(desktop.get_child_count()):
            application = desktop.get_child_at_index(index)
            if not application or not self.is_test_process(application.get_process_id()):
                continue
            root = application
            if self.frame_scope:
                root = next(
                    (
                        item
                        for item in nodes(application)
                        if item.get_name() == self.frame_scope and item.get_role_name() == "frame"
                    ),
                    None,
                )
            for item in nodes(root):
                if item.get_state_set().contains(Atspi.StateType.SHOWING):
                    yield item

    def find(self, name, role=None):
        return next(
            (
                item
                for item in self.showing_nodes()
                if item.get_name() == name and (not role or item.get_role_name() == role)
            ),
            None,
        )

    def count_prefix(self, text):
        return sum(
            item.get_role_name() == "button" and " ".join(item.get_name().split()).startswith(text)
            for item in self.showing_nodes()
        )

    def is_test_process(self, pid):
        if pid == self.pid:
            return True
        try:
            command_line = Path(f"/proc/{pid}/cmdline").read_bytes()
            environment = Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
        except OSError:
            return False
        return b"AvenPrototype" in command_line and os.fsencode(f"XDG_DATA_HOME={self.data}") in environment

    def present(self, name, role=None):
        return self.wait(lambda: self.find(name, role), name)

    def click(self, name, role=None):
        action = self.present(name, role).get_action_iface()
        if not action or not action.do_action(0):
            raise RuntimeError(f"Could not activate {name}")

    def pointer(self, name, role, *, shift=False, outside=False, activate=False):
        item = self.present(name, role)
        frame = self.present("Aven", "frame")
        bounds = item.get_component_iface().get_extents(Atspi.CoordType.SCREEN)
        window = frame.get_component_iface().get_extents(Atspi.CoordType.SCREEN)
        x, y = bounds.x + bounds.width // 2, bounds.y + bounds.height // 2
        if activate:
            x = window.x + window.width // 2
            y = window.y + min(window.height // 3, 160)
        elif outside:
            x = window.x + window.width - 30
            y = window.y + 120
            if bounds.x <= x < bounds.x + bounds.width:
                raise RuntimeError("The fixture outside click would land in the overlay")
        else:
            # GNOME can expose link text fragments offset within the top-level window.
            y += 32
        if (
            bounds.width <= 0
            or bounds.height <= 0
            or not window.x <= x < window.x + window.width
            or not window.y <= y < window.y + window.height
        ):
            raise RuntimeError(f"{name} does not have safe screen coordinates inside the disposable window")
        if not activate:
            self.wait_for_active_window()
        self.input("click", [x, y, shift])

    def edit(self, name, value):
        self.focus(name, "entry")
        for _ in range(3):
            self.wait_for_active_window()
            self.input("edit", value)
            try:
                self.wait(lambda: self.text(name) == value, f"{name}={value!r}", timeout=8)
                return
            except RuntimeError:
                pass
        raise RuntimeError(f"Expected {name}={value!r}. Actual value: {self.text(name)!r}")

    def focus(self, name, role=None):
        item = self.present(name, role)
        if not item.get_component_iface().grab_focus():
            raise RuntimeError(f"Could not focus {name}")
        self.wait(lambda: item.get_state_set().contains(Atspi.StateType.FOCUSED), f"{name} focus")

    def text(self, name):
        item = self.find(name, "entry")
        return Atspi.Text.get_text(item, 0, -1) if item else None

    def split_documents(self, first_title, second_title, *, stacked):
        def arranged():
            first = self.find(first_title, "document web")
            second = self.find(second_title, "document web")
            if not first or not second:
                return False
            a, b = (item.get_component_iface().get_extents(Atspi.CoordType.WINDOW) for item in (first, second))
            if min(a.width, a.height, b.width, b.height) <= 0:
                return False
            if stacked:
                return a.y + a.height <= b.y and a.x == b.x
            return a.x + a.width <= b.x and a.y == b.y

        self.wait(arranged, "two separately sized Chromium documents")

    def split_grid(self, titles):
        def arranged():
            panes = [
                item.get_component_iface().get_extents(Atspi.CoordType.WINDOW)
                for item in self.showing_nodes()
                if item.get_role_name() == "document web" and item.get_name() in titles
            ]
            if len(panes) != 4:
                return False
            a, b, c, d = sorted(panes, key=lambda pane: (pane.y, pane.x))
            return (
                min(min(pane.width, pane.height) for pane in panes) > 0
                and a.y == b.y
                and c.y == d.y
                and a.x == c.x
                and b.x == d.x
                and a.x + a.width < b.x
                and a.y + a.height < c.y
            )

        self.wait(arranged, "four separately sized Chromium documents")

    def key(self, key, *, window=None):
        self.wait_for_active_window(window)
        self.input("key", key)

    def shortcut(self, key, *modifiers):
        self.wait_for_active_window()
        self.input("shortcut", [modifiers, key])

    def hold(self, modifier, pressed):
        self.wait_for_active_window()
        self.input("hold", [modifier, pressed])

    def wait_for_active_window(self, name=None, *, timeout=10):
        name = name or self.frame_scope or "Aven"

        def active():
            frame = self.find(name, "frame")
            return frame and frame.get_state_set().contains(Atspi.StateType.ACTIVE)

        self.wait(active, f"the isolated {name} window to be active", timeout=timeout)

    def input(self, operation, value):
        # GNOME Wayland blocks synthetic AT-SPI keyboard events. The Parallels
        # host forwards real virtual keyboard input and acknowledges the event.
        self.input_sequence += 1
        sequence = str(self.input_sequence)
        temporary = self.input_path.with_suffix(".tmp")
        temporary.write_text(json.dumps([sequence, operation, value]), encoding="utf-8")
        temporary.replace(self.input_path)

        def acknowledged():
            try:
                return self.ack_path.read_text(encoding="utf-8") == sequence
            except FileNotFoundError:
                return False

        self.wait(acknowledged, f"Parallels input acknowledgment {sequence}", timeout=20)

    def launch(self, url=None, *, switches=()):
        args = [str(self.executable), "--ozone-platform=wayland", "--force-renderer-accessibility"]
        args.extend(switches)
        if url:
            args.append(url)
        self.unit = f"aven-workspace-e2e-{uuid.uuid4().hex}"
        subprocess.run(
            [
                "systemd-run",
                "--user",
                "--quiet",
                f"--unit={self.unit}",
                f"--working-directory={self.executable.parent}",
                f"--setenv=XDG_DATA_HOME={self.data}",
                *(
                    f"--setenv={key}={os.environ[key]}"
                    for key in (
                        "XDG_RUNTIME_DIR",
                        "WAYLAND_DISPLAY",
                        "DBUS_SESSION_BUS_ADDRESS",
                        "LD_LIBRARY_PATH",
                        "CHROME_DEVEL_SANDBOX",
                    )
                    if key in os.environ
                ),
                *args,
            ],
            check=True,
        )
        self.pid = int(
            subprocess.check_output(
                ["systemctl", "--user", "show", "--property=MainPID", "--value", self.unit],
                text=True,
            )
        )
        self.wait_for_active_window()

    def workspace(self):
        path = self.data / "AvenPrototype" / "Workspace.json"
        return json.loads(path.read_text(encoding="utf-8"))

    def storage_files(self):
        root = self.data / "AvenPrototype"
        return sorted(
            str(path.relative_to(root))
            for path in root.rglob("*")
            if path.name in {"Cookies", "leveldb", "Preferences"}
        )

    def create(self, kind, name, menu_name=None):
        self.click("Create New")
        self.click(menu_name or f"New {kind}", "menu item")
        self.edit(f"{kind} name", name)
        self.click("Save")

    def open(self, path, title, origin=None):
        self.click("New Tab", "button")
        self.edit("Search or Enter URL", (origin or self.origin) + path)
        self.submit_address()
        self.present(title, "document web")

    def submit_address(self):
        field = self.present("Search or Enter URL", "entry")
        for _ in range(2):
            self.key("Return")
            try:
                self.wait(
                    lambda: not self.find("Search or Enter URL", "entry"),
                    "the command bar to accept its destination",
                    timeout=2,
                )
                return
            except RuntimeError:
                if not field.get_state_set().contains(Atspi.StateType.FOCUSED):
                    raise
        self.capture("command-submit-timeout")
        raise RuntimeError("The command bar did not accept its destination")

    def close(self):
        self.click("Close window", "button")
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            state = self.unit_state()
            if state == "inactive":
                self.stop()
                return
            if state == "failed":
                raise RuntimeError("Aven exited unsuccessfully")
            time.sleep(0.1)
        raise RuntimeError("Aven did not exit after its window closed")

    def capture(self, name):
        self.input("capture", name)

    def maximize(self):
        if self.find("Restore window", "button") is None:
            self.click("Maximize", "button")
            self.present("Restore window", "button")

    def edit_space(self):
        self.click("Create New")
        self.click("Edit Space", "menu item")
        self.click("Theme", "button")
        self.present("Automatic, selected", "button")
        self.click("Identity", "button")
        self.edit("Space name", "Cancelled Name")
        self.key("Escape")
        self.present("Work, current Space", "button")
        self.click("Create New")
        self.click("Edit Space", "menu item")
        self.wait(lambda: self.text("Space name") == "Work", "the original Space name after cancellation")
        self.edit("Space name", "Research")
        self.edit("Space symbol", "globe")
        self.click("Theme", "button")
        self.edit("Space tint", "bad tint")
        self.click("Save", "button")
        self.present("Enter a name, symbol, and valid #RRGGBB tint.")
        self.wait(lambda: self.text("Space name") == "Research", "the invalid draft to stay open")
        self.edit("Space tint", "#5884B4")
        self.edit("Solid tint opacity", "60")
        self.click("Light", "button")
        self.present("Light, selected", "button")
        self.capture("space-editor")
        self.click("Save", "button")
        self.present("Research, current Space", "button")
        self.capture("space-appearance")

    def select_command_result(self, query, title, action):
        self.click("New Tab", "button")
        self.edit("Search or Enter URL", query)
        row = f"{title}  ·  {action}"
        self.present(row, "button")
        self.key("Down")
        self.present(row + ", selected", "button")
        self.key("Up")
        self.present(row, "button")
        self.click(row, "button")

    def stop(self):
        if self.unit:
            if self.unit_state() in {"active", "activating", "deactivating"}:
                subprocess.run(["systemctl", "--user", "stop", self.unit], check=False)
            subprocess.run(
                ["journalctl", "--user", "--unit", self.unit, "--no-pager"],
                stdout=self.results,
                stderr=subprocess.STDOUT,
                check=False,
            )
            self.unit = self.pid = None


def exercise(driver):
    driver.launch(driver.origin + "/")
    driver.present("Aven Draft Fixture", "document web")
    driver.create("Space", "Work")
    driver.present("Work, current Space", "button")
    driver.maximize()
    driver.capture("empty")
    driver.open("/report", "Aven Report Fixture")
    driver.create("Folder", "Reports")
    driver.click("Options for Aven Report Fixture", "button")
    driver.click("Move to Reports", "menu item")
    driver.present("Reports, expanded folder", "button")
    driver.click("Reports, expanded folder", "button")
    driver.present("Reports, collapsed folder", "button")
    driver.click("Reports, collapsed folder", "button")
    driver.present("Aven Report Fixture, selected", "button")
    driver.open("/notes", "Aven Notes Fixture")
    driver.select_command_result("report", "Aven Report Fixture", "Switch to Tab")
    driver.present("Aven Report Fixture", "document web")
    driver.click("Close Tab Aven Notes Fixture", "button")
    driver.wait(
        lambda: driver.workspace().get("archivedTabs"),
        "the closed Notes tab to reach the Swift archive",
    )
    driver.select_command_result("notes", "Aven Notes Fixture", "Closed Tab")
    driver.present("Aven Notes Fixture", "document web")
    driver.shortcut("1", "ctrl")
    driver.present("Aven Report Fixture", "document web")
    driver.shortcut("9", "ctrl")
    driver.present("Aven Notes Fixture", "document web")
    driver.shortcut("1", "ctrl")
    driver.present("Aven Report Fixture", "document web")
    driver.capture("workspace")
    driver.edit_space()
    driver.shortcut("1", "ctrl", "shift")
    driver.present("Aven Draft Fixture", "document web")
    driver.click("Options for Aven Draft Fixture", "button")
    driver.click("Make Essential", "menu item")
    driver.present("Aven Draft Fixture, selected Essential", "button")
    driver.edit("Draft", "draft kept between spaces")
    driver.shortcut("2", "ctrl", "shift")
    driver.present("Aven Report Fixture", "document web")
    driver.click("Personal", "button")
    driver.wait(lambda: driver.text("Draft") == "draft kept between spaces", "the live draft to survive a Space switch")

    driver.click("Close window", "button")
    driver.present("Stay on Page", "button")
    driver.capture("unload")
    driver.click("Stay on Page", "button")
    driver.wait(lambda: driver.text("Draft") == "draft kept between spaces", "the live draft to survive close veto")
    driver.click("New Tab", "button")
    driver.present("Search or Enter URL", "entry")
    driver.capture("command")
    driver.key("Escape")
    driver.edit("Draft", "")
    before = driver.workspace()
    driver.close()

    driver.launch()
    driver.present("Aven Draft Fixture", "document web")
    driver.present("Aven Draft Fixture, selected Essential", "button")
    driver.shortcut("2", "ctrl", "shift")
    driver.present("Research, current Space", "button")
    driver.present("Aven Report Fixture", "document web")
    driver.present("Reports, expanded folder", "button")
    driver.click("Create New")
    driver.click("Edit Space", "menu item")
    driver.click("Theme", "button")
    driver.present("Light, selected", "button")
    if driver.text("Space tint") != "#5884B4" or driver.text("Solid tint opacity") != "60":
        raise RuntimeError("The Space editor did not restore the saved tint and opacity")
    driver.click("Cancel", "button")
    after = driver.workspace()

    def identity(workspace):
        return {space["name"]: (space["id"], [tab["id"] for tab in space["tabs"]]) for space in workspace["spaces"]}

    if identity(after) != identity(before):
        raise RuntimeError("Workspace Space or tab identity changed across restart")
    if after.get("archivedTabs", []) != before.get("archivedTabs", []):
        raise RuntimeError("Window close archived open tabs")
    style = next(space for space in after["spaces"] if space["name"] == "Research")
    if style["symbol"] != "globe" or style["theme"] != {"appearance": "light", "opacity": 0.6}:
        raise RuntimeError("Space identity and appearance were not persisted atomically")
    driver.close()
    return [
        "space-switch-live-draft",
        "beforeunload-veto",
        "folder",
        "essential",
        "ranked-open-tab-switch",
        "ranked-archived-tab-navigation",
        "space-editor-validation-and-relaunch",
        "numbered-tab-and-space-shortcuts",
        "relaunch-identity",
    ]


def exercise_profiles(driver):
    driver.launch(driver.origin + "/storage")
    driver.present("Aven Profile Storage", "document web")
    driver.present("Storage: empty, cookie: empty")
    driver.click("Save Personal marker")
    driver.present("Storage: Personal, cookie: Personal")
    driver.create("Profile", "Work")
    driver.create("Space", "Project", "New Space in Work")
    driver.present("Project, current Space", "button")
    driver.open("/work-storage", "Aven Work Storage")
    driver.present("Work storage: empty, cookie: empty")
    driver.click("Save Work marker")
    driver.present("Work storage: Work, cookie: Work")
    driver.create("Space", "Design", "New Space in Work")
    driver.open("/work-storage", "Aven Work Storage")
    driver.present("Work storage: Work, cookie: Work")
    driver.click("Personal", "button")
    driver.present("Storage: Personal, cookie: Personal")
    driver.open("/profile-link", "Aven Link Fixture")
    before = driver.workspace()
    work = next(profile["id"] for profile in before["profiles"] if profile["name"] == "Work")
    driver.close()

    before["websiteProfiles"] = {"localhost": work}
    path = driver.data / "AvenPrototype" / "Workspace.json"
    path.write_text(json.dumps(before), encoding="utf-8")
    driver.launch()
    driver.present("Aven Link Fixture", "document web")
    driver.click("Follow Profile Link", "link")
    driver.present("This address requires a different profile.")
    driver.present("Aven Link Fixture", "document web")
    if "/route" not in driver.visited or "/must-not-reach" in driver.visited:
        raise RuntimeError("Chromium did not block the cross-profile redirect before its HTTP request")
    driver.click("New Tab", "button")
    blocked_url = driver.origin.replace("127.0.0.1", "localhost") + "/must-not-reach"
    driver.edit("Search or Enter URL", blocked_url)
    driver.submit_address()
    driver.present("This address requires a different profile.")
    if "/must-not-reach" in driver.visited:
        raise RuntimeError("Command submission requested an address in the wrong profile")
    driver.click("Project", "button")
    driver.present("Aven Work Storage", "document web")
    try:
        driver.present("Work storage: Work, cookie: Work")
    except RuntimeError:
        driver.capture("profile-storage")
        raise
    driver.click("Design", "button")
    driver.present("Work storage: Work, cookie: Work")
    driver.open("/allowed-profile", "Assigned Profile Loaded", driver.origin.replace("127.0.0.1", "localhost"))
    driver.click("Personal", "button")
    driver.click("Aven Profile Storage", "button")
    driver.present("Storage: Personal, cookie: Personal")
    driver.close()
    return [
        "profile-storage-and-relaunch-isolation",
        "same-profile-spaces-share-storage",
        "profile-redirect-and-command-blocked-before-http",
        "assigned-address-opens-in-matching-profile",
    ]


def exercise_find(driver):
    driver.launch(driver.origin + "/find")
    driver.present("Aven Find Fixture", "document web")
    driver.maximize()
    driver.edit("Draft", "kept draft")
    driver.shortcut("f", "ctrl")
    field = driver.present("Find in page", "entry")
    driver.wait(lambda: field.get_state_set().contains(Atspi.StateType.FOCUSED), "focused Find field")
    for name in ("Find Previous", "Find Next"):
        if driver.present(name).get_state_set().contains(Atspi.StateType.ENABLED):
            raise RuntimeError(f"{name} was enabled with no query")
    driver.edit("Find in page", "nebula")
    driver.present("1 of 3")
    driver.key("Return")
    driver.present("2 of 3")
    driver.shortcut("Return", "shift")
    driver.present("1 of 3")
    driver.click("Find Previous")
    driver.present("3 of 3")
    driver.capture("find-results")
    driver.edit("Find in page", "telescope")
    driver.present("1 of 1")
    driver.edit("Find in page", "missing")
    driver.present("0 of 0")
    driver.input("edit", "nebula")
    driver.input("edit", "telescope")
    driver.wait(lambda: driver.text("Find in page") == "telescope", "rapid Find query replacement")
    driver.present("1 of 1")
    driver.edit("Find in page", "")
    driver.wait(lambda: not driver.find("0 of 0"), "the empty query to hide the count")
    driver.key("Escape")
    driver.wait(lambda: not driver.find("Find in page"), "Escape to close Find")
    driver.present("Aven Find Fixture", "document web")
    if driver.text("Draft") != "kept draft":
        raise RuntimeError("Find disturbed the original live form")
    driver.capture("find-cleared")
    driver.open("/notes", "Aven Notes Fixture")
    driver.shortcut("f", "ctrl")
    driver.edit("Find in page", "notes")
    driver.present("1 of 1")
    driver.shortcut("1", "ctrl")
    driver.present("Aven Find Fixture", "document web")
    if driver.find("Find in page") or driver.text("Draft") != "kept draft":
        raise RuntimeError("Switching tabs did not dismiss Find while preserving the live page")
    driver.close()
    return [
        "find-count-and-next-previous",
        "find-query-replacement-and-zero",
        "find-clear-and-close",
        "find-tab-switch",
    ]


def exercise_downloads(driver):
    driver.launch(driver.origin + "/downloads")
    driver.present("Aven Downloads Fixture", "document web")
    driver.maximize()
    driver.edit("Draft", "kept draft")
    driver.click("Downloads", "button")
    driver.present("No Downloads Yet")
    driver.click("Back to Browser")
    driver.present("Aven Downloads Fixture", "document web")
    root = driver.data / "AvenPrototype" / "Downloads"
    for count in (1, 2):
        link = driver.present("Download fixture", "link")
        if not link.get_component_iface().grab_focus():
            raise RuntimeError("Could not focus the fixture download link")
        driver.key("Return")
        driver.wait(
            lambda expected=count: driver.visited.count("/attachment") >= expected,
            "Chromium to request the fixture attachment",
        )
        driver.wait(
            lambda expected=count: len(list(root.glob("*/aven-fixture.txt"))) == expected,
            "Chromium to save the attachment in a unique transfer directory",
        )
    driver.shortcut("j", "ctrl", "shift")
    driver.present("Back to Browser")
    files = sorted(root.glob("*/aven-fixture.txt"))
    if len({file.parent for file in files}) != 2 or any(file.read_bytes() != ATTACHMENT for file in files):
        raise RuntimeError("Downloads did not preserve both independently saved fixture files")
    print(f"Verified duplicate fixture payload SHA256 {hashlib.sha256(ATTACHMENT).hexdigest()}", flush=True)
    driver.capture("downloads-complete")
    try:
        driver.wait(
            lambda: driver.count_prefix("aven-fixture.txt · Completed") == 2,
            "both completed transfers to appear in Downloads",
        )
    except RuntimeError as error:
        visible = [
            (item.get_role_name(), item.get_name())
            for item in driver.showing_nodes()
            if "fixture.txt" in item.get_name()
        ]
        raise RuntimeError(f"{error}. Visible transfer nodes: {visible!r}") from error
    driver.key("Escape")
    driver.present("Aven Downloads Fixture", "document web")
    if driver.text("Draft") != "kept draft":
        raise RuntimeError("Returning from Downloads disturbed the live form")
    driver.close()
    return [
        "download-empty-and-return",
        "chromium-download-bytes-and-unique-paths",
        "download-completion-and-draft-retention",
    ]


def exercise_download_controls(driver):
    name = "aven-slow.txt"
    driver.launch(driver.origin + "/downloads")
    driver.present("Aven Downloads Fixture", "document web")
    driver.maximize()
    driver.edit("Draft", "kept draft")
    driver.focus("Download slow fixture", "link")
    driver.key("Return")
    driver.wait(lambda: "/slow-attachment" in driver.visited, "the slow attachment request")
    driver.shortcut("j", "ctrl", "shift")
    driver.present("Back to Browser", "button")

    root = driver.data / "AvenPrototype" / "Downloads"

    def received_bytes(state):
        prefix = f"{name} · {state} · "
        for item in driver.showing_nodes():
            if item.get_name().startswith(prefix):
                return int(item.get_name().removeprefix(prefix).removesuffix(" bytes"))
        return 0

    driver.wait(lambda: received_bytes("In Progress") > 0, "Chromium to receive attachment bytes")
    driver.focus(f"Pause {name}", "button")
    driver.key("Space")
    driver.wait(lambda: received_bytes("Paused") > 0, "Chromium to report a paused transfer")
    driver.present(f"Resume {name}", "button")
    driver.capture("downloads-paused")

    paused_bytes = received_bytes("Paused")
    time.sleep(0.75)
    if received_bytes("Paused") != paused_bytes:
        raise RuntimeError("Chromium kept receiving bytes during the pause")
    driver.focus(f"Resume {name}", "button")
    driver.key("Space")
    driver.present(f"Pause {name}", "button")
    driver.wait(lambda: received_bytes("In Progress") > paused_bytes, "the resumed transfer to receive more bytes")
    driver.focus(f"Cancel Download {name}", "button")
    driver.key("Space")
    driver.present(f"{name} · Cancelled", "button")
    if list(root.glob(f"*/{name}")) or driver.find(f"Cancel Download {name}", "button"):
        raise RuntimeError("The cancelled transfer still has a final file or actionable control")
    driver.capture("downloads-cancelled")
    driver.key("Escape")
    driver.present("Aven Downloads Fixture", "document web")
    if driver.text("Draft") != "kept draft":
        raise RuntimeError("Download controls disturbed the live form")
    driver.close()
    return ["keyboard-pause-chromium-state", "keyboard-resume-writes-more", "cancel-removes-file-and-actions"]


def exercise_split(driver):
    left_title, right_title = "Aven Split Left", "Aven Split Right"
    driver.launch(driver.origin + "/split-right")
    driver.present(right_title, "document web")

    def footer_ordered(left):
        items = [driver.find(name, "button") for name in ("Downloads", "Personal, current Space", "Create New")]
        if not all(items):
            return False
        a, center, b = (item.get_component_iface().get_extents(Atspi.CoordType.WINDOW).x for item in items)
        return a + 80 < center < b - 80 if left else b + 80 < center < a - 80

    for left in (True, False):
        driver.wait(lambda left=left: footer_ordered(left), "Downloads and Create New at the footer edges")
        driver.shortcut("s", "ctrl", "shift")
    driver.click("Create New", "button")
    driver.click("Edit Space", "menu item")
    driver.click("Theme", "button")
    driver.click("Dark", "button")
    driver.click("Save", "button")
    driver.edit("Right draft", "right retained")
    driver.open("/split-left", left_title)
    driver.edit("Left draft", "left retained")
    driver.click(f"Options for {right_title}", "button")
    driver.click("Open in Split View", "menu item")
    driver.present(f"{right_title}, split pane 2 of 2, selected", "button")
    driver.split_documents(left_title, right_title, stacked=False)
    driver.capture("split-side-by-side")
    driver.edit("Left draft", "left focused")
    driver.present(f"{left_title}, split pane 1 of 2, selected", "button")
    driver.edit("Right draft", "right focused")
    driver.present(f"{right_title}, split pane 2 of 2, selected", "button")
    driver.click(f"Options for {right_title}", "button")
    driver.click("Stack Panes", "menu item")
    driver.maximize()
    driver.split_documents(left_title, right_title, stacked=True)
    driver.capture("split-stacked")
    if driver.text("Left draft") != "left focused" or driver.text("Right draft") != "right focused":
        raise RuntimeError("Changing split layout or resizing disturbed a live draft")
    driver.shortcut("l", "ctrl")
    field = driver.present("Search or Enter URL", "entry")
    driver.wait(lambda: driver.text("Search or Enter URL") == driver.origin + "/split-right", "preseeded command URL")
    if Atspi.Text.get_n_selections(field) != 1:
        raise RuntimeError("Ctrl+L did not select the current URL")
    driver.capture("split-command-dark")
    driver.key("Escape")
    driver.click("Create New", "button")
    driver.click("Edit Space", "menu item")
    driver.click("Theme", "button")
    driver.click("Light", "button")
    driver.click("Save", "button")
    driver.split_documents(left_title, right_title, stacked=True)
    driver.capture("split-light")
    driver.click("Create New", "button")
    driver.click("New Tab", "menu item")
    driver.edit("Search or Enter URL", left_title.lower())
    driver.present(f"{left_title}  ·  Switch to Tab", "button")
    driver.capture("split-command-light")
    driver.key("Escape")
    driver.split_documents(left_title, right_title, stacked=True)
    if driver.text("Left draft") != "left focused" or driver.text("Right draft") != "right focused":
        raise RuntimeError("Changing Space appearance or opening the command bar disturbed a live draft")
    before = driver.workspace()["spaces"][0]
    driver.close()

    driver.launch()
    driver.split_documents(left_title, right_title, stacked=True)
    restored = driver.workspace()["spaces"][0]
    for key in ("id", "splits", "selectedTabID"):
        if before[key] != restored[key]:
            raise RuntimeError(f"Restoring the split changed {key}")
    driver.edit("Right draft", "right detached")
    driver.present(f"{right_title}, split pane 2 of 2, selected", "button")
    driver.click(f"Options for {right_title}", "button")
    driver.click("Detach Pane", "menu item")
    driver.present(f"{left_title}, selected", "button")
    driver.click(right_title, "button")
    if driver.text("Right draft") != "right detached":
        raise RuntimeError("Detaching the pane recreated its live page")
    driver.close()
    return [
        "footer-edge-order-follows-sidebar-side",
        "split-both-pages",
        "pane-focus-and-resize",
        "split-light-dark-and-command",
        "split-layout-and-identity-restored",
        "detach-retains-page",
    ]


def exercise_split_command(driver):
    first, second = "Aven Split Left", "Aven Split Right"
    field = "Add a Tab to Split View"
    driver.launch(driver.origin + "/split-left")
    driver.present(first, "document web")
    driver.edit("Left draft", "original retained")
    original = driver.workspace()["spaces"][0]

    driver.shortcut("=", "ctrl", "shift")
    driver.present(field, "entry")
    driver.capture("split-command-preview")
    driver.key("Escape")
    driver.wait(lambda: driver.find(field, "entry") is None, "split command dismissal")
    if driver.workspace()["spaces"][0] != original or driver.text("Left draft") != "original retained":
        raise RuntimeError("Escaping the split preview changed the Workspace or original form")

    driver.click(f"Options for {first}", "button")
    driver.click("Open in Split View", "menu item")
    driver.present(f"{first}, split pane 1 of 2, selected", "button")
    driver.present(f"{first}, split pane 2 of 2", "button")
    split = driver.workspace()["spaces"][0]["splits"][0]
    if split["tabIDs"][0] != original["selectedTabID"] or split["tabIDs"][0] == split["tabIDs"][1]:
        raise RuntimeError("Duplicating the selected tab changed its original identity")

    def distinct_drafts():
        drafts = [
            Atspi.Text.get_text(item, 0, -1)
            for item in driver.showing_nodes()
            if item.get_name() == "Left draft" and item.get_role_name() == "entry"
        ]
        return sorted(drafts) == ["", "original retained"]

    driver.wait(distinct_drafts, "separate original and duplicate drafts")

    driver.click("Create New", "button")
    driver.click("New Tab", "menu item")
    driver.edit("Search or Enter URL", driver.origin + "/split-right")
    driver.submit_address()
    driver.present(second, "document web")
    driver.edit("Right draft", "existing retained")
    driver.click(f"{first}, split pane 1 of 2", "button")
    driver.shortcut("=", "ctrl", "shift")
    driver.edit(field, second.lower())
    driver.key("Down")
    driver.present(f"{second}  ·  Add to Split, selected", "button")
    driver.key("Return")
    driver.present(f"{second}, split pane 3 of 3, selected", "button")
    if driver.text("Right draft") != "existing retained":
        raise RuntimeError("Adding an existing destination replaced its live form")

    driver.click(f"Options for {second}", "button")
    driver.click("Add Split View", "menu item")
    driver.edit(field, driver.origin + "/notes")
    driver.key("Return")
    driver.present("Aven Notes Fixture, split pane 4 of 4, selected", "button")
    driver.present("Aven Notes Fixture", "document web")
    driver.split_grid({first, second, "Aven Notes Fixture"})
    driver.capture("split-command-grid")
    if driver.visited.count("/notes") != 1:
        raise RuntimeError("The new split destination did not navigate exactly once")
    driver.shortcut("=", "ctrl", "shift")
    driver.present("Aven Notes Fixture, split pane 4 of 4, selected", "button")
    if driver.find(field, "entry"):
        raise RuntimeError("A fifth pane was offered")
    driver.close()
    return ["split-preview-cancellation", "split-duplicate-original", "split-existing-live", "split-new-and-limit"]


def exercise_quick_view(driver):
    source, preview = "Aven Quick Source", "Aven Quick Target"
    driver.launch(driver.origin + "/quick-source")
    driver.present(source, "document web")
    driver.maximize()
    driver.edit("Source draft", "kept source draft")
    initial = driver.workspace()["spaces"][0]
    driver.pointer("Preview this link", "link", shift=True)
    try:
        driver.present(preview, "document web")
    except RuntimeError:
        driver.capture("quick-view-pointer-diagnostic")
        raise
    driver.present("Close Quick View", "button")
    origin = driver.origin.removeprefix("http://")
    driver.present(f"Quick View, Not secure, {origin}", "button")
    if driver.find(source, "document web") is not None:
        raise RuntimeError("Quick View left its source page accessible while modal")
    driver.capture("quick-view-open")
    driver.key("Escape")
    driver.wait(lambda: driver.find("Close Quick View", "button") is None, "Escape to close Quick View")
    if driver.text("Source draft") != "kept source draft":
        raise RuntimeError("Quick View changed the original source draft")

    driver.pointer("Preview this link", "link", shift=True)
    driver.present(preview, "document web")
    driver.edit("Preview draft", "unsaved preview")
    driver.key("Escape")
    driver.present("Stay on Page", "button")
    driver.shortcut("w", "ctrl")
    if driver.count_prefix("Stay on Page") != 1:
        raise RuntimeError("Repeated dismissal replaced or duplicated the preview unload prompt")
    driver.capture("quick-view-veto")
    driver.key("Escape")
    driver.wait(lambda: driver.find("Stay on Page", "button") is None, "Escape to stay in Quick View")
    driver.present(preview, "document web")
    if driver.text("Preview draft") != "unsaved preview" or driver.find(source, "document web"):
        raise RuntimeError("A preview close veto disturbed the live preview or released the source")
    driver.edit("Preview draft", "")
    driver.pointer("Close Quick View", "button", outside=True)
    driver.wait(lambda: driver.find("Close Quick View", "button") is None, "outside click to close Quick View")
    if driver.workspace()["spaces"][0] != initial or driver.text("Source draft") != "kept source draft":
        raise RuntimeError("A transient preview changed the saved Workspace")

    driver.pointer("Preview this link", "link", shift=True)
    driver.present(preview, "document web")
    if driver.text("Preview draft") != "":
        raise RuntimeError("A new Quick View retained the previous page's form")
    driver.edit("Preview draft", "approve this close")
    driver.click("Close Quick View", "button")
    driver.click("Leave Page", "button")
    driver.present(source, "document web")
    driver.key("Escape")
    if driver.find("Stay on Page", "button") or driver.find("Close Quick View", "button"):
        raise RuntimeError("A completed close affected the restored source")
    if driver.workspace()["spaces"][0] != initial or driver.text("Source draft") != "kept source draft":
        raise RuntimeError("Repeated dismissal changed the original source")
    driver.close()

    saved = driver.workspace()
    profile = str(uuid.uuid4()).upper()
    saved["profiles"].append({"id": profile, "name": "Preview isolated"})
    saved["websiteProfiles"] = {"localhost": profile}
    path = driver.data / "AvenPrototype" / "Workspace.json"
    path.write_text(json.dumps(saved), encoding="utf-8")
    driver.launch()
    driver.present(source, "document web")
    driver.maximize()
    driver.pointer("Preview assigned link", "link", shift=True)
    driver.present("This address requires a different profile.")
    if driver.find("Close Quick View", "button") or "/must-not-reach" in driver.visited:
        raise RuntimeError("Quick View accepted a link in the wrong Chromium profile")
    driver.pointer("Preview redirect", "link", shift=True)
    driver.present("Close Quick View", "button")
    driver.present("This address requires a different profile.")
    if "/route" not in driver.visited or "/must-not-reach" in driver.visited:
        raise RuntimeError("Quick View accepted a redirect in the wrong Chromium profile")
    driver.click("Close Quick View", "button")
    driver.present(source, "document web")
    driver.close()
    return [
        "shift-click-independent-preview",
        "preview-escape-and-source-state",
        "preview-veto-and-outside-close",
        "preview-repeated-dismissal-and-new-generation",
        "preview-profile-preflight-and-redirect",
    ]


def exercise_space_theme(driver):
    driver.launch(driver.origin + "/find")
    driver.present("Aven Find Fixture", "document web")
    driver.maximize()
    driver.edit("Draft", "retained while editing")
    initial = driver.workspace()

    def open_theme():
        driver.click("Create New", "button")
        driver.click("Edit Space", "menu item")
        name = driver.present("Space name", "entry")
        driver.wait(lambda: name.get_state_set().contains(Atspi.StateType.FOCUSED), "Space name focus")
        driver.focus("Theme", "button")
        driver.key("Space")
        driver.present("Theme, selected", "button")
        if driver.find("Draft", "entry"):
            raise RuntimeError("The modal Space editor left the source page accessible")

    open_theme()
    driver.click("Dark", "button")
    driver.click("Dawn, 2-color gradient", "button")
    driver.present("Dawn, 2-color gradient, selected", "button")
    driver.present("2-color gradient preview", "button")
    driver.capture("space-gradient-draft-dark")
    spread = driver.find("Spread", "entry")
    if (
        spread
        and spread.get_state_set().contains(Atspi.StateType.EDITABLE)
        and spread.get_state_set().contains(Atspi.StateType.ENABLED)
    ):
        raise RuntimeError("The complementary pair exposed an editable spread")
    if driver.workspace() != initial:
        raise RuntimeError("Changing a theme draft wrote to the saved Workspace")
    driver.key("Escape")
    driver.present("Aven Find Fixture", "document web")
    if driver.text("Draft") != "retained while editing":
        raise RuntimeError("Canceling the theme draft replaced the live page")

    driver.shortcut("s", "ctrl", "shift")
    open_theme()
    driver.present("Automatic, selected", "button")
    driver.click("Blue", "button")
    driver.present("Blue, selected", "button")
    if driver.text("Space tint") != "#6276B8":
        raise RuntimeError("The solid preset did not project its owned value")
    driver.click("Add Color", "button")
    driver.present("2-color gradient preview", "button")
    driver.click("Remove Color", "button")
    driver.present("Solid color preview", "button")
    driver.click("Prism, 3-color gradient", "button")
    driver.present("Prism, 3-color gradient, selected", "button")
    driver.click("Light", "button")
    driver.edit("Hue", "500")
    driver.click("Save", "button")
    driver.present("Enter hue 0–360°, saturation 0–100%, and spread 10–36%.")
    if driver.text("Hue") != "500" or driver.workspace()["spaces"] != initial["spaces"]:
        raise RuntimeError("Invalid gradient input changed the saved state or was lost")
    driver.edit("Hue", "144")
    driver.edit("Saturation", "80")
    driver.edit("Spread", "20")
    driver.edit("Solid tint opacity", "65")
    driver.capture("space-gradient-draft-light")
    driver.key("Return")
    driver.present("Aven Find Fixture", "document web")
    if driver.text("Draft") != "retained while editing":
        raise RuntimeError("Saving the Space theme replaced the live page")
    saved = driver.workspace()["spaces"][0]
    theme = saved["theme"]
    gradient = theme["gradient"]
    if (
        saved["id"] != initial["spaces"][0]["id"]
        or saved["tabs"] != initial["spaces"][0]["tabs"]
        or saved.get("themeColor")
        or theme["appearance"] != "light"
        or theme["opacity"] != 0.65
        or theme.get("grain") != initial["spaces"][0].get("theme", {}).get("grain")
        or gradient != {"hue": 0.4, "spread": 0.2, "hasThirdColor": True, "primarySaturation": 0.8}
    ):
        raise RuntimeError(f"The saved theme or Space identity was unexpected: {theme!r}")
    driver.close()

    driver.launch()
    driver.present("Aven Find Fixture", "document web")
    open_theme()
    driver.present("Light, selected", "button")
    driver.present("3-color gradient preview", "button")
    if [driver.text(field) for field in ("Hue", "Saturation", "Spread", "Solid tint opacity")] != [
        "144",
        "80",
        "20",
        "65",
    ]:
        raise RuntimeError("The editor did not restore saved gradient and opacity")
    driver.key("Escape")
    driver.close()
    return ["theme-draft-cancel-and-live-page", "theme-presets-and-validation", "theme-commit-and-relaunch"]


def exercise_space_identity(driver):
    page = "Aven Glance Source"
    draft = "Glance parent draft"
    kept = "kept in parent"
    presets = (
        "Circle",
        "Home",
        "Briefcase",
        "Terminal",
        "Globe",
        "Book",
        "Heart",
        "Star",
        "Leaf",
        "Palette",
        "Game Controller",
        "Coffee",
    )
    driver.launch(driver.origin + "/gs")
    driver.present(page, "document web")
    driver.close()
    path = driver.data / "AvenPrototype" / "Workspace.json"
    seed = driver.workspace()
    personal = next(space for space in seed["spaces"] if space["id"] == seed["selectedSpaceID"])
    seed["spaces"].extend(
        {
            "id": str(uuid.uuid4()).upper(),
            "name": name,
            "symbol": symbol,
            "profileID": personal["profileID"],
            "tabs": [],
            "theme": {"appearance": appearance},
        }
        for name, symbol, appearance in (("Emoji", "🧭", "light"), ("Existing", "unknown.saved", "dark"))
    )
    path.write_text(json.dumps(seed, ensure_ascii=False), encoding="utf-8")
    driver.launch()
    driver.present(page, "document web")
    driver.click("Set parent draft", "button")
    driver.wait(lambda: driver.text(draft) == kept, "retained source draft")

    def open_identity(symbol, preview):
        driver.click("Create New", "button")
        driver.click("Edit Space", "menu item")
        field = driver.present("Space name", "entry")
        driver.wait(lambda: field.get_state_set().contains(Atspi.StateType.FOCUSED), "Space name focus")
        driver.present(f"Space icon preview, {preview}", "button")
        if driver.text("Space symbol") != symbol:
            raise RuntimeError("Identity opened with a different symbol")

    def select(name):
        driver.focus(name, "button")
        driver.key("Space")
        selected = driver.present(f"{name}, selected", "button")
        if not selected.get_state_set().contains(Atspi.StateType.FOCUSED):
            raise RuntimeError("Preset selection lost native keyboard focus")
        driver.present(f"Space icon preview, {name}", "button")

    def confirm_space(name):
        try:
            driver.present(f"{name}, current Space", "button")
        except RuntimeError as error:
            saved = driver.workspace()
            raise RuntimeError(
                f"{error}. Selected Space: {saved.get('selectedSpaceID')}, "
                f"Spaces: {[(space['id'], space['name']) for space in saved['spaces']]!r}. "
                f"Showing buttons: {[item.get_name() for item in driver.showing_nodes() if item.get_role_name() == 'button']!r}"
            ) from error

    initial = driver.workspace()
    open_identity(personal["symbol"], "Home")
    for name in presets:
        driver.present(f"{name}, selected" if name == "Home" else name, "button")
    for name in ("Save", "Cancel", "Game Controller"):
        control = driver.present(name, "button").get_component_iface().get_extents(Atspi.CoordType.WINDOW)
        frame = driver.present("Aven", "frame").get_component_iface().get_extents(Atspi.CoordType.WINDOW)
        if not (
            0 <= control.x < control.x + control.width <= frame.width
            and 0 <= control.y < control.y + control.height <= frame.height
        ):
            raise RuntimeError(f"{name} falls outside the window")
    select("Terminal")
    driver.key("Tab")
    driver.present("Terminal, selected", "button")
    driver.capture("space-identity-left")
    driver.key("Escape")
    driver.wait(lambda: not driver.find("Space name", "entry"), "Escape to close Identity")
    driver.wait(lambda: driver.text(draft) == kept, "the live page draft after escaping Identity")
    if driver.workspace() != initial:
        raise RuntimeError("Canceling Identity changed saved data or lost the live page")

    driver.click("Emoji", "button")
    confirm_space("Emoji")
    driver.shortcut("s", "ctrl", "shift")
    open_identity("🧭", "Custom")
    driver.capture("space-identity-right-custom")
    driver.edit("Space name", "Nav")
    driver.key("Return")
    driver.wait(lambda: not driver.find("Space name", "entry"), "Identity dismissal")
    driver.click("Existing", "button")
    confirm_space("Existing")
    open_identity("unknown.saved", "Custom")
    driver.click("Theme", "button")
    driver.present("Dark, selected", "button")
    if driver.find("Terminal", "button"):
        raise RuntimeError("The Identity preset was still accessible under Theme")
    driver.click("Blue", "button")
    driver.present("Blue, selected", "button")
    driver.click("Save", "button")
    driver.wait(lambda: not driver.find("Theme, selected", "button"), "Space editor close")
    driver.click("Personal", "button")
    confirm_space("Personal")
    driver.wait(lambda: driver.text(draft) == kept, "the retained Personal draft after switching Spaces")
    original_space = next(space for space in driver.workspace()["spaces"] if space["id"] == personal["id"])
    open_identity(personal["symbol"], "Home")
    select("Star")
    driver.focus("Save", "button")
    driver.key("Space")
    driver.wait(lambda: not driver.find("Space name", "entry"), "Save to close Identity")
    driver.wait(lambda: driver.text(draft) == kept, "the live page draft after saving Identity")
    saved = driver.workspace()
    symbols = {space["name"]: space["symbol"] for space in saved["spaces"]}
    saved_personal = next(space for space in saved["spaces"] if space["id"] == personal["id"])
    if symbols != {"Personal": "star.fill", "Nav": "🧭", "Existing": "unknown.saved"}:
        raise RuntimeError(f"Unexpected persisted symbols: {symbols!r}")
    expected = {**original_space, "symbol": "star.fill"}
    if saved_personal != expected:
        changes = {
            key: (expected.get(key), saved_personal.get(key))
            for key in expected.keys() | saved_personal.keys()
            if expected.get(key) != saved_personal.get(key)
        }
        raise RuntimeError(f"Saving a preset changed unrelated Space data: {changes!r}")
    if driver.text(draft) != kept:
        raise RuntimeError("Saving a preset lost the live draft")
    if driver.visited.count("/gs") != 2:
        raise RuntimeError("Changing Identity reloaded the mounted page")
    driver.capture("space-identity-footer")
    driver.close()
    driver.launch()
    driver.present(page, "document web")
    open_identity("star.fill", "Star")
    driver.present("Star, selected", "button")
    driver.key("Escape")
    driver.wait(lambda: not driver.find("Space name", "entry"), "Escape to close saved Identity")
    driver.close()
    return [
        "space-identity-native-presets-and-cancel",
        "space-identity-custom-symbols-preserved",
        "space-identity-preset-persists-with-live-page-and-footer",
    ]


def exercise_recent_tabs(driver, *, physical_outside=False):
    personal = "Aven Draft Fixture"
    work = "Aven Work Fixture"
    driver.launch(driver.origin + "/")
    driver.present(personal, "document web")
    driver.maximize()
    driver.edit("Draft", "kept personal draft")
    driver.create("Space", "Work")
    driver.open("/recent-work", work)
    driver.edit("Work draft", "kept work draft")
    snapshot = driver.workspace()

    def held_open():
        driver.hold("ctrl", True)
        driver.key("Tab")
        driver.present("Recent Tabs", "button")
        return driver.present(f"{personal}, Personal, selected", "button")

    highlighted = held_open()
    driver.wait(lambda: highlighted.get_state_set().contains(Atspi.StateType.FOCUSED), "recent row focus")
    if driver.find(work, "document web") or driver.workspace() != snapshot:
        raise RuntimeError("Holding Ctrl+Tab exposed the source to accessibility or changed the Workspace")
    driver.capture("recent-tabs")
    driver.hold("ctrl", False)
    driver.present(personal, "document web")
    driver.present("Personal, current Space", "button")
    driver.wait(lambda: driver.text("Draft") == "kept personal draft", "the retained Personal draft")
    driver.hold("ctrl", True)
    driver.hold("shift", True)
    driver.key("Tab")
    driver.present(f"{work}, Work, selected", "button")
    driver.hold("shift", False)
    driver.present(f"{work}, Work, selected", "button")
    driver.hold("ctrl", False)
    driver.present(work, "document web")
    driver.present("Work, current Space", "button")
    driver.wait(lambda: driver.text("Work draft") == "kept work draft", "the retained Work draft")

    snapshot = driver.workspace()
    held_open()
    driver.key("`")
    driver.present(f"{work}, Work, selected", "button")
    driver.key("Escape")
    driver.hold("ctrl", False)
    driver.present(work, "document web")
    if driver.workspace() != snapshot:
        raise RuntimeError("Canceling the held switcher changed selection or visit recency")
    held_open()
    if physical_outside:
        driver.pointer("Recent Tabs", "button", outside=True)
    else:
        driver.click("Dismiss Recent Tabs", "button")
    try:
        driver.wait(lambda: not driver.find("Recent Tabs", "button"), "backdrop dismissal")
    except RuntimeError:
        driver.capture("recent-tabs-outside")
        raise
    driver.hold("ctrl", False)
    driver.present(work, "document web")
    if driver.workspace() != snapshot:
        raise RuntimeError("Outside dismissal changed the selected tab")

    held_open()
    driver.key("w")
    driver.present("Stay on Page", "button")
    driver.capture("recent-tabs-unload")
    driver.hold("ctrl", False)
    driver.click("Stay on Page", "button")
    driver.present(f"{personal}, Personal, selected", "button")
    if driver.workspace() != snapshot:
        raise RuntimeError("Release during the vetoed close selected or removed the protected tab")
    driver.click(f"{personal}, Personal, selected", "button")
    driver.present(personal, "document web")
    driver.present("Personal, current Space", "button")
    driver.wait(lambda: driver.text("Draft") == "kept personal draft", "the protected draft after veto")
    driver.shortcut("1", "ctrl", "shift")
    driver.shortcut("2", "ctrl", "shift")
    driver.present(work, "document web")
    held_open()
    driver.key("w")
    driver.present("Stay on Page", "button")
    driver.hold("ctrl", False)
    driver.click("Leave Page", "button")
    driver.present(work, "document web")
    driver.present("Work, current Space", "button")
    driver.wait(lambda: driver.text("Work draft") == "kept work draft", "the source draft after background close")
    saved = driver.workspace()
    personal_space = next(space for space in saved["spaces"] if space["name"] == "Personal")
    if personal_space["tabs"] or not any(entry["tab"]["title"] == personal for entry in saved.get("archivedTabs", [])):
        raise RuntimeError("Approved Recent Tabs close did not archive the protected background tab")
    driver.close()
    driver.launch()
    driver.present(work, "document web")
    driver.close()
    return [
        "recent-held-forward-and-reverse",
        "recent-escape-and-physical-outside" if physical_outside else "recent-escape-and-backdrop-action",
        "recent-close-veto-and-approval",
    ]


def exercise_recent_tabs_paging(driver):
    driver.launch(driver.origin + "/report")
    driver.present("Aven Report Fixture", "document web")
    driver.close()
    path = driver.data / "AvenPrototype" / "Workspace.json"
    saved = driver.workspace()
    space = saved["spaces"][0]
    original = space["tabs"][0]
    for index in range(1, 10):
        space["tabs"].append(
            {
                **original,
                "id": str(uuid.uuid4()).upper(),
                "url": f"{driver.origin}/report?page={index}",
                "title": f"Fixture Tab {index}",
                "lastVisitedAt": float(index),
            }
        )
    path.write_text(json.dumps(saved), encoding="utf-8")
    driver.launch()
    driver.present("Aven Report Fixture", "document web")
    driver.maximize()
    driver.hold("ctrl", True)
    driver.hold("shift", True)
    driver.key("Tab")
    driver.hold("shift", False)
    driver.present("Fixture Tab 1, Personal, selected", "button")
    driver.present("Fixture Tab 2, Personal", "button")
    if driver.find("Fixture Tab 9, Personal", "button"):
        raise RuntimeError("Recent Tabs exposed a clipped first-page row on the second page")
    driver.capture("recent-tabs-page")
    driver.key("Tab")
    driver.present("Aven Report Fixture, Personal, selected", "button")
    driver.key("Escape")
    driver.hold("ctrl", False)
    driver.present("Aven Report Fixture", "document web")
    driver.close()
    return ["recent-paging-wrap-and-cancel"]


def exercise_settings(driver):
    settings = "Aven Settings"
    source = "Aven Settings Source"
    link_toggle = "Open Quick View when clicking links with Shift held"
    full_toggle = "Show full URL in the address bar"
    url = driver.origin + "/settings-source?mode=full#section"
    driver.launch(url)
    driver.present(source, "document web")
    driver.maximize()
    driver.edit("Settings draft", "kept through preferences")
    original = driver.workspace()
    driver.present("Not secure, 127.0.0.1", "button")

    def close_settings(*, keyboard=True):
        if keyboard:
            driver.key("Escape", window=settings)
        else:
            driver.click("Close Settings", "button")
        driver.wait(lambda: not driver.find(settings, "frame"), "the Settings window to close")
        driver.present(source, "document web")
        try:
            driver.wait_for_active_window(timeout=2)
        except RuntimeError:
            # Wayland may decline programmatic activation of a separate top-level.
            driver.pointer("Aven", "frame", activate=True)
            driver.wait_for_active_window()

    driver.shortcut(",", "ctrl")
    driver.wait_for_active_window(settings)
    driver.present("General, selected", "button")
    driver.present("Sidebar position, Left, selected", "button")
    driver.present(full_toggle + ", Off", "button")
    driver.click("Links", "button")
    driver.present(link_toggle + ", On", "button")
    if driver.workspace() != original:
        raise RuntimeError("Inspecting default Settings changed the saved Workspace")
    close_settings()
    driver.wait(lambda: driver.text("Settings draft") == "kept through preferences", "the live source draft")

    driver.click("Create New", "button")
    driver.click("Settings…", "menu item")
    driver.wait_for_active_window(settings)
    driver.present("General, selected", "button")
    driver.focus(full_toggle + ", Off", "button")
    driver.key("Space", window=settings)
    driver.present(full_toggle + ", On", "button")
    driver.click("Sidebar position, Right", "button")
    driver.present("Sidebar position, Right, selected", "button")
    driver.capture("settings-general")
    driver.click("Links", "button")
    driver.click(link_toggle + ", On", "button")
    driver.present(link_toggle + ", Off", "button")
    driver.capture("settings-links")
    close_settings(keyboard=False)
    driver.present(f"Not secure, {url}", "button")
    driver.wait(lambda: driver.text("Settings draft") == "kept through preferences", "the source draft after Settings")
    footer = driver.present("Create New", "button").get_component_iface().get_extents(Atspi.CoordType.WINDOW)
    window = driver.present("Aven", "frame").get_component_iface().get_extents(Atspi.CoordType.WINDOW)
    if footer.x < window.width / 2:
        raise RuntimeError("The browser kept a left dock after choosing Right")
    driver.capture("settings-return")
    driver.shortcut("l", "ctrl")
    driver.wait(lambda: driver.text("Search or Enter URL") == url, "unabridged address prefill")
    driver.key("Escape")
    driver.pointer("Preview settings link", "link", shift=True)
    driver.present("Aven Quick Target", "document web")
    if driver.find("Close Quick View", "button"):
        raise RuntimeError("Disabled Shift-click preview opened a Quick View")
    driver.present("Aven Quick Target, selected", "button")
    driver.shortcut("1", "ctrl")
    driver.present(f"{source}, selected", "button")
    driver.present(source, "document web")
    driver.wait(lambda: driver.text("Settings draft") == "kept through preferences", "the source after normal new tab")
    saved = driver.workspace()
    if saved["profiles"] != original["profiles"] or saved["spaces"][0].get("splits") != original["spaces"][0].get(
        "splits"
    ):
        raise RuntimeError("Changing preferences mutated profile or split data")
    driver.close()

    profile = str(uuid.uuid4()).upper()
    saved["profiles"].append({"id": profile, "name": "Settings isolated"})
    saved["websiteProfiles"] = {"localhost": profile}
    (driver.data / "AvenPrototype" / "Workspace.json").write_text(json.dumps(saved), encoding="utf-8")
    driver.launch()
    driver.present(source, "document web")
    driver.present(f"Not secure, {url}", "button")
    driver.maximize()
    driver.pointer("Preview assigned settings link", "link", shift=True)
    driver.present("This address requires a different profile.")
    if "/must-not-reach" in driver.visited or driver.find("Close Quick View", "button"):
        raise RuntimeError("A disabled Quick View opened a destination in the wrong profile")
    driver.shortcut(",", "ctrl")
    driver.wait_for_active_window(settings)
    driver.present("Sidebar position, Right, selected", "button")
    driver.present(full_toggle + ", On", "button")
    driver.click("Links", "button")
    driver.present(link_toggle + ", Off", "button")
    driver.click(link_toggle + ", Off", "button")
    driver.present(link_toggle + ", On", "button")
    close_settings()
    driver.maximize()
    driver.pointer("Preview settings link", "link", shift=True)
    driver.present("Aven Quick Target", "document web")
    driver.present("Close Quick View", "button")
    driver.key("Escape")
    driver.present(source, "document web")
    driver.close()
    return [
        "settings-window-keyboard-and-menu",
        "settings-live-sidebar-and-address",
        "settings-link-policy-and-relaunch",
        "settings-disabled-link-respects-profile",
    ]


def exercise_quick_promotion(driver, *, block_save=False):
    source = "Aven Quick Source"
    preview = "Aven Preview Draft"
    driver.launch(driver.origin + "/quick-source")
    driver.present(source, "document web")
    driver.maximize()
    driver.edit("Source draft", "retained source on promotion")
    initial = driver.workspace()
    prior = initial["spaces"][0]["selectedTabID"]
    driver.pointer("Preview for promotion", "link", shift=True)
    driver.present("Aven Preview Start", "document web")
    driver.click("Continue to a form", "link")
    driver.present(preview, "document web")
    driver.edit("Promotion draft", "same live promoted document")
    driver.click("Close Quick View", "button")
    driver.present("Stay on Page", "button")
    driver.click("Stay on Page", "button")
    driver.present(preview, "document web")
    driver.capture("quick-promotion-before")
    requests_before = driver.visited.count("/quick-promotion-form")
    driver.wait(
        lambda: driver.present("Maximize Quick View", "button").get_state_set().contains(Atspi.StateType.SENSITIVE),
        "enabled Maximize Quick View after Stay on Page",
    )
    if block_save:
        path = driver.data / "AvenPrototype" / "Workspace.json"
        original = path.read_bytes()
        path.unlink()
        path.mkdir()
        try:
            driver.click("Maximize Quick View", "button")
            try:
                driver.present("Invalid workspace data or action.")
            except RuntimeError as error:
                driver.capture("quick-promotion-state")
                rows = [(item.get_name(), item.get_role_name()) for item in driver.showing_nodes()]
                raise RuntimeError(f"{error}. visible={rows!r}") from error
            driver.present(preview, "document web")
            if driver.text("Promotion draft") != "same live promoted document":
                raise RuntimeError("Failed promotion did not retain the preview draft")
        finally:
            path.rmdir()
            path.write_bytes(original)
    driver.focus("Maximize Quick View", "button")
    driver.key("Return")
    try:
        driver.present(f"{preview}, selected", "button")
    except RuntimeError as error:
        driver.capture("quick-promotion-state")
        rows = [(item.get_name(), item.get_role_name()) for item in driver.showing_nodes()]
        raise RuntimeError(
            f"{error}. selection={driver.workspace().get('selectedSpaceID')}, visible={rows!r}"
        ) from error
    driver.present(preview, "document web")
    if driver.find("Close Quick View", "button") or driver.text("Promotion draft") != "same live promoted document":
        raise RuntimeError("Quick View did not adopt the same live document")
    saved = driver.workspace()["spaces"][0]
    adopted = next(tab for tab in saved["tabs"] if tab["id"] == saved["selectedTabID"])
    if len(saved["tabs"]) != 2 or adopted["id"] == prior or adopted["url"] != driver.origin + "/quick-promotion-form":
        raise RuntimeError("Quick View did not commit exactly one new selected tab at the current URL")
    if driver.visited.count("/quick-promotion-form") != requests_before:
        raise RuntimeError("Promotion issued a replacement request for the live document")
    driver.capture("quick-promotion-adopted")
    driver.click(source, "button")
    driver.present(source, "document web")
    if driver.text("Source draft") != "retained source on promotion":
        raise RuntimeError("Promotion retired the source page")
    driver.click(preview, "button")
    driver.present(preview, "document web")
    driver.edit("Promotion draft", "")
    driver.click("Back", "button")
    driver.present("Aven Preview Start", "document web")
    driver.click("Forward", "button")
    driver.present(preview, "document web")
    driver.close()
    return [
        "quick-promotion-after-veto",
        "quick-promotion-live-adoption-and-source",
        "quick-promotion-chromium-history",
    ] + (["quick-promotion-failed-save-retains-preview"] if block_save else [])


def exercise_archive(driver, server):
    title = "Aven Work Storage"
    driver.launch(driver.origin + "/settings-source?mode=full")
    driver.present("Aven Settings Source", "document web")
    driver.create("Profile", "Work")
    driver.create("Space", "Project", "New Space in Work")
    driver.open("/work-storage", title)
    driver.click("Save Work marker")
    driver.present("Work storage: Work, cookie: Work")
    driver.shortcut("w", "ctrl")
    driver.present("Project, current Space", "button")
    driver.wait(lambda: len(driver.workspace().get("archivedTabs", [])) == 1, "the closed Work tab in the archive")
    driver.click("Personal", "button")
    driver.present("Aven Settings Source", "document web")
    driver.shortcut("s", "ctrl", "shift")
    driver.close()

    saved = driver.workspace()
    archived = saved["archivedTabs"][0]
    work = archived["profileID"]
    personal = next(space["profileID"] for space in saved["spaces"] if space["name"] == "Personal")
    blocked = json.loads(json.dumps(archived))
    blocked["id"] = str(uuid.uuid4()).upper()
    blocked["tab"]["id"] = str(uuid.uuid4()).upper()
    blocked["tab"]["title"] = title
    blocked["tab"]["url"] = driver.origin.replace("127.0.0.1", "localhost") + "/must-not-reach"
    saved["websiteProfiles"] = {"localhost": personal}
    saved["archivedTabs"].append(blocked)
    path = driver.data / "AvenPrototype" / "Workspace.json"
    path.write_text(json.dumps(saved), encoding="utf-8")
    server.archive_workspace = path
    server.archive_requests = []
    driver.launch()
    driver.present("Aven Settings Source", "document web")
    driver.maximize()
    original = driver.workspace()
    driver.edit("Settings draft", "archive source draft")

    def open_archive():
        driver.click("Create New", "button")
        driver.click("Archived Tabs", "menu item")
        driver.present("Archived Tabs, selected", "button")
        driver.present("Search Archived Tabs")

    def archive_row(criterion):
        return driver.wait(
            lambda: next(
                (
                    item
                    for item in driver.showing_nodes()
                    if item.get_role_name() == "button" and criterion(item.get_name())
                ),
                None,
            ),
            "the requested archive row",
        )

    open_archive()
    driver.capture("archive-list")
    driver.wait(lambda: not driver.find("Aven Settings Source", "document web"), "the original page AX subtree hidden")
    driver.present("Select a tab to return to browsing.")
    driver.edit("Search Archived Tabs", "nothing-matches-this")
    driver.present("No matching archived tabs")
    driver.edit("Search Archived Tabs", "must-not-reach")
    archive_row(lambda name: name.endswith("Restore unavailable") and "localhost" in name)
    if "/must-not-reach" in driver.visited or driver.workspace() != original:
        raise RuntimeError("A rejected archived entry changed browsing state or made a request")
    driver.key("Escape")
    driver.present("Aven Settings Source", "document web")
    if driver.text("Settings draft") != "archive source draft":
        raise RuntimeError("Returning from Archive lost the live page draft")

    open_archive()
    driver.edit("Search Archived Tabs", "work-storage")
    row = archive_row(lambda name: name.startswith(f"Restore {title} · 127.0.0.1"))
    driver.focus(row.get_name(), "button")
    driver.key("Return")
    driver.present(title, "document web")
    driver.present("Work storage: Work, cookie: Work")
    restored = driver.workspace()
    selected = next(space for space in restored["spaces"] if space["id"] == restored["selectedSpaceID"])
    restored_id = selected["selectedTabID"]
    if (
        selected["profileID"] != work
        or restored_id == archived["tab"]["id"]
        or [item["id"] for item in restored["archivedTabs"]] != [blocked["id"]]
        or server.archive_requests != [(restored_id, 1)]
    ):
        raise RuntimeError("Restore did not atomically consume exactly one archive identity")
    driver.click("Personal", "button")
    driver.present("Aven Settings Source", "document web")
    if driver.text("Settings draft") != "archive source draft":
        raise RuntimeError("Cross-profile restore retired the source page")
    driver.capture("archive-return")
    driver.close()
    driver.launch()
    driver.present("Aven Settings Source", "document web")
    driver.click("Project", "button")
    driver.present(title, "document web")
    driver.present("Work storage: Work, cookie: Work")
    relaunched = driver.workspace()
    if not any(tab["id"] == restored_id for space in relaunched["spaces"] for tab in space["tabs"]):
        raise RuntimeError("Restore did not retain the new tab identity on relaunch")
    driver.close()
    return ["archive-filter-and-source-draft", "archive-profile-policy", "archive-atomic-cross-profile-restore"]


def exercise_reopen_closed(driver):
    source = "Aven Glance Source"
    draft = "Glance parent draft"
    kept = "kept in parent"
    blocked_path = "/must-not-reach"
    reopened = "Reopen Last Closed Tab Ctrl+Shift+T"

    def archive():
        return driver.workspace().get("archivedTabs") or []

    def reopen_menu():
        driver.click("Aven Menu", "button")
        driver.click("Tabs", "menu item")
        driver.click(reopened, "menu item")

    driver.launch(driver.origin + "/gs")
    driver.present(source, "document web")
    driver.click("Set parent draft", "button")
    driver.wait(lambda: driver.text(draft) == kept, "original draft")
    driver.open("/notes", "Aven Notes Fixture")
    driver.shortcut("w", "ctrl")
    driver.present(source, "document web")
    driver.wait(lambda: len(archive()) == 1, "the newly archived tab")
    first_id = archive()[0]["id"]
    driver.shortcut("t", "ctrl", "shift")
    driver.present("Aven Notes Fixture", "document web")
    if archive() or driver.visited.count("/notes") != 2:
        raise RuntimeError("The reopen shortcut did not consume exactly one archive entry and reopen its page")
    driver.shortcut("w", "ctrl")
    driver.present(source, "document web")
    driver.wait(lambda: len(archive()) == 1, "the archived tab to be recorded again")
    if archive()[0]["id"] == first_id:
        raise RuntimeError("Closing a restored tab reused the old archive entry")
    reopen_menu()
    driver.present("Aven Notes Fixture", "document web")
    if archive() or driver.visited.count("/notes") != 3:
        raise RuntimeError("The Tabs menu did not restore exactly one archive entry")
    driver.shortcut("w", "ctrl")
    driver.present(source, "document web")
    driver.wait(lambda: len(archive()) == 1, "the older archive entry to seed a mismatch")
    if driver.text(draft) != kept or driver.visited.count("/gs") != 1:
        raise RuntimeError("Reopen changed the original live page")
    driver.close()

    saved = driver.workspace()
    personal = saved["profiles"][0]["id"]
    work = str(uuid.uuid4()).upper()
    saved["profiles"].append({"id": work, "name": "Work"})
    saved["websiteProfiles"] = {"localhost": work}
    older = saved["archivedTabs"][0]
    blocked = json.loads(json.dumps(older))
    blocked["id"] = str(uuid.uuid4()).upper()
    blocked["tab"]["id"] = str(uuid.uuid4()).upper()
    blocked["tab"]["url"] = driver.origin.replace("127.0.0.1", "localhost") + blocked_path
    blocked["tab"]["title"] = "Wrong Profile Latest"
    saved["archivedTabs"].append(blocked)
    path = driver.data / "AvenPrototype" / "Workspace.json"
    path.write_text(json.dumps(saved), encoding="utf-8")
    driver.launch()
    driver.present(source, "document web")
    driver.click("Set parent draft", "button")
    driver.wait(lambda: driver.text(draft) == kept, "the reopened source draft")
    driver.click("Hide Sidebar", "button")
    driver.present("Show Sidebar", "button")
    driver.wait(
        lambda: driver.workspace().get("sidebarVisible") is False,
        "the hidden sidebar choice to reach the Workspace",
    )
    before = driver.workspace()
    requests = [path for path in driver.visited if path != "/favicon.ico"]
    driver.shortcut("t", "ctrl", "shift")
    driver.present("Could not open this archived tab in its profile.")
    driver.capture("reopen-last-blocked")
    if driver.workspace() != before:
        raise RuntimeError("Reopening a blocked latest archive changed the Workspace")
    if driver.text(draft) != kept:
        raise RuntimeError("Reopening a blocked latest archive changed the original draft")
    page_requests = [path for path in driver.visited if path != "/favicon.ico"]
    if page_requests != requests or blocked_path in page_requests:
        raise RuntimeError(f"Blocked reopen unexpectedly changed page requests: {page_requests[len(requests) :]!r}")
    driver.click("Show Sidebar", "button")
    driver.click("Create New", "button")
    driver.click("Archived Tabs", "menu item")
    driver.present("Archived Tabs, selected", "button")
    older_button = next(
        item.get_name() for item in driver.showing_nodes() if item.get_name().startswith("Restore Aven Notes Fixture ·")
    )
    driver.click(older_button, "button")
    driver.present("Aven Notes Fixture", "document web")
    selected = next(space for space in driver.workspace()["spaces"] if space["id"] == saved["selectedSpaceID"])
    if (
        [row["id"] for row in archive()] != [blocked["id"]]
        or selected["profileID"] != personal
        or blocked_path in driver.visited
        or driver.visited.count("/notes") != 4
    ):
        raise RuntimeError("Explicit archive selection did not restore exactly the allowed older record")
    driver.close()
    return [
        "reopen-last-closed-with-keyboard-and-tabs-menu",
        "reopen-blocked-latest-retains-archive-and-live-page-with-sidebar-hidden",
        "reopen-older-only-from-explicit-archive-selection",
    ]


def exercise_website_profiles(driver, *, server=None):
    browser = "Aven"
    settings = "Aven Settings"
    live_route = server is not None
    source = "Aven Website Profile Route Source" if live_route else "Aven Website Profiles Source"
    source_path = "/wp-route-source" if live_route else "/wp"
    source_origin = driver.origin
    workspace = driver.data / "AvenPrototype" / "Workspace.json"
    personal, work = (str(uuid.uuid4()).upper() for _ in range(2))

    def tab(address, title):
        return {
            "id": str(uuid.uuid4()).upper(),
            "url": address,
            "title": title,
            "pinned": False,
        }

    def space(title, profile):
        initial = tab(source_origin + source_path, source)
        return {
            "id": str(uuid.uuid4()).upper(),
            "name": title,
            "symbol": "circle.fill",
            "profileID": profile,
            "tabs": [initial],
            "selectedTabID": initial["id"],
            "folders": [],
            "pinsCollapsed": False,
            "splits": [],
        }

    personal_space = space("Personal", personal)
    work_space = space("Project", work)
    if live_route:
        seed = tab(
            driver.origin.replace("127.0.0.1", "localhost") + "/wp-route-seed", "Aven Website Profile Context Seed"
        )
        work_space["tabs"].append(seed)
        work_space["selectedTabID"] = seed["id"]
    workspace.parent.mkdir()
    workspace.write_text(
        json.dumps(
            {
                "version": 1,
                "profiles": [{"id": personal, "name": "Personal"}, {"id": work, "name": "Work"}],
                "spaces": [personal_space, work_space],
                "selectedSpaceID": work_space["id"],
            }
        ),
        encoding="utf-8",
    )
    driver.launch()
    if live_route:
        driver.present("Work context marker stored")
        driver.click(source, "button")
    driver.present(source, "document web")
    driver.present("Project, current Space", "button")
    driver.click("Set website draft", "button")
    driver.wait(lambda: driver.text("Website Profiles draft") == "kept through website profiles", "live website draft")
    before = driver.workspace()
    initial_visits = list(driver.visited)

    def open_pane():
        driver.frame_scope = browser
        driver.shortcut(",", "ctrl")
        driver.frame_scope = settings
        driver.wait_for_active_window()

        def activate(source, target, role):
            try:
                driver.click(source, "button")
                driver.wait(lambda: driver.find(target, role), target, timeout=3)
            except RuntimeError:
                driver.wait_for_active_window()
                driver.focus(source, "button")
                driver.key("Space")
                try:
                    driver.present(target, role)
                except RuntimeError as error:
                    driver.capture("website-profiles-focus")
                    node_info = [
                        (node.get_name(), node.get_role_name(), node.get_state_set().contains(Atspi.StateType.FOCUSED))
                        for node in driver.showing_nodes()
                    ]
                    raise RuntimeError(f"{error}. Settings tree: {node_info!r}") from error

        activate("Links", "Links, selected", "button")
        activate("Website Profiles…", "Website host", "entry")
        field = driver.present("Website host", "entry")
        driver.wait(lambda: field.get_state_set().contains(Atspi.StateType.FOCUSED), "Website host focus")

    def choose(control, title):
        driver.click(control, "button")
        option = driver.wait(
            lambda: next(
                (
                    node
                    for node in driver.showing_nodes()
                    if node.get_name() == title and "menu item" in node.get_role_name()
                ),
                None,
            ),
            f"native menu option {title}",
        )
        action = option.get_action_iface()
        if not action or not action.do_action(0):
            raise RuntimeError(f"Could not choose profile {title}")

    def after_settings(title=source):
        driver.frame_scope = None
        driver.wait(lambda: not driver.find(settings, "frame"), "the Website Profiles settings window to close")
        driver.frame_scope = browser
        driver.present(title, "document web")
        driver.wait_for_active_window()

    open_pane()
    driver.present("Website profile: Work", "button")
    driver.present("No website profiles assigned", "button")
    if driver.present("Add Website Profile").get_state_set().contains(Atspi.StateType.SENSITIVE):
        raise RuntimeError("Add enabled without a host")
    if live_route:
        return exercise_website_live_route(
            driver, server, before, initial_visits, work, personal, open_pane, choose, after_settings
        )
    driver.capture("website-profiles-empty")
    driver.edit("Website host", "not a host")
    driver.key("Return")
    driver.present("Enter a valid website host and select a profile.")
    if driver.text("Website host") != "not a host" or driver.workspace() != before:
        raise RuntimeError("Invalid host replaced draft or wrote Workspace")
    driver.edit("Website host", "http://localhost")
    driver.key("Return")
    driver.present("Profile for localhost: Work", "button")

    def cleared_host():
        field = driver.find("Website host", "entry")
        return field and Atspi.Text.get_character_count(field) == 0

    try:
        driver.wait(cleared_host, "cleared committed host draft")
    except RuntimeError as error:
        driver.capture("website-profiles-rules")
        raise RuntimeError(f"{error}. Readback: {driver.text('Website host')!r}") from error

    choose("Website profile: Work", "Personal")
    driver.present("Website profile: Personal", "button")
    driver.edit("Website host", "example.com")
    driver.click("Add Website Profile", "button")
    driver.present("Profile for example.com: Personal", "button")
    rows = [node.get_name() for node in driver.showing_nodes() if node.get_name().startswith("Profile for ")]
    if rows != ["Profile for example.com: Personal", "Profile for localhost: Work"]:
        raise RuntimeError(f"Expected Swift sorted exact hosts, got {rows!r}")
    choose("Profile for example.com: Personal", "Work")
    driver.present("Profile for example.com: Work", "button")
    driver.capture("website-profiles-rules")

    driver.edit("Website host", "x.io")
    failure_host = driver.text("Website host")
    if not failure_host or not driver.present("Add Website Profile").get_state_set().contains(
        Atspi.StateType.SENSITIVE
    ):
        raise RuntimeError("The failure fixture did not prepare a valid host draft")
    saved = workspace.read_bytes()
    backup = workspace.with_suffix(".fixture-backup")
    workspace.rename(backup)
    workspace.mkdir()
    try:
        driver.key("Return")
        driver.present("Invalid workspace data or action.")
        driver.capture("website-profiles-error")
        if driver.text("Website host") != failure_host:
            raise RuntimeError(f"Saving failure changed the draft: {driver.text('Website host')!r}")
        driver.present("Profile for example.com: Work", "button")
        if backup.read_bytes() != saved:
            raise RuntimeError("Saving failure mutated the existing Workspace")
    finally:
        workspace.rmdir()
        backup.rename(workspace)

    driver.click("Remove rule for example.com", "button")
    driver.wait(lambda: not driver.find("Profile for example.com: Work", "button"), "the removed rule")
    driver.key("Escape")
    entry = driver.present("Website Profiles…", "button")
    driver.wait(lambda: entry.get_state_set().contains(Atspi.StateType.FOCUSED), "return focus in Links")
    driver.key("Escape")
    after_settings()
    after = driver.workspace()
    differences = {
        key: [before.get(key), after.get(key)]
        for key in before.keys() | after.keys()
        if before.get(key) != after.get(key) and key != "websiteProfiles"
    }
    if differences or after.get("websiteProfiles") != {"localhost": work}:
        raise RuntimeError(f"Unexpected Website Profiles save: {after.get('websiteProfiles')!r}, {differences!r}")
    if (
        list(driver.visited) != initial_visits
        or driver.text("Website Profiles draft") != "kept through website profiles"
    ):
        raise RuntimeError("Editing rules changed the browser request stream or renderer draft")

    driver.close()
    driver.launch()
    driver.present(source, "document web")
    open_pane()
    driver.present("Profile for localhost: Work", "button")
    if driver.workspace() != after:
        raise RuntimeError("Exact website assignment did not survive startup with separate profiles")
    driver.wait(cleared_host, "blank host on reopen")
    driver.click("Done", "button")
    driver.click("Close Settings", "button")
    after_settings()
    driver.close()
    return [
        "website-profiles-active-space-default-validation-and-focus",
        "website-profiles-add-reassign-remove-and-sorted-rows",
        "website-profiles-save-failure-retains-draft-and-live-renderer",
        "website-profiles-exact-rules-relaunch",
    ]


def exercise_website_live_route(
    driver, server, before, initial_visits, work, personal, open_pane, choose, after_settings
):
    host = "localhost"
    target = "/wp-route-target"
    redirect = "/wp-route-redirect"

    def saved_rule(profile):
        rules = driver.workspace().get("websiteProfiles", {})
        if rules != ({host: profile} if profile else {}):
            raise RuntimeError(f"Unexpected live routing rule: {rules!r}")

    def close_editor():
        driver.click("Done", "button")
        driver.click("Close Settings", "button")
        after_settings()

    def require_same_page():
        current = driver.workspace()
        current.pop("websiteProfiles", None)
        if current != before or driver.text("Website Profiles draft") != "kept through website profiles":
            raise RuntimeError("Routing check changed selected tab, profile, or live renderer draft")

    choose("Website profile: Work", "Personal")
    driver.present("Website profile: Personal", "button")
    driver.edit("Website host", host)
    driver.key("Return")
    driver.present("Profile for localhost: Personal", "button")
    saved_rule(personal)
    close_editor()
    require_same_page()
    if list(driver.visited) != initial_visits:
        raise RuntimeError("Saving a routing rule requested a page")

    first_attempt = "/wp-route-attempt?sequence=1"
    driver.click("Attempt redirected navigation", "button")
    driver.wait(lambda: first_attempt in driver.visited, "Chromium's recorded redirect attempt")
    driver.present("Navigation attempt 1")
    driver.wait(lambda: redirect in driver.visited, "Chromium reached the intermediate loopback redirect")
    driver.present("This address requires a different profile.")
    deadline = time.monotonic() + 1
    while time.monotonic() < deadline:
        if target in driver.visited:
            raise RuntimeError("The current Chromium context requested a destination assigned to Personal")
        time.sleep(0.04)
    require_same_page()
    driver.capture("website-profile-route-blocked")

    open_pane()
    choose("Profile for localhost: Personal", "Work")
    driver.present("Profile for localhost: Work", "button")
    saved_rule(work)
    close_editor()
    require_same_page()
    if target in driver.visited:
        raise RuntimeError("Reassignment issued a request before explicit navigation")
    driver.click("Attempt redirected navigation", "button")
    driver.present("Aven Website Profile Route Target", "document web")
    requests = [(path, cookie) for path, cookie in server.profile_requests if path == target]
    if len(requests) != 1 or "aven_rule_context=work" not in requests[0][1].split("; "):
        raise RuntimeError(f"The allowed request did not use the original Work context: {requests!r}")
    workspace = driver.workspace()
    space = next(space for space in workspace["spaces"] if space["id"] == workspace["selectedSpaceID"])
    original_space = next(space for space in before["spaces"] if space["id"] == before["selectedSpaceID"])
    if space["profileID"] != work or space["selectedTabID"] != original_space["selectedTabID"]:
        raise RuntimeError("Allowed navigation reopened or reassigned the selected tab")
    driver.capture("website-profile-route-allowed")
    driver.close()
    return [
        "website-profile-live-rule-cancels-redirect-before-target-http",
        "website-profile-live-reassignment-allows-same-chromium-tab-and-context",
    ]


def exercise_page_actions(driver, server, *, physical_outside=False):
    page = "Aven Page Actions Fixture"
    path = "/page-actions"
    origin = driver.origin.removeprefix("http://")
    draft = "Page draft"
    kept = "kept through zoom"
    anchor = "Page Actions"
    status = "Connection is not secure"
    server.page_actions_release = threading.Event()

    def enabled(name):
        return driver.present(name, "button").get_state_set().contains(Atspi.StateType.SENSITIVE)

    def show():
        driver.wait(lambda: enabled(anchor), "the committed document to allow Page Actions")
        driver.focus(anchor, "button")
        driver.key("Space")
        try:
            driver.present(origin, "button")
            driver.present(status, "button")
        except RuntimeError as error:
            driver.capture("page-actions-zoom")
            raise RuntimeError(
                f"{error}. Showing buttons: "
                f"{[item.get_name() for item in driver.showing_nodes() if item.get_role_name() == 'button']!r}"
            ) from error
        left, center, right = [
            driver.present(name, "button").get_component_iface().get_extents(Atspi.CoordType.WINDOW)
            for name in ("Zoom Out", zoom_visible(), "Zoom In")
        ]
        if min(left.width, right.width) < 32 or left.x + left.width > center.x or center.x + center.width > right.x:
            driver.capture("page-actions-zoom")
            raise RuntimeError(
                "Page Actions zoom controls do not fit: "
                f"{[(bounds.x, bounds.y, bounds.width, bounds.height) for bounds in (left, center, right)]!r}"
            )

    def zoom_focused(name):
        button = driver.present(name, "button")
        return button.get_state_set().contains(Atspi.StateType.FOCUSED)

    def zoom_visible():
        return next(
            (item.get_name() for item in driver.showing_nodes() if item.get_name().startswith("Reset Zoom, ")), None
        )

    def viewport():
        prefix = "/page-actions-width?"
        width = next((path.removeprefix(prefix) for path in reversed(driver.visited) if path.startswith(prefix)), "")
        return int(width) if width.isdigit() else None

    driver.launch(driver.origin + path)
    driver.present(page, "document web")
    driver.click("Set zoom draft", "button")
    driver.wait(lambda: driver.text(draft) == kept, "the live zoom draft")
    original_width = driver.wait(viewport, "the original page viewport")
    driver.focus(draft, "entry")
    show()
    driver.present("Reset Zoom, 100%", "button")
    driver.wait(lambda: zoom_focused("Zoom In"), "Zoom In to receive native focus")
    driver.key("Space")
    driver.wait(lambda: zoom_visible() not in (None, "Reset Zoom, 100%"), "Zoom In to update the Chromium percentage")
    driver.capture("page-actions-zoom")
    driver.key("Escape")
    driver.wait(lambda: not driver.find(status, "button"), "Escape to dismiss Page Actions")
    driver.wait(lambda: (viewport() or original_width) < original_width, "zoom to reduce the CSS viewport")
    if driver.text(draft) != kept:
        raise RuntimeError("Zoom In lost the live draft")
    show()
    driver.click(zoom_visible(), "button")
    driver.present("Reset Zoom, 100%", "button")
    driver.click("Zoom Out", "button")
    driver.wait(lambda: zoom_visible() not in (None, "Reset Zoom, 100%"), "Zoom Out to update the Chromium percentage")
    driver.key("Escape")
    driver.wait(lambda: (viewport() or original_width) > original_width, "zoom to expand the CSS viewport")
    show()
    driver.click(zoom_visible(), "button")
    driver.present("Reset Zoom, 100%", "button")
    checks = ["page-actions-committed-origin-and-real-zoom", "page-actions-escape-and-original-live-page"]
    if physical_outside:
        driver.capture("page-actions-outside")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        driver.wait(lambda: not driver.find(status, "button"), "physical outside dismissal")
        if driver.text("Outside count") != "0":
            raise RuntimeError("Dismissal clicked through to the page")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        driver.wait(lambda: driver.text("Outside count") == "1", "the same click to reach the uncovered page")
        checks.append("page-actions-outside-click-does-not-click-through")
    else:
        driver.key("Escape")
    driver.wait(lambda: viewport() == original_width, "reset to restore the CSS viewport")
    if driver.text(draft) != kept or driver.visited.count(path) != 1:
        raise RuntimeError("Page zoom replaced or reloaded the live Chromium document")

    driver.click("Navigate slowly", "link")
    driver.wait(lambda: "/page-actions-slow" in driver.visited, "the pending fixture request")
    driver.wait(lambda: not enabled(anchor), "Page Actions disabled during navigation")
    if driver.find(status, "button"):
        raise RuntimeError("Pending navigation exposed stale connection information")
    server.page_actions_release.set()
    driver.present(page, "document web")
    checks.append("page-actions-disabled-for-pending-navigation")
    driver.click("Reload", "button")
    driver.wait(lambda: driver.visited.count(path) == 2, "same-URL reload to reach Chromium")
    show()
    driver.key("Escape")
    driver.wait(lambda: not driver.find(status, "button"), "same-URL replacement to dismiss cleanly")
    driver.click("Failed document", "link")
    driver.wait(lambda: "/page-actions-fail" in driver.visited, "the failed navigation attempt")
    driver.wait(lambda: driver.find("Reload", "button"), "failed navigation to finish")
    if enabled(anchor) or driver.find(status, "button"):
        raise RuntimeError("Failed navigation kept stale Page Actions available")
    checks.append("page-actions-same-url-reload-and-failed-document")
    driver.close()
    return checks


def exercise_title_bar(driver):
    driver.launch(driver.origin + "/gs")
    driver.present("Aven Glance Source", "document web")
    driver.click("Set parent draft", "button")
    draft = "Glance parent draft"
    kept = "kept in parent"
    driver.wait(lambda: driver.text(draft) == kept, "the populated browser draft")
    address = "Not secure, 127.0.0.1"
    new_tab = "New Tab Ctrl+T"
    new_window = "New Window Ctrl+N"

    def bounds(name, role="button"):
        return driver.present(name, role).get_component_iface().get_extents(Atspi.CoordType.WINDOW)

    def menu(label="Hide Sidebar", *, capture=None):
        controls = [bounds(name) for name in ("Aven Menu", label, "Back", "Forward", "Reload", address, "Close window")]
        if not all(
            left.x + left.width <= right.x and left.width > 0
            for left, right in zip(controls[:-1], controls[1:], strict=True)
        ):
            raise RuntimeError("The title-bar controls overlap or do not follow the browsing order")
        if bounds("Aven Glance Source", "document web").y < controls[0].y + controls[0].height:
            raise RuntimeError("The live Chromium page overlaps the title bar")
        driver.wait_for_active_window()
        driver.click("Aven Menu", "button")
        if capture:
            driver.capture(capture)
        for name in (
            new_tab,
            new_window,
            "New Private Window Ctrl+Shift+N",
            "New Glance Alt+Ctrl+N",
            "Spaces",
            "Tabs",
            "Settings… Ctrl+Comma",
            "Close Window",
        ):
            driver.present(name, "menu item")

    menu(capture="title-bar-menu")

    def dismiss_menu():
        # Views puts its popup in an unnamed native menu frame while it owns
        # keyboard input. Verify the exact test-owned popup before sending keys.
        driver.present(new_window, "menu item")
        driver.input("key", "Escape")
        driver.wait(lambda: not driver.find(new_window, "menu item"), "Escape to dismiss the native menu")
        driver.wait_for_active_window()

    driver.input("key", "Down")
    dismiss_menu()
    driver.wait(lambda: driver.text(draft) == kept, "the retained draft after dismissing the menu")
    driver.click("Aven Menu", "button")
    driver.click(new_tab, "menu item")
    driver.present("Search or Enter URL", "entry")
    driver.key("Escape")
    driver.click("Hide Sidebar", "button")
    menu("Show Sidebar", capture="title-bar-hidden")
    dismiss_menu()
    driver.click("Show Sidebar", "button")
    driver.shortcut("s", "ctrl", "shift")
    driver.wait(
        lambda: bounds("Personal, current Space").x > bounds(address).x,
        "the sidebar to move to the right",
    )
    menu()
    dismiss_menu()
    driver.capture("title-bar-right")
    if driver.text(draft) != kept or driver.visited.count("/gs") != 1:
        raise RuntimeError("Title bar actions lost the live draft or reloaded its page")

    driver.create("Space", "Research")
    driver.click("Aven Menu", "button")
    driver.click("Spaces", "menu item")
    driver.click("Personal", "check menu item")
    driver.present("Personal, current Space", "button")
    driver.present("Aven Glance Source", "document web")
    driver.open("/notes", "Aven Notes Fixture")
    driver.click("Aven Menu", "button")
    driver.click("Tabs", "menu item")
    driver.click("Aven Glance Source", "check menu item")
    driver.present("Aven Glance Source", "document web")
    if driver.text(draft) != kept or driver.visited.count("/gs") != 1:
        raise RuntimeError("Menu selection replaced the original live Chromium page")
    driver.close()
    return [
        "title-bar-layout-and-native-menu",
        "title-bar-keyboard-dismiss-and-real-new-tab",
        "title-bar-both-docks-and-hidden-preserve-live-page",
        "title-bar-space-and-tab-submenus-retain-chromium-page",
    ]


def exercise_glance(driver):
    browser = "Aven"
    glance = "Glance — Aven"
    source = "Aven Glance Source"
    protected = "/gp"
    workspace = driver.data / "AvenPrototype" / "Workspace.json"
    personal, work, personal_space, project, tab = (str(uuid.uuid4()).upper() for _ in range(5))
    workspace.parent.mkdir()
    workspace.write_text(
        json.dumps(
            {
                "version": 1,
                "profiles": [{"id": personal, "name": "Personal"}, {"id": work, "name": "Work"}],
                "spaces": [
                    {
                        "id": personal_space,
                        "name": "Personal",
                        "symbol": "circle.fill",
                        "profileID": personal,
                        "tabs": [],
                    },
                    {
                        "id": project,
                        "name": "Project",
                        "symbol": "circle.fill",
                        "profileID": work,
                        "tabs": [{"id": tab, "url": driver.origin + "/gs", "title": source, "pinned": False}],
                        "selectedTabID": tab,
                    },
                ],
                "selectedSpaceID": project,
                "websiteProfiles": {"localhost": personal},
            }
        ),
        encoding="utf-8",
    )
    driver.launch()
    driver.frame_scope = browser
    driver.present(source, "document web")
    driver.present("Project, current Space", "button")
    driver.click("Set parent draft", "button")
    driver.wait(lambda: driver.text("Glance parent draft") == "kept in parent", "the parent draft")
    before = workspace.read_bytes()
    requests = list(driver.visited)
    driver.shortcut("n", "ctrl", "alt")
    driver.frame_scope = glance
    driver.wait_for_active_window()
    field = driver.present("Glance address", "entry")
    driver.present("Profile: Work", "button")
    driver.wait(lambda: field.get_state_set().contains(Atspi.StateType.FOCUSED), "blank Glance address focus")
    driver.capture("glance-blank")
    if (
        workspace.read_bytes() != before
        or requests != driver.visited
        or any(node.get_role_name() == "document web" for node in driver.showing_nodes())
    ):
        raise RuntimeError("Opening a blank Glance issued a request or changed the Workspace")

    def glance_size():
        frame = driver.present(glance, "frame")
        bounds = frame.get_component_iface().get_extents(Atspi.CoordType.WINDOW)
        return bounds.width, bounds.height

    driver.present("Close Glance", "button")
    driver.present("Minimize Glance", "button")
    original_width, original_height = glance_size()
    driver.click("Maximize Glance", "button")
    driver.present("Restore Glance", "button")
    driver.wait(lambda: glance_size()[0] > original_width, "maximized Glance width")
    driver.capture("glance-maximized")
    driver.click("Restore Glance", "button")
    driver.present("Maximize Glance", "button")
    driver.wait(lambda: glance_size() == (original_width, original_height), "restored Glance dimensions")
    driver.edit("Glance address", driver.origin.replace("127.0.0.1", "localhost") + "/gb")
    driver.key("Return")
    driver.present("This address requires a different profile.")
    if "/gb" in driver.visited:
        raise RuntimeError("Glance requested a URL assigned to another profile")
    driver.edit("Glance address", driver.origin + protected)
    driver.key("Return")
    driver.present("Aven Glance Protected", "document web")
    driver.present("Work cookie retained")
    driver.click("Set Glance draft", "button")
    driver.wait(lambda: driver.text("Glance draft") == "kept in glance", "the Glance draft")
    driver.shortcut("l", "ctrl")
    driver.present("Glance address", "entry")
    driver.key("Escape")
    driver.present("Aven Glance Protected", "document web")
    driver.capture("glance-live")

    driver.frame_scope = browser
    driver.click("Create New", "button")
    driver.click("New Glance", "menu item")
    driver.frame_scope = glance
    driver.wait_for_active_window()
    if driver.text("Glance draft") != "kept in glance" or driver.visited.count(protected) != 1:
        raise RuntimeError("Repeating New Glance replaced or reloaded the existing page")
    driver.click("Close Glance", "button")
    driver.present("Stay on Page", "button")
    for name in ("Minimize Glance", "Maximize Glance", "Close Glance"):
        control = driver.find(name, "button")
        if control and control.get_state_set().contains(Atspi.StateType.SENSITIVE):
            raise RuntimeError(f"{name} remained interactive while the close prompt was open")
    driver.capture("glance-unload")
    driver.click("Stay on Page", "button")
    driver.wait(lambda: not driver.find("Stay on Page", "button"), "Glance close veto")
    if driver.text("Glance draft") != "kept in glance":
        raise RuntimeError("Declining Glance close destroyed the page draft")
    driver.frame_scope = browser
    driver.click("Close window", "button")
    driver.wait(lambda: not driver.find(source, "document web"), "the parked regular window")
    driver.frame_scope = glance
    driver.shortcut("w", "ctrl")
    driver.present("Leave Page", "button")
    driver.click("Leave Page", "button")
    driver.wait(lambda: not driver.find(glance, "frame"), "Glance closed")
    driver.frame_scope = browser
    driver.present(source, "document web")
    driver.wait_for_active_window()
    if driver.text("Glance parent draft") != "kept in parent" or workspace.read_bytes() != before:
        raise RuntimeError("Glance changed the parent tab, profile, draft or Workspace")
    for _ in range(2):
        driver.click("Create New", "button")
        driver.click("New Glance", "menu item")
        driver.frame_scope = glance
        driver.wait_for_active_window()
        driver.present("Glance address", "entry")
        driver.shortcut("w", "ctrl")
        driver.wait(lambda: not driver.find(glance, "frame"), "blank Glance closed")
        driver.frame_scope = browser
        driver.present(source, "document web")
    if driver.text("Glance parent draft") != "kept in parent" or workspace.read_bytes() != before:
        raise RuntimeError("Reopening and closing blank Glance changed the parent or Workspace")
    driver.close()

    # Exercise the minimize action independently. On Wayland the compositor
    # owns window selection after minimizing, so this fixture only checks
    # the transition away from Glance.
    driver.launch()
    driver.shortcut("n", "ctrl", "alt")
    driver.frame_scope = glance
    driver.wait_for_active_window()
    driver.click("Minimize Glance", "button")
    driver.frame_scope = browser
    driver.wait_for_active_window()
    return [
        "glance-blank-profile-focus-and-no-request",
        "glance-current-profile-cookie-and-mismatch-denial",
        "glance-reuses-window-and-preserves-drafts-through-veto-and-parent-park",
        "glance-blank-native-close-releases-session",
        "glance-integrated-caption-maximize-restore-and-modal-guard",
        "glance-integrated-minimize-returns-focus-to-parent",
    ]


def exercise_private_window(driver):
    regular = "Aven"
    private = "Aven — Private Browsing"
    draft_page = "/aven-private-draft-sentinel"
    second_page = "/aven-private-second-sentinel"
    driver.launch(driver.origin + "/regular-private-fixture")
    driver.frame_scope = regular
    driver.present("Aven Regular Private Control", "document web")
    driver.edit("Regular draft", "retained regular draft")
    driver.shortcut("s", "ctrl", "shift")
    workspace = driver.data / "AvenPrototype" / "Workspace.json"
    saved = workspace.read_bytes()
    driver.shortcut("n", "ctrl", "shift")
    driver.frame_scope = private
    driver.wait_for_active_window()
    driver.present("New Private Tab", "button")
    driver.present("Private Browsing", "button")
    driver.capture("private-empty")
    driver.shortcut("t", "ctrl")
    driver.edit("Search or Enter URL", driver.origin + draft_page)
    row = driver.wait(
        lambda: next(
            (
                item
                for item in driver.showing_nodes()
                if item.get_role_name() == "button" and (draft_page in item.get_name() or item.get_name() == "Open URL")
            ),
            None,
        ),
        "ranked private address result",
    )
    click = row.get_action_iface()
    if not click or not click.do_action(0):
        raise RuntimeError("Could not activate the ranked private address result")
    driver.present("Aven Private Draft", "document web")
    driver.present("Private data: empty, regular data: empty")
    driver.click("Set private site data", "button")
    driver.present("Private data: present, regular data: empty")
    driver.shortcut("t", "ctrl")
    driver.shortcut("n", "ctrl", "shift")
    driver.wait_for_active_window()
    if driver.find("Search or Enter URL", "entry") or driver.visited.count(draft_page) != 1:
        raise RuntimeError("A repeated private-window or New Tab action created or reloaded content")
    driver.click("Open forbidden private popup", "link")
    driver.click("Open external protocol", "link")
    driver.click("Download private fixture", "link")
    driver.wait(
        lambda: "/aven-private-fixture-attachment" in driver.visited,
        "the Chromium attachment response",
    )
    if "/must-not-reach" in driver.visited:
        raise RuntimeError("A private new-window gesture bypassed the one-page boundary")
    driver.edit("Private draft", "retained private draft")
    driver.capture("private-page")
    driver.shortcut("l", "ctrl")
    driver.edit("Search or Enter URL", driver.origin + second_page)
    driver.key("Escape")
    driver.present("Aven Private Draft", "document web")
    if driver.text("Private draft") != "retained private draft" or second_page in driver.visited:
        raise RuntimeError("Cancelling the private command replaced the live page")
    driver.shortcut("l", "ctrl")
    driver.edit("Search or Enter URL", driver.origin + second_page)
    driver.submit_address()
    driver.present("Stay on Page", "button")
    driver.key("Escape")
    if driver.text("Private draft") != "retained private draft":
        raise RuntimeError("Vetoing private navigation lost the draft")

    driver.click("Close Private Window", "button")
    driver.present("Stay on Page", "button")
    driver.capture("private-beforeunload")
    driver.click("Stay on Page", "button")
    driver.wait(lambda: not driver.find("Stay on Page", "button"), "private close veto")
    if driver.text("Private draft") != "retained private draft" or driver.visited.count(draft_page) != 1:
        raise RuntimeError("Vetoing private close lost the draft or reloaded the page")

    # A caption close on the regular host parks it while the private widget is live.
    driver.frame_scope = regular
    driver.click("Close window", "button")
    driver.wait(lambda: not driver.find("Aven Regular Private Control", "document web"), "parked regular host")
    driver.frame_scope = private
    driver.click("Close Private Window", "button")
    driver.present("Leave Page", "button")
    driver.click("Leave Page", "button")
    driver.wait(lambda: not driver.find(private, "frame"), "closed private window")
    driver.frame_scope = regular
    driver.present("Aven Regular Private Control", "document web")
    driver.wait_for_active_window()
    if driver.text("Regular draft") != "retained regular draft":
        raise RuntimeError("Closing private browsing replaced the parked regular page")
    if workspace.read_bytes() != saved:
        raise RuntimeError("Private browsing wrote the regular Workspace")

    driver.click("Create New", "button")
    driver.click("New Private Window", "menu item")
    driver.frame_scope = private
    driver.wait_for_active_window()
    driver.present("New Private Tab", "button")
    driver.click("New Private Tab", "button")
    driver.edit("Search or Enter URL", driver.origin + draft_page)
    driver.submit_address()
    driver.present("Aven Private Draft", "document web")
    driver.present("Private data: empty, regular data: empty")
    driver.capture("private-reopened")
    driver.shortcut("l", "ctrl")
    driver.edit("Search or Enter URL", driver.origin + second_page)
    driver.submit_address()
    driver.present("Aven Private Second", "document web")
    driver.click("Back", "button")
    driver.present("Aven Private Draft", "document web")
    driver.present("Private data: empty, regular data: empty")
    driver.click("Close Private Window", "button")
    driver.wait(lambda: not driver.find(private, "frame"), "second private close")
    driver.frame_scope = regular
    driver.present("Aven Regular Private Control", "document web")
    driver.close()

    root = workspace.parent
    checks = (
        ("Cookies", "select name from cookies where host_key = '127.0.0.1'", "aven_regular_private_control"),
        (
            "History",
            "select url from urls where url like 'http://127.0.0.1:%'",
            driver.origin + "/regular-private-fixture",
        ),
    )
    for filename, query, expected in checks:
        database = next(root.rglob(filename))
        with sqlite3.connect(f"file:{database}?mode=ro", uri=True) as connection:
            values = [row[0] for row in connection.execute(query)]
        if set(values) != {expected}:
            raise RuntimeError(f"Unexpected persistent fixture state in {filename}: {values!r}")
    for directory in root.rglob("Local Storage"):
        for file in directory.rglob("*"):
            if file.is_file() and b"aven_private_storage_sentinel" in file.read_bytes():
                raise RuntimeError("Private local storage reached the regular data directory")
    if any(root.rglob("aven-fixture.txt")) or (root / "Downloads").exists():
        raise RuntimeError("Private download produced a durable file")
    driver.launch()
    driver.present("Aven Regular Private Control", "document web")
    if workspace.read_bytes() != saved:
        raise RuntimeError("Private state changed the regular Workspace after restart")
    driver.close()
    return [
        "private-native-single-window-and-ranked-result",
        "private-existing-page-command-cancel-and-veto",
        "private-beforeunload-retains-renderer-and-restores-parked-regular",
        "private-reopen-empty-and-no-persisted-regular-markers",
        "private-active-page-navigation-and-chromium-history",
    ]


def exercise_private_unavailable(driver):
    driver.launch(driver.origin + "/notes", switches=("--remote-debugging-port=invalid",))
    driver.shortcut("n", "ctrl", "shift")
    driver.present("Private browsing is unavailable with the current browser flags.")
    if driver.find("Aven — Private Browsing", "frame"):
        raise RuntimeError("An unsupported invocation opened private browsing")
    driver.close()
    driver.launch()
    driver.present("Aven Notes Fixture", "document web")
    driver.create("Profile", "Work")
    driver.create("Space", "Research", "New Space in Work")
    driver.present("Research, current Space", "button")
    saved = driver.workspace()
    driver.shortcut("n", "ctrl", "shift")
    driver.present("Private browsing is available from the default profile only.")
    if driver.find("Aven — Private Browsing", "frame") or driver.workspace() != saved:
        raise RuntimeError("A nondefault profile opened private browsing or changed its workspace")
    driver.close()
    return ["private-incompatible-flags-and-nondefault-profile-denied"]


def exercise_regular_windows(driver):
    root = "Aven"
    child = "Aven — New Window"
    driver.launch(driver.origin + "/notes")
    driver.frame_scope = root
    driver.present("Aven Notes Fixture", "document web")
    driver.create("Space", "Research")
    driver.present("Research, current Space", "button")
    driver.open("/quick-promotion-start", "Aven Preview Start")
    driver.click("Continue to a form", "link")
    driver.present("Aven Preview Draft", "document web")
    driver.edit("Promotion draft", "live draft between windows")
    first_workspace = driver.workspace()
    initial_requests = driver.visited.count("/quick-promotion-form")
    driver.shortcut("n", "ctrl")
    driver.frame_scope = child
    driver.wait_for_active_window()
    field = driver.present("Search or Enter URL", "entry")
    if not field.get_state_set().contains(Atspi.StateType.FOCUSED):
        raise RuntimeError("New window command field did not receive focus")
    driver.capture("regular-window-command")
    driver.edit("Search or Enter URL", "aven preview draft")
    driver.present("Aven Preview Draft  ·  Switch to Tab", "button")
    driver.click("Aven Preview Draft  ·  Switch to Tab", "button")
    driver.present("Aven Preview Draft", "document web")
    driver.present("Research, current Space", "button")
    if driver.text("Promotion draft") != "live draft between windows":
        raise RuntimeError("Opening an existing tab in the child lost the draft")
    if driver.visited.count("/quick-promotion-form") != initial_requests:
        raise RuntimeError("Opening the existing tab repeated the navigation request")
    driver.capture("regular-window-draft")
    driver.frame_scope = root
    driver.present("Tab is in another window", "button")
    if driver.find("Aven Preview Draft", "document web"):
        raise RuntimeError("The live Chromium page was exposed in both windows")
    for previous, destination in ((child, root), (root, child)):
        driver.frame_scope = previous
        driver.shortcut("Tab", "alt")
        driver.frame_scope = destination
        driver.wait_for_active_window()
        try:
            driver.present("Aven Preview Draft", "document web")
        except RuntimeError as error:
            driver.capture("regular-window-rehost-diagnostic")
            names = [(item.get_name(), item.get_role_name()) for item in driver.showing_nodes()]
            raise RuntimeError(f"{error}. Expected active {destination}, views: {names!r}") from error
        if driver.text("Promotion draft") != "live draft between windows":
            raise RuntimeError("Activating the other Aven window did not return the original renderer")
    driver.click("Personal", "button")
    driver.present("Personal, current Space", "button")
    bounds = driver.present(child, "frame").get_component_iface().get_extents(Atspi.CoordType.SCREEN)
    if bounds.width <= 0 or bounds.height <= 0:
        raise RuntimeError("The child did not have valid native frame bounds")
    driver.open("/report", "Aven Report Fixture")
    if driver.visited.count("/report") != 1:
        raise RuntimeError("The independently opened child tab did not navigate exactly once")
    if driver.workspace()["selectedSpaceID"] != first_workspace["selectedSpaceID"]:
        raise RuntimeError("The child changed the primary's saved Space selection")
    driver.click("Research", "button")
    driver.present("Aven Preview Draft", "document web")
    if driver.text("Promotion draft") != "live draft between windows":
        raise RuntimeError("An independent child Space switch lost the draft")
    driver.click("Close window", "button")
    driver.wait(lambda: not driver.find(child, "frame"), "the child to close")
    driver.frame_scope = root
    driver.present("Aven Preview Draft", "document web")
    if driver.text("Promotion draft") != "live draft between windows":
        raise RuntimeError("Child close retired the live draft")
    driver.wait_for_active_window()
    driver.edit("Promotion draft", "")
    driver.click("Back", "button")
    driver.present("Aven Preview Start", "document web")
    driver.click("Forward", "button")
    driver.present("Aven Preview Draft", "document web")
    driver.shortcut("n", "ctrl")
    driver.frame_scope = child
    driver.wait_for_active_window()
    driver.present("Search or Enter URL", "entry")
    driver.frame_scope = root
    frame = driver.present(root, "frame")
    driver.click("Close window", "button")

    def no_primary_content():
        return not driver.find("Aven Preview Draft", "document web") and not driver.find("Close window", "button")

    try:
        driver.wait(no_primary_content, "the primary browser controls and page to hide")
    finally:
        driver.capture("regular-window-primary-hidden")
        try:
            states = frame.get_state_set()
            print(
                "Hidden primary states:",
                {name: states.contains(getattr(Atspi.StateType, name)) for name in ("ACTIVE", "SHOWING", "VISIBLE")},
                flush=True,
            )
        except GLib.Error:
            print("The hidden primary frame was removed from AT-SPI.", flush=True)
    driver.frame_scope = child
    driver.present("Search or Enter URL", "entry")
    driver.shortcut("F4", "alt")
    driver.frame_scope = root
    driver.present("Aven Preview Draft", "document web")
    driver.close()
    return [
        "regular-window-ctrl-n-inherits-space-and-command-focus",
        "regular-window-exclusive-live-renderer",
        "regular-window-activation-round-trip",
        "regular-window-child-space-selection-is-independent",
        "regular-window-child-close-preserves-draft-and-history",
        "regular-window-last-child-returns-hidden-primary",
    ]


def exercise_show_in_new_window(driver):
    root, child = "Aven", "Aven — New Window"
    driver.launch(driver.origin + "/quick-promotion-start")
    driver.frame_scope = root
    driver.present("Aven Preview Start", "document web")
    driver.click("Continue to a form", "link")
    driver.present("Aven Preview Draft", "document web")
    driver.edit("Promotion draft", "original tab draft")
    driver.open("/notes", "Aven Notes Fixture")
    before = driver.workspace()
    requests_before = driver.visited.count("/quick-promotion-form")
    driver.click("Options for Aven Preview Draft", "button")
    driver.click("Show in New Window", "menu item")
    driver.frame_scope = child
    driver.wait_for_active_window()
    driver.present("Aven Preview Draft", "document web")
    driver.present("Aven Preview Draft, selected", "button")
    if driver.find("Search or Enter URL", "entry") or driver.text("Promotion draft") != "original tab draft":
        raise RuntimeError("The explicit tab command did not activate the original live page")
    if driver.visited.count("/quick-promotion-form") != requests_before:
        raise RuntimeError("Opening the tab in another window issued a duplicate request")
    driver.capture("regular-window-draft")
    driver.frame_scope = root
    driver.present("Aven Notes Fixture, selected", "button")
    root_space = before["spaces"][0]
    after = driver.workspace()["spaces"][0]
    if after["selectedTabID"] != root_space["selectedTabID"] or {tab["id"] for tab in after["tabs"]} != {
        tab["id"] for tab in root_space["tabs"]
    }:
        raise RuntimeError("The explicit tab command changed primary selection or duplicated a durable tab")
    driver.frame_scope = child
    driver.click("Close window", "button")
    driver.wait(lambda: not driver.find(child, "frame"), "the explicit child to close")
    driver.frame_scope = root
    driver.present("Aven Notes Fixture", "document web")
    driver.click("Aven Preview Draft", "button")
    driver.present("Aven Preview Draft", "document web")
    if driver.text("Promotion draft") != "original tab draft":
        raise RuntimeError("Closing the explicit child lost the draft")
    driver.wait_for_active_window()
    driver.edit("Promotion draft", "")
    driver.click("Back", "button")
    driver.present("Aven Preview Start", "document web")
    driver.click("Forward", "button")
    driver.present("Aven Preview Draft", "document web")
    driver.close()
    return [
        "show-tab-in-new-window-without-command-bar",
        "show-tab-in-new-window-keeps-primary-selection-and-tab-ids",
        "show-tab-in-new-window-keeps-renderer-and-history",
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("output", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--profiles", action="store_true")
    mode.add_argument("--find", action="store_true")
    mode.add_argument("--downloads", action="store_true")
    mode.add_argument("--download-controls", action="store_true")
    mode.add_argument("--split", action="store_true")
    mode.add_argument("--split-command", action="store_true")
    mode.add_argument("--quick-view", action="store_true")
    mode.add_argument("--space-theme", action="store_true")
    mode.add_argument("--space-identity", action="store_true")
    mode.add_argument("--recent-tabs", action="store_true")
    mode.add_argument("--recent-tabs-pointer", action="store_true")
    mode.add_argument("--recent-tabs-paging", action="store_true")
    mode.add_argument("--settings", action="store_true")
    mode.add_argument("--website-profiles", action="store_true")
    mode.add_argument("--website-profile-routing", action="store_true")
    mode.add_argument("--title-bar", action="store_true")
    mode.add_argument("--page-actions", action="store_true")
    mode.add_argument("--glance", action="store_true")
    mode.add_argument("--archive", action="store_true")
    mode.add_argument("--reopen-closed", action="store_true")
    mode.add_argument("--regular-windows", action="store_true")
    mode.add_argument("--private-window", action="store_true")
    mode.add_argument("--private-unavailable", action="store_true")
    mode.add_argument("--show-in-new-window", action="store_true")
    mode.add_argument("--quick-promotion", action="store_true")
    mode.add_argument("--quick-promotion-rollback", action="store_true")
    options = parser.parse_args()
    options.output.mkdir(parents=True, exist_ok=True)
    Atspi.init()
    with (
        tempfile.TemporaryDirectory(prefix="aven-workspace-e2e-", ignore_cleanup_errors=True) as data,
        ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server,
        (options.output / "browser.log").open("wb") as log,
    ):
        threading.Thread(target=server.serve_forever, daemon=True).start()
        server.visited = []
        server.profile_requests = []
        driver = Driver(
            options.executable.resolve(), Path(data), f"http://127.0.0.1:{server.server_port}", log, server.visited
        )
        result = {
            "passed": False,
            "architecture": platform.machine(),
            "os": platform.freedesktop_os_release()["PRETTY_NAME"],
            "wayland_display": os.environ.get("WAYLAND_DISPLAY"),
            "executable": str(driver.executable),
        }
        try:
            test = next(
                (
                    run
                    for enabled, run in (
                        (options.find, exercise_find),
                        (options.profiles, exercise_profiles),
                        (options.downloads, exercise_downloads),
                        (options.download_controls, exercise_download_controls),
                        (options.split, exercise_split),
                        (options.split_command, exercise_split_command),
                        (options.quick_view, exercise_quick_view),
                        (options.space_theme, exercise_space_theme),
                        (options.space_identity, exercise_space_identity),
                        (options.recent_tabs, exercise_recent_tabs),
                        (
                            options.recent_tabs_pointer,
                            lambda driver: exercise_recent_tabs(driver, physical_outside=True),
                        ),
                        (options.recent_tabs_paging, exercise_recent_tabs_paging),
                        (options.settings, exercise_settings),
                        (options.website_profiles, exercise_website_profiles),
                        (
                            options.website_profile_routing,
                            lambda driver: exercise_website_profiles(driver, server=server),
                        ),
                        (options.glance, exercise_glance),
                        (options.title_bar, exercise_title_bar),
                        (options.page_actions, lambda driver: exercise_page_actions(driver, server)),
                        (options.archive, lambda driver: exercise_archive(driver, server)),
                        (options.reopen_closed, exercise_reopen_closed),
                        (options.regular_windows, exercise_regular_windows),
                        (options.private_window, exercise_private_window),
                        (options.private_unavailable, exercise_private_unavailable),
                        (options.show_in_new_window, exercise_show_in_new_window),
                        (options.quick_promotion, exercise_quick_promotion),
                        (
                            options.quick_promotion_rollback,
                            lambda driver: exercise_quick_promotion(driver, block_save=True),
                        ),
                    )
                    if enabled
                ),
                exercise,
            )
            result["checks"] = test(driver)
            if options.downloads:
                result["fixture_sha256"] = hashlib.sha256(ATTACHMENT).hexdigest()
            result["passed"] = True
        except Exception as error:
            result["error"] = str(error)
            raise
        finally:
            try:
                driver.stop()
            finally:
                if options.profiles:
                    result["storage_paths"] = driver.storage_files()
                (options.output / "result.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
                driver.input_path.unlink(missing_ok=True)
                driver.ack_path.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
