"""Exercise a pinned Chromium Aven build in the signed-in Ubuntu Wayland session."""

import argparse
import json
import os
import platform
import socket
import struct
import subprocess
import tempfile
import threading
import time
import uuid
from contextlib import ExitStack, closing, contextmanager
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlsplit

PAGES = {
    "personal": ("Personal Draft", "Personal"),
    "work": ("Work Draft", "Work"),
    "shared": ("Shared Work", "Work"),
}
BLOCKED_PATH = "/must-not-reach"


def fixture_id():
    return str(uuid.uuid4()).upper()


def seed_workspace(data, origin, *, personal_origin=None):
    profile_ids = {name: fixture_id() for name in ("Personal", "Work")}
    spaces = {}
    for key, (title, profile) in PAGES.items():
        page_origin = (personal_origin or origin) if key == "personal" else origin
        tab = {"id": fixture_id(), "url": f"{page_origin}/{key}", "title": title, "pinned": False}
        spaces[key] = {
            "id": fixture_id(),
            "name": title,
            "symbol": "house.fill" if key == "personal" else "briefcase.fill",
            "profileID": profile_ids[profile],
            "tabs": [tab],
            "selectedTabID": tab["id"],
        }
    workspace = {
        "version": 1,
        "profiles": [{"id": value, "name": name} for name, value in profile_ids.items()],
        "spaces": list(spaces.values()),
        "selectedSpaceID": spaces["personal"]["id"],
        "websiteProfiles": {"localhost": profile_ids["Work"]},
    }
    path = data / "Default" / "Workspace.json"
    path.parent.mkdir()
    with path.open("x", encoding="utf-8") as stream:
        json.dump(workspace, stream)
    return spaces


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.requests.append(self.path)
        if self.path == "/route":
            self.send_response(302)
            self.send_header("Location", f"http://localhost:{self.server.server_port}{BLOCKED_PATH}")
            self.end_headers()
            return
        key = self.path.removeprefix("/")
        if key in PAGES:
            title, marker = PAGES[key]
            token = uuid.uuid4().hex
            identity = f"{key}/{token}"
            self.server.loads[key].append(token)
            self.respond(f"""<!doctype html><meta charset=utf-8><title>{title}</title>
<style>body {{ background: #dce8f0; color: #17222b; font: 20px system-ui; padding: 3rem; }}</style>
<h1>{title}</h1><label>{title} field <input id=draft></label>
<button id=save>Save {marker} marker</button><a href=/route>Follow profile redirect</a>
<p>Juniper juniper juniper</p><p id=state></p>
<script>
const record = (event, detail = '') => navigator.sendBeacon('/event/' + event + '/{identity}/' + detail);
function report() {{
  const values = [localStorage.getItem('smoke-marker') || 'empty',
    document.cookie.match(/(?:^|; )smoke-marker=([^;]+)/)?.[1] || 'empty'];
  state.textContent = 'Storage: ' + values.join(', cookie: ');
  record('storage', values.join('|'));
}}
save.onclick = () => {{
  localStorage.setItem('smoke-marker', '{marker}');
  document.cookie = 'smoke-marker={marker}; Path=/; Max-Age=3600; SameSite=Lax';
  report();
}};
window.addEventListener('beforeunload', event => {{
  if (draft.value) {{
    record('check');
    event.preventDefault();
    event.returnValue = '';
  }}
}});
window.addEventListener('pagehide', () => record('retired'));
report();
</script>""")
        elif self.path == "/allowed":
            self.respond("<!doctype html><title>Allowed Profile Address</title><h1>Allowed</h1>")
        elif self.path == "/probe":
            self.respond("<!doctype html><title>Route Probe</title><a href=/route>Follow profile redirect</a>")
        elif self.path == BLOCKED_PATH:
            self.respond("<!doctype html><title>Wrong Profile Reached</title>")
        else:
            self.send_error(404)

    def respond(self, page):
        content = page.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def do_POST(self):
        if not self.path.startswith("/event/"):
            self.send_error(404)
            return
        self.server.events.append(unquote(self.path))
        self.send_response(204)
        self.end_headers()

    def log_message(self, *_args):
        pass


