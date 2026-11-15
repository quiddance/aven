"""Exercise the native Page Actions owner, renderer and inspector on Wayland."""

import argparse
import json
import tempfile
from contextlib import contextmanager
from pathlib import Path

from pinned_smoke import PAGES, browser_driver, check_session, origin_for
from pinned_space_editor_smoke import (
    DRAFT,
    DRAFT_TEXT,
    PAGE,
    POINTER_EVENTS,
    PROBE,
    EditorPages,
    editor_pages,
    pointer_witnesses,
    seed_editor,
    self_test,
)

PANEL = "Page Actions"
INSPECTOR = "Developer Tools"
DOCUMENT_EVENT = "/event/document/personal/"


class PageActionsPages(EditorPages):
    def do_GET(self):
        if self.path == "/personal":
            self.server.personal_requests.append(
                {"mode": self.headers.get("Sec-Fetch-Mode"), "destination": self.headers.get("Sec-Fetch-Dest")}
            )
        super().do_GET()

    def respond(self, page):
        if self.path == "/personal":
            page += f"<script>navigator.sendBeacon('{DOCUMENT_EVENT}' + performance.timeOrigin);</script>"
        super().respond(page)


@contextmanager
def page_action_pages():
    with editor_pages() as server:
        server.personal_requests = []
        server.RequestHandlerClass = PageActionsPages
        yield server