def fixture_server(shared=None):
    server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    if shared is None:
        server.requests = []
        server.loads = {key: [] for key in PAGES}
        server.events = []
    else:
        server.requests, server.loads, server.events = shared.requests, shared.loads, shared.events
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def origin_for(server):
    return f"http://127.0.0.1:{server.server_port}"


def fixture_request(url, *, post=False, timeout=3):
    """Read the local page directly, without a proxy or redirect handler."""
    page = urlsplit(url)
    if not page.port or page.netloc != f"127.0.0.1:{page.port}" or page.scheme != "http" or page.query or page.fragment:
        raise ValueError("Expected a pinned fixture page")
    with closing(HTTPConnection("127.0.0.1", page.port, timeout=timeout)) as connection:
        connection.request("POST" if post else "GET", page.path, body=b"" if post else None)
        with connection.getresponse() as response:
            if response.status != (204 if post else 200):
                raise RuntimeError(f"Unexpected pinned fixture status {response.status}")
            return response.read()


@contextmanager
def page_fixtures(distinct_origins):
    with ExitStack() as stack:
        server = stack.enter_context(fixture_server())
        stack.callback(server.shutdown)
        personal_origin = None
        if distinct_origins:
            personal = stack.enter_context(fixture_server(server))
            stack.callback(personal.shutdown)
            personal_origin = origin_for(personal)
        yield server, personal_origin


def self_test(output, distinct_origins=False):
    arguments = (b"/tmp/aven/chrome", b"--type=renderer", b"--user-data-dir=/tmp/aven-fixture")
    assert process_arguments(b"\0".join(arguments) + b"\0") == arguments
    assert process_arguments(b" ".join(arguments) + b"\0") == arguments
    with tempfile.TemporaryDirectory(prefix="aven-pinned-seed-") as root, page_fixtures(distinct_origins) as fixtures:
        server, personal_origin = fixtures
        data = Path(root)
        service = data / "test.service"
        scope = data / "app-org.chromium.Chromium-42.scope"
        service.mkdir()
        scope.mkdir()
        (service / "cgroup.procs").write_text("42 43")
        assert smoke_processes(service, service, 42) == {"42", "43"}
        (service / "cgroup.procs").write_text("43")
        (scope / "cgroup.procs").write_text("42 44")
        assert smoke_processes(service, scope, 42) == {"42", "43", "44"}
        (scope / "cgroup.procs").write_text("44")
        for wrong in (scope, service, data / "app-org.chromium.Chromium-41.scope"):
            try:
                smoke_processes(service, wrong, 42)
            except RuntimeError:
                pass
            else:
                raise AssertionError("Unowned process group accepted")
        origin = origin_for(server)
        spaces = seed_workspace(data, origin, personal_origin=personal_origin)
        path = data / "Default" / "Workspace.json"
        workspace = json.loads(path.read_text(encoding="utf-8"))
        assert workspace["spaces"] == list(spaces.values())
        assert workspace["websiteProfiles"]["localhost"] == spaces["work"]["profileID"]
        assert spaces["work"]["profileID"] == spaces["shared"]["profileID"] != spaces["personal"]["profileID"]
        if distinct_origins:
            assert personal_origin != origin
            assert spaces["personal"]["tabs"][0]["url"] == f"{personal_origin}/personal"
        for key, space in spaces.items():
            assert PAGES[key][0].encode() in fixture_request(space["tabs"][0]["url"])
        assert all(len(loads) == 1 for loads in server.loads.values())
        if output:
            with output.open("xb") as stream:
                stream.write(path.read_bytes())
    print("Pinned fixture seed and loopback pages passed; Chromium was not launched.")


def check_session(executable):
    if platform.machine() not in {"aarch64", "arm64"} or os.getuid() == 0:
        raise RuntimeError("Use the signed-in Ubuntu ARM64 user session.")
    if executable.name != "chrome" or not os.access(executable, os.X_OK) or not executable.is_file():
        raise RuntimeError("Pass the staged pinned Chromium chrome executable.")
    with executable.open("rb") as stream:
        header = stream.read(20)
    if len(header) != 20 or header[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", header, 18)[0] != 183:
        raise RuntimeError("The staged executable is not ARM64 ELF.")
    if not (executable.parent / "libAvenCoreDesktopBridge.so").is_file():
        raise RuntimeError("Stage the ARM64 Swift bridge beside chrome.")
    runtime = Path(os.environ["XDG_RUNTIME_DIR"]).resolve()
    display = os.environ["WAYLAND_DISPLAY"]
    if (
        Path(display).name != display
        or runtime.stat().st_uid != os.getuid()
        or os.environ.get("DBUS_SESSION_BUS_ADDRESS") != f"unix:path={runtime}/bus"
    ):
        raise RuntimeError("Use the signed-in user's Wayland and D-Bus sockets.")
    for address in (runtime / display, runtime / "bus"):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(2)
            client.connect(str(address))


def wait_until(predicate, context, timeout=12):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.05)
    raise RuntimeError(f"Timed out waiting for {context}")


def process_start(pid):
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        return int(fields[19])
    except FileNotFoundError:
        return None


def smoke_processes(cgroup, browser_group, pid):
    """Collect just the test service and the browser's exact XDG application scope."""
    members = set((cgroup / "cgroup.procs").read_text(encoding="utf-8").split())
    scope = cgroup.with_name(f"app-org.chromium.Chromium-{pid}.scope")
    if browser_group == cgroup:
        if str(pid) not in members:
            raise RuntimeError("The browser is missing from its test service.")
        return members
    if browser_group != scope or str(pid) in members:
        raise RuntimeError("The browser moved outside its expected application scope.")
    # Chromium 159 can move existing renderer processes as well as the UI process.
    moved = set((scope / "cgroup.procs").read_text(encoding="utf-8").split())
    if str(pid) not in moved:
        raise RuntimeError("The application scope does not own the test browser.")
    return members | moved


def process_arguments(command_line):
    arguments = tuple(arg for arg in command_line.split(b"\0") if arg)
    # Chromium rewrites argv as a single space-separated Linux process title.
    return tuple(arguments[0].split()) if len(arguments) == 1 else arguments


def browser_driver():
    from gi.repository import GLib
    from workspace_e2e import Atspi, Driver, nodes

    class PinnedDriver(Driver):
        browser_start = None
        executable_stat = None
        force_high_contrast = False

        def field_focused(self, field):
            return field.get_state_set().contains(Atspi.StateType.FOCUSED)

        def launch(self, url=None):
            if url is not None:
                raise RuntimeError("Pinned smoke launches only the disposable saved fixture.")
            self.executable_stat = self.executable.stat()
            self.unit = f"aven-pinned-smoke-{uuid.uuid4().hex}"
            subprocess.run(
                [
                    "systemd-run",
                    "--user",
                    "--quiet",
                    "--remain-after-exit",
                    f"--unit={self.unit}",
                    f"--working-directory={self.executable.parent}",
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
                    str(self.executable),
                    "--aven-desktop",
                    "--aven-desktop-swift",
                    "--ozone-platform=wayland",
                    "--force-renderer-accessibility",
                    "--enable-logging=stderr",
                    "--lang=en-US",
                    *(["--force-high-contrast"] if self.force_high_contrast else []),
                    f"--user-data-dir={self.data}",
                ],
                check=True,
            )
            self.pid = int(self.property("MainPID"))
            self.browser_start = process_start(self.pid) if self.pid > 0 else None
            if self.browser_start is None:
                raise RuntimeError("Pinned browser did not start.")
            self.wait_for_active_window()

        def stop(self):
            pid, started = self.pid, self.browser_start
            super().stop()
            if pid and started is not None:
                wait_until(lambda: process_start(pid) != started, f"owned browser {pid} to exit", timeout=3)

        def property(self, name):
            return subprocess.check_output(
                ["systemctl", "--user", "show", f"--property={name}", "--value", self.unit], text=True
            ).strip()

        def is_test_process(self, pid):
            return pid == self.pid

        def workspace_path(self):
            return self.data / "Default" / "Workspace.json"

        def request_close(self):
            self.wait_for_active_window()
            frame = self.present("Aven", "frame")
            toolbar = next(
                (
                    item
                    for item in nodes(frame)
                    if item.get_name() == "Browser Toolbar"
                    and item.get_role() == Atspi.Role.TOOL_BAR
                    and item.get_state_set().contains(Atspi.StateType.SHOWING)
                ),
                None,
            )
            if toolbar is None:
                raise RuntimeError("Could not find the fixture window's accessible Browser Toolbar.")
            buttons = [
                item
                for item in nodes(toolbar)
                if item.get_name() == "Close Window"
                and item.get_role_name() in {"push button", "button"}
                and item.get_state_set().contains(Atspi.StateType.SHOWING)
            ]
            action = buttons[0].get_action_iface() if len(buttons) == 1 else None
            if not action or not action.do_action(0):
                raise RuntimeError("Could not target the fixture window's native close button.")

        def select_space(self, ordinal, expected):
            self.shortcut(str(ordinal), "alt")
            self.wait(
                lambda: json.loads(self.workspace_path().read_text(encoding="utf-8"))["selectedSpaceID"] == expected,
                "the selected Space to commit",
            )

        def prompt(self, label, capture=None, keyboard=False, *, page_origin=None):
            observed = set()

            def find_button(name=label):
                for dialog in self.showing_nodes():
                    if dialog.get_role_name() not in {
                        "dialog",
                        "alert",
                        "frame",
                    } or not dialog.get_state_set().contains(Atspi.StateType.ACTIVE):
                        continue
                    observed.add(dialog.get_name())
                    if dialog.get_name() != "Leave site?":
                        continue
                    for item in nodes(dialog):
                        if (
                            item.get_name() == name
                            and item.get_role_name() in {"push button", "button"}
                            and item.get_state_set().contains(Atspi.StateType.SHOWING)
                        ):
                            return dialog, item
                return None

            def focused(name):
                match = find_button(name)
                return match and self.field_focused(match[1])

            def matching_page():
                match = find_button()
                if not match:
                    return None
                labels = [
                    name
                    for item in nodes(match[0])
                    if (name := item.get_name())
                    and name.startswith("Page: ")
                    and item.get_state_set().contains(Atspi.StateType.SHOWING)
                ]
                return labels[0] if labels == [f"Page: {page_origin}"] else None

            def dismissed(dialog):
                try:
                    return not dialog.get_state_set().contains(Atspi.StateType.ACTIVE)
                except GLib.Error:
                    return True

            try:
                self.wait(find_button, f"the active test-process Chromium '{label}' unload action")
                self.wait(
                    lambda: focused("Cancel"),
                    "Cancel to receive initial native unload focus",
                )
                page_label = (
                    self.wait(matching_page, f"the owned dialog's Page: {page_origin}") if page_origin else None
                )
                if capture:
                    self.capture(capture)
                if keyboard and label == "Leave":
                    self.input("key", "Tab")
                    self.wait(lambda: focused("Leave"), "Leave to receive keyboard focus")
                dialog, button = self.wait(find_button, f"the active test-process Chromium '{label}' unload action")
                if keyboard:
                    if not self.field_focused(button):
                        raise RuntimeError(f"The owned unload dialog cannot receive the focused action {label!r}.")
                    self.input("key", "Space" if label == "Leave" else "Return")
                else:
                    action = button.get_action_iface()
                    if not action or not action.do_action(0):
                        raise RuntimeError(f"Could not invoke Chromium unload action {label!r}")
                self.wait(lambda: dismissed(dialog), f"the owned '{label}' dialog to deactivate")
            except RuntimeError as error:
                raise RuntimeError(f"{error}. Active fixture window titles: {sorted(observed)!r}") from error
            return page_label

        def process_roles(self):
            unit_cgroup = self.property("ControlGroup")
            if not unit_cgroup.endswith("/" + self.unit + ".service"):
                raise RuntimeError("Could not identify the isolated browser cgroup.")
            cgroup = Path("/sys/fs/cgroup") / unit_cgroup.lstrip("/")
            browser = Path(f"/proc/{self.pid}")
            browser_group = (browser / "cgroup").read_text(encoding="utf-8").strip().removeprefix("0::")
            group = Path("/sys/fs/cgroup") / browser_group.lstrip("/")
            processes = {}
            for value in smoke_processes(cgroup, group, self.pid):
                pid = int(value)
                started = process_start(pid)
                if started is None:
                    continue
                try:
                    command = process_arguments(Path(f"/proc/{pid}/cmdline").read_bytes())
                except FileNotFoundError:
                    continue
                role = next(
                    (arg.removeprefix(b"--type=").decode("ascii") for arg in command if arg.startswith(b"--type=")),
                    "browser" if pid == self.pid else "other",
                )
                processes[pid] = {"role": role, "start": started}
            browser_arguments = process_arguments((browser / "cmdline").read_bytes())
            role_is_browser = not any(arg.startswith(b"--type=") for arg in browser_arguments)
            if (
                process_start(self.pid) != self.browser_start
                or not role_is_browser
                or self.pid not in processes
                or (browser / "exe").resolve() != self.executable
                or not os.path.samestat((browser / "exe").stat(), self.executable_stat)
                or os.fsencode(f"--user-data-dir={self.data}") not in browser_arguments
                or "renderer" not in {entry["role"] for entry in processes.values()}
                or "libAvenCoreDesktopBridge.so" not in (browser / "maps").read_text(encoding="utf-8")
            ):
                raise RuntimeError(
                    f"Could not verify the owned browser {self.pid} in {browser_group!r}, Swift module and renderer roles."
                )
            processes[self.pid] = {"role": "browser", "start": self.browser_start}
            return processes

        def wait_for_clean_exit(self, processes):
            def exited():
                state = self.property("SubState")
                if state not in {"exited", "failed"}:
                    return False
                result = self.property("Result")
                code = self.property("ExecMainCode")
                status = self.property("ExecMainStatus")
                if (state, result, code, status) != ("exited", "success", "1", "0"):
                    raise RuntimeError(f"Pinned browser exit was {state!r}, {result!r}, code {code}, status {status}.")
                return True

            wait_until(exited, "the approved browser to exit successfully")
            wait_until(
                lambda: all(process_start(pid) != entry["start"] for pid, entry in processes.items()),
                "all owned Chromium processes to retire",
            )

    return Atspi, PinnedDriver