def exercise(driver, atspi, server, origin, spaces, report, *, narrow):
    from workspace_e2e import nodes

    checks = report.setdefault("checks", [])

    def rendered_documents():
        return [event for event in server.events if event.startswith(DOCUMENT_EVENT)]

    def bounds(node):
        rect = node.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return rect.x, rect.y, rect.width, rect.height

    def panel_closed():
        driver.wait(lambda: not driver.find(PANEL, "dialog"), "the native Page Actions dialog to close")

    def open_panel(expected_origin, document=PAGE):
        driver.wait_for_active_window()
        anchor = driver.present(PANEL, "button")
        anchor_x, anchor_y, anchor_width, anchor_height = bounds(anchor)
        frame_x, frame_y, frame_width, frame_height = bounds(driver.present("Aven", "frame"))
        driver.focus(PANEL, "button")
        driver.key("Space")
        panel = driver.present(PANEL, "dialog")
        action = next(
            (item for item in nodes(panel) if item.get_name() == INSPECTOR and item.get_role_name() == "button"),
            None,
        )
        if action is None:
            raise RuntimeError("The native dialog did not contain the Developer Tools button.")
        driver.wait(lambda: driver.field_focused(action), "initial native Developer Tools focus")
        try:
            driver.wait(
                lambda: any(item.get_name() == expected_origin for item in nodes(panel)),
                "the Page Actions committed origin to become accessible",
                timeout=3,
            )
        except RuntimeError as error:
            report["expected_origin"] = expected_origin
            report["panel_nodes"] = [(item.get_role_name(), item.get_name(), bounds(item)) for item in nodes(panel)]
            driver.capture("page-actions-origin-diagnostic")
            raise error
        x, y, width, height = bounds(panel)
        if (
            not frame_x <= x < x + width <= frame_x + frame_width
            or not frame_y <= y < y + height <= frame_y + frame_height
            or not 270 <= width <= 304
            or not x <= anchor_x + anchor_width // 2 <= x + width
            or not y >= anchor_y + anchor_height
        ):
            raise RuntimeError(f"Unexpected Page Actions bounds {bounds(panel)!r} for anchor {bounds(anchor)!r}.")
        if driver.find(document, "document web") or driver.find(f"{document} field", "entry"):
            raise RuntimeError("Page Actions exposed the underlying Chromium page while blocking its input.")
        return bounds(panel)

    def retained(*, inspector_opened=False):
        driver.present(PAGE, "document web")
        actual_draft = driver.text(DRAFT)
        navigations = [request for request in server.personal_requests if request["mode"] == "navigate"]
        if (
            actual_draft != DRAFT_TEXT
            or rendered_documents() != [document_event]
            or navigations != [{"mode": "navigate", "destination": "document"}]
            or (not inspector_opened and server.loads["personal"] != [token])
        ):
            raise RuntimeError(f"Page Actions interrupted the live Chromium document or its draft: {actual_draft!r}.")

    def restored_focus():
        draft = driver.present(DRAFT, "entry")
        driver.wait(lambda: driver.field_focused(draft), "focus to return to the original renderer input")

    driver.launch()
    driver.present(PAGE, "document web")
    (token,) = server.loads["personal"]
    (document_event,) = driver.wait(rendered_documents, "the original Chromium document's execution beacon")
    driver.click("Set fixture draft", "button")
    driver.wait(lambda: driver.text(DRAFT) == DRAFT_TEXT, "the live reusable fixture draft")
    driver.focus(DRAFT, "entry")
    report["initial_panel"] = open_panel(origin)
    driver.capture("page-actions-panel")
    driver.key("Escape")
    panel_closed()
    retained()
    restored_focus()
    checks.append("keyboard-panel-committed-origin-escape-and-page-focus")

    if narrow:
        driver.shortcut("s", "ctrl", "shift")
        driver.wait(
            lambda: (
                (footer := driver.find("Edit Space", "button"))
                and bounds(footer)[0] > bounds(driver.present("Aven", "frame"))[2] // 2
            ),
            "the native sidebar to move to its right dock",
        )
        driver.capture("title-bar-right")
        driver.wait_for_active_window()
        driver.input("page-actions-resize", [])
        driver.wait(lambda: 560 <= bounds(driver.present("Aven", "frame"))[2] <= 590, "the owned narrow frame")
        report["narrow_panel"] = open_panel(origin)
        driver.capture("page-actions-narrow")
        driver.key("Escape")
        panel_closed()
        retained()
        checks.append("narrow-right-dock-panel-fits-and-retains-page")
    else:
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
        driver.capture("workspace")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        control = driver.wait(
            lambda: counts if sum((counts := pointer_witnesses(server, token)).values()) >= 3 else None,
            "the uncovered trusted pointer down, up, and click",
        )
        events = {key.split("/", 1)[0] for key in control}
        points = {key.split("/", 1)[1] for key in control}
        if events != set(POINTER_EVENTS) or len(points) != 1 or set(control.values()) != {1}:
            raise RuntimeError(f"The first uncovered gesture did not land at one point: {control!r}.")
        panel = open_panel(origin)
        panel_x, panel_y, panel_width, panel_height = panel
        if not (
            x >= panel_x + panel_width or panel_x >= x + width or y >= panel_y + panel_height or panel_y >= y + height
        ):
            raise RuntimeError("The panel overlaps the guarded exterior pointer probe.")
        report["pointer_guard"] = {"frame": frame, "probe": marker, "panel": panel, "browser_pid": driver.pid}
        driver.capture("page-actions-outside")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        panel_closed()
        retained()
        if pointer_witnesses(server, token) != control:
            raise RuntimeError("The dismissing gesture reached the underlying web page.")
        driver.capture("page-actions-reexposed")
        driver.wait_for_active_window()
        driver.input("page-actions-exterior", [])
        driver.wait(lambda: pointer_witnesses(server, token) == control + control, "the same point to recover input")
        retained()
        report["pointer_css_point"] = next(iter(points))
        checks.append("trusted-same-point-outside-dismissal-consumed-only-the-covered-click")

    driver.focus(DRAFT, "entry")
    open_panel(origin)
    driver.key("Space")
    inspector_target = origin.removeprefix("http://") + "/personal"

    def active_inspector():
        return next(
            (
                item
                for item in driver.showing_nodes()
                if item.get_role_name() == "frame"
                and item.get_name().startswith("DevTools")
                and inspector_target in item.get_name()
                and item.get_state_set().contains(atspi.StateType.ACTIVE)
            ),
            None,
        )

    try:
        inspector = driver.wait(active_inspector, "the owned active Chromium DevTools window for the fixture origin")
    except RuntimeError as error:
        report["inspector_observed_frames"] = [
            (item.get_name(), item.get_state_set().contains(atspi.StateType.ACTIVE))
            for item in driver.showing_nodes()
            if item.get_role_name() == "frame"
        ]
        if any(active for _, active in report["inspector_observed_frames"]):
            driver.capture("page-actions-inspector")
        raise error
    driver.wait(
        lambda: any(item.get_name() in {"Elements", "Console", "Sources"} for item in nodes(inspector)),
        "the Chromium DevTools frontend to load its inspector controls",
    )
    report["inspector_window"] = inspector.get_name()
    driver.capture("page-actions-inspector")
    driver.wait_for_active_window(inspector.get_name())
    driver.input("shortcut", [["alt"], "F4"])
    driver.wait(lambda: not driver.find(report["inspector_window"], "frame"), "the exact inspector to close")
    driver.wait_for_active_window()
    panel_closed()
    retained(inspector_opened=True)
    restored_focus()
    checks.append("native-chromium-inspector-open-close-restored-same-page-focus")

    open_panel(origin)
    driver.select_space(2, spaces["work"]["id"])
    panel_closed()
    other_page = PAGES["work"][0]
    driver.present(other_page, "document web")
    open_panel(origin.replace("127.0.0.1", "localhost"), other_page)
    driver.key("Escape")
    panel_closed()
    driver.select_space(1, spaces["personal"]["id"])
    retained(inspector_opened=True)
    checks.append("space-transition-invalidates-page-actions-and-keeps-original-document")
    roles = driver.process_roles()
    driver.request_close()
    driver.wait_for_clean_exit(roles)
    checks.append("all-owned-processes-exited")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--appearance", choices=("dark", "light"), default="dark")
    parser.add_argument("--high-contrast", action="store_true")
    parser.add_argument("--narrow", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    options = parser.parse_args()
    if options.self_test:
        self_test()
        return
    if not options.executable or not options.output:
        parser.error("executable and output are required for guest mode")
    options.output.mkdir(parents=True, exist_ok=True)
    report = {
        "status": "unavailable",
        "executable": str(options.executable),
        "appearance": options.appearance,
        "high_contrast": options.high_contrast,
        "checks": [],
    }
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-page-actions-") as directory,
            page_action_pages() as server,
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            origin = origin_for(server)
            spaces = seed_editor(data, origin)
            workspace = data / "Default" / "Workspace.json"
            state = json.loads(workspace.read_bytes())
            state["spaces"][0]["theme"]["appearance"] = options.appearance
            work = next(space for space in state["spaces"] if space["id"] == spaces["work"]["id"])
            work["tabs"][0]["url"] = work["tabs"][0]["url"].replace("127.0.0.1", "localhost")
            workspace.write_text(json.dumps(state), encoding="utf-8")
            driver = driver_type(executable, data, origin, log, server.requests)
            driver.force_high_contrast = options.high_contrast
            try:
                exercise(driver, atspi, server, origin, spaces, report, narrow=options.narrow)
            finally:
                try:
                    driver.stop()
                finally:
                    report.update(
                        requests=server.requests,
                        personal_requests=server.personal_requests,
                        loads=server.loads,
                        events=server.events,
                    )
        report["status"] = "passed"
    except (OSError, RuntimeError, ValueError) as error:
        report["error"] = str(error)
    (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report), flush=True)
    raise SystemExit(report["status"] != "passed")


if __name__ == "__main__":
    main()