def exercise(driver, server, spaces, report, *, page_origins=None):
    def show(key, ordinal):
        driver.select_space(ordinal, spaces[key]["id"])
        driver.present(PAGES[key][0], "document web")

    def event(name, key, detail=""):
        token = server.loads[key][-1]
        return f"/event/{name}/{key}/{token}/{detail}"

    def marker(key, value):
        driver.wait(lambda: event("storage", key, f"{value}|{value}") in server.events, f"{key} storage {value}")

    def prompt(key, action, capture, *, keyboard=False):
        page_origin = page_origins[key] if page_origins else None
        page_label = driver.prompt(action, capture=capture, keyboard=keyboard, page_origin=page_origin)
        if page_origin:
            report.setdefault("prompt_page_labels", []).append(page_label)

    driver.launch()
    personal = PAGES["personal"][0]
    driver.present(personal, "document web")
    marker("personal", "empty")
    driver.click("Save Personal marker", "button")
    marker("personal", "Personal")
    show("work", 2)
    marker("work", "empty")
    driver.click("Save Work marker", "button")
    marker("work", "Work")
    show("shared", 3)
    marker("shared", "Work")
    show("personal", 1)
    driver.edit("Personal Draft field", "older draft")
    driver.shortcut("l", "ctrl")
    field = driver.present("Search or Enter URL", "entry")
    driver.wait(lambda: driver.field_focused(field), "command field focus")
    driver.capture("command")
    driver.key("Escape")
    driver.wait(lambda: driver.text("Personal Draft field") == "older draft", "Personal live draft")
    driver.wait(lambda: driver.field_focused(driver.present("Personal Draft field", "entry")), "live page focus")
    driver.shortcut("f", "ctrl")
    driver.edit("Find in page", "juniper")
    driver.present("1 of 3")
    driver.capture("find-results")
    driver.key("Escape")
    show("work", 2)
    driver.edit("Work Draft field", "newer draft")
    before = driver.workspace_path().read_bytes()
    report["processes"] = driver.process_roles()
    original_loads = {key: list(values) for key, values in server.loads.items()}

    driver.request_close()
    driver.wait(lambda: event("check", "work") in server.events, "the newer page's unload check")
    if event("check", "personal") in server.events:
        raise RuntimeError("The older page requested approval before the newer page was approved.")
    prompt("work", "Leave", "unload-visible")
    driver.wait(lambda: event("check", "personal") in server.events, "the older page's unload check")
    prompt("personal", "Cancel", "unload-background", keyboard=True)
    driver.wait_for_active_window()
    if driver.workspace_path().read_bytes() != before:
        raise RuntimeError("A late veto changed the saved Workspace.")
    if any(event("retired", key) in server.events for key in ("work", "personal")):
        raise RuntimeError("A page retired before all beforeunload checks approved.")
    driver.wait(lambda: driver.text("Work Draft field") == "newer draft", "retained Work draft")
    show("personal", 1)
    driver.wait(lambda: driver.text("Personal Draft field") == "older draft", "retained Personal draft")
    show("work", 2)
    if server.loads != original_loads:
        raise RuntimeError("Space switching or a veto reloaded an existing page.")
    report["window_close"] = ["late-veto-retained-two-drafts"]

    approval_counts = {key: server.events.count(event("check", key)) for key in ("work", "personal")}
    driver.request_close()
    for index, (key, count) in enumerate(approval_counts.items(), start=1):
        check = event("check", key)
        driver.wait(lambda check=check, count=count: server.events.count(check) > count, f"{check} unload retry")
        prompt(key, "Leave", f"unload-retry-{index}", keyboard=True)
    driver.wait_for_clean_exit(report["processes"])
    report["window_close"].append("approved-browser-and-renderers-retired")
    driver.stop()

    driver.launch()
    driver.present(PAGES["work"][0], "document web")
    marker("work", "Work")
    saved = json.loads(driver.workspace_path().read_text(encoding="utf-8"))
    if saved["selectedSpaceID"] != spaces["work"]["id"] or any(
        row["selectedTabID"] != expected["selectedTabID"]
        for row, expected in zip(saved["spaces"], spaces.values(), strict=True)
    ):
        raise RuntimeError("Selected Space or tab identities changed on relaunch.")
    report["window_close"].append("clean-relaunch-with-original-workspace")
    show("personal", 1)
    marker("personal", "Personal")
    local = driver.origin.replace("127.0.0.1", "localhost")
    driver.click("New Tab", "button")
    driver.edit("Search or Enter URL", local + BLOCKED_PATH)
    driver.key("Return")
    driver.present("Search or Enter URL", "entry")
    driver.key("Escape")
    driver.open("/probe", "Route Probe")
    driver.click("Follow profile redirect", "link")
    driver.wait(lambda: "/route" in server.requests, "the redirect source request")
    show("work", 2)
    driver.open("/allowed", "Allowed Profile Address", local)
    if BLOCKED_PATH in server.requests or server.requests.count("/allowed") != 1:
        raise RuntimeError("The wrong-profile destination received a request or the allowed one did not.")
    driver.capture("profile-storage")
    relaunched_processes = driver.process_roles()
    driver.request_close()
    driver.wait_for_clean_exit(relaunched_processes)
    report["window_close"].append("relaunched-browser-and-renderers-retired")
    return [
        "space-profile-storage",
        "command-and-find",
        "late-veto-retained-two-drafts",
        "clean-relaunch",
        "profile-preflight",
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--seed-output", type=Path, help="Optional self-test snapshot for the local Swift ABI fixture")
    parser.add_argument(
        "--beforeunload-page-origin",
        action="store_true",
        help="Serve Work and Personal from distinct origins and verify each native prompt's Page label.",
    )
    options = parser.parse_args()
    if options.self_test:
        self_test(options.seed_output, options.beforeunload_page_origin)
        return
    if not options.executable or not options.output:
        parser.error("executable and output are required for guest mode")
    options.output.mkdir(parents=True, exist_ok=True)
    report = {
        "status": "unavailable",
        "executable": str(options.executable),
        "case": "beforeunload-page-origin" if options.beforeunload_page_origin else "same-origin",
    }
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-pinned-smoke-") as root,
            page_fixtures(options.beforeunload_page_origin) as fixtures,
            (options.output / "browser.log").open("xb") as log,
        ):
            server, personal_origin = fixtures
            data = Path(root)
            spaces = seed_workspace(data, origin_for(server), personal_origin=personal_origin)
            driver = driver_type(executable, data, origin_for(server), log, server.requests)
            page_origins = {"work": origin_for(server), "personal": personal_origin} if personal_origin else None
            try:
                report["checks"] = exercise(driver, server, spaces, report, page_origins=page_origins)
            finally:
                try:
                    driver.stop()
                finally:
                    report["requests"] = server.requests
                    report["events"] = server.events
        report["status"] = "passed"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
