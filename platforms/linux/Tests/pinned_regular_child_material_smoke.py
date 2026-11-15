"""Verify painted opacity of a blank regular child over the owned primary."""

import argparse
import json
import tempfile
from pathlib import Path

from pinned_regular_window_smoke import (
    ADDRESS,
    CHILD,
    DRAFTS,
    PRIMARY,
    frame_scope,
    seed_regular_windows,
    workspace_witness,
)
from pinned_smoke import PAGES, browser_driver, check_session, origin_for, page_fixtures
from pinned_space_material_smoke import find_frame, read_capture, sample

PRIMARY_CAPTURE = "child-material-primary"
OVERLAP_CAPTURE = "child-material-overlap"
PARKED_CAPTURE = "child-material-parked"


def seed_material(data, origin, appearance):
    spaces = seed_regular_windows(data, origin)
    path = data / "Default" / "Workspace.json"
    workspace = json.loads(path.read_text())
    personal = workspace["spaces"][0]
    assert personal["id"] == spaces["personal"]["id"]
    personal.update(themeColor="#557492", theme={"appearance": appearance, "opacity": 0.55})
    if appearance == "dark":
        personal["theme"]["gradient"] = {"hue": 0.61, "spread": 0.21, "hasThirdColor": True}
    path.write_text(json.dumps(workspace), encoding="utf-8")
    return path


def exercise(driver, atspi, server, path, report):
    def bounds(element):
        rect = element.get_component_iface().get_extents(atspi.CoordType.WINDOW)
        return [rect.x, rect.y, rect.width, rect.height]

    # Match renderer information by both PID and start time across snapshots.
    def renderers():
        return {
            pid: process["start"] for pid, process in driver.process_roles().items() if process["role"] == "renderer"
        }

    def assert_blank_child():
        driver.wait_for_active_window()
        driver.wait(
            lambda: (field := driver.find(ADDRESS, "entry")) and driver.field_focused(field),
            "the blank child command field to own focus",
        )
        if driver.text(ADDRESS) or any(node.get_role_name() == "document web" for node in driver.showing_nodes()):
            raise RuntimeError("The regular child was expected to show an empty command field without a document.")
        return bounds(driver.present(CHILD, "frame")), bounds(driver.present(ADDRESS, "entry"))

    page = PAGES["personal"][0]
    draft_field = f"{page} field"
    driver.launch()
    driver.frame_scope = PRIMARY
    document = driver.present(page, "document web")
    driver.edit(draft_field, DRAFTS["personal"])
    report["primary"] = {
        "frame": bounds(driver.present(PRIMARY, "frame")),
        "document": bounds(document),
    }
    original_requests = list(server.requests)
    workspace = workspace_witness(path)
    original_renderers = renderers()
    driver.capture(PRIMARY_CAPTURE)

    driver.shortcut("n", "ctrl")
    driver.frame_scope = CHILD
    child_frame, address_field = assert_blank_child()
    report["child"] = {"frame": child_frame, "address": address_field}
    driver.capture(OVERLAP_CAPTURE)

    driver.shortcut("`", "alt")
    driver.frame_scope = PRIMARY
    driver.wait_for_active_window()
    driver.request_close()
    driver.frame_scope = CHILD
    if assert_blank_child() != (child_frame, address_field):
        raise RuntimeError("Parking the primary changed the child geometry or command field.")
    with frame_scope(driver, PRIMARY):
        driver.wait(
            lambda: not driver.find("Browser Toolbar") and not driver.find(page, "document web"),
            "the primary controls and page to be hidden",
        )
    driver.capture(PARKED_CAPTURE)
    report["renderer_pids_added"] = sorted(renderers().keys() - original_renderers.keys())

    driver.key("Escape")
    driver.wait(lambda: not driver.find(ADDRESS, "entry"), "the child command overlay to close")
    driver.click("Close Window", "button")
    driver.frame_scope = PRIMARY
    driver.wait_for_active_window()
    driver.wait(lambda: driver.text(draft_field) == DRAFTS["personal"], "the primary draft to return")
    if workspace_witness(path) != workspace or server.requests != original_requests:
        raise RuntimeError("Opening, parking with, or closing the blank child wrote Workspace or requested a page.")
    processes = driver.process_roles()
    driver.request_close()
    driver.prompt("Leave", keyboard=True, page_origin=driver.origin)
    driver.wait_for_clean_exit(processes)
    report["checks"] = [
        "blank-child-focused-without-a-document",
        "same-child-captured-before-and-after-primary-park",
        "primary-draft-workspace-and-request-identity-retained",
        "clean-exit",
    ]


def measure(output, origin, primary_origin=None):
    report = json.loads((output / "result.json").read_text())
    if report["status"] != "captured":
        raise RuntimeError("The owned GUI fixture did not finish.")
    primary, overlap, parked = [
        read_capture(output / f"{label}.png") for label in (PRIMARY_CAPTURE, OVERLAP_CAPTURE, PARKED_CAPTURE)
    ]
    if primary[1:] != overlap[1:] or primary[1:] != parked[1:]:
        raise RuntimeError("The compositor capture size changed.")
    px, py = primary_origin or find_frame(primary, report["primary"]["document"])
    _, _, pw, ph = report["primary"]["frame"]
    x, y = origin
    _, _, w, h = report["child"]["frame"]
    samples = {
        "title": (x + (w * 3) // 8, y + 12),
        "sidebar": (x + 30, y + h - 140),
        "empty_page": (x + (w * 3) // 4, y + (h * 3) // 4),
    }

    def contains_point(point, rect):
        u, v = point
        left, top, width, height = rect
        return left <= u and top <= v and u + 12 <= left + width and v + 12 <= top + height

    def color_difference(point):
        before, after = sample(overlap, point), sample(parked, point)
        return max(abs(a - b) for a, b in zip(before, after, strict=True))

    primary_rect = (px, py, pw, ph)
    child_rect = (x, y, w, h)
    if not all(contains_point(point, primary_rect) and contains_point(point, child_rect) for point in samples.values()):
        raise RuntimeError("At least one sample was outside the overlap verified from the source-page marker.")
    primary_only_points = ((px + 150, py + 12), (px + 9, py + ph // 2), (px + pw - 21, py + ph // 2))
    primary_only_deltas = [
        color_difference(point) for point in primary_only_points if not contains_point(point, child_rect)
    ]
    if not primary_only_deltas or max(primary_only_deltas) <= 10:
        raise RuntimeError("No exposed primary region showed the required underlay transition.")
    deltas = {name: color_difference(point) for name, point in samples.items()}
    return {"child_origin": origin, "points": samples, "child_deltas": deltas, "opaque": max(deltas.values()) <= 3}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--appearance", choices=("light", "dark"), default="dark")
    parser.add_argument("--high-contrast", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--measure", type=Path)
    parser.add_argument("--child-origin", type=int, nargs=2)
    parser.add_argument("--primary-origin", type=int, nargs=2, help="when forced colors replace the page marker")
    options = parser.parse_args()
    if options.self_test:
        with tempfile.TemporaryDirectory(prefix="aven-child-material-seed-") as root:
            for appearance in ("light", "dark"):
                data = Path(root) / appearance
                data.mkdir()
                path = seed_material(data, "http://127.0.0.1:8000", appearance)
                workspace = json.loads(path.read_text())
                assert workspace["spaces"][0]["theme"]["appearance"] == appearance
                assert workspace["spaces"][0]["theme"]["opacity"] == 0.55
        return
    if options.measure:
        if not options.child_origin:
            parser.error("Measuring requires the visually verified absolute child origin in the 1× captures.")
        evidence = measure(options.measure, options.child_origin, options.primary_origin)
        print(json.dumps(evidence, indent=2))
        raise SystemExit(0 if evidence["opaque"] else 1)
    if not options.executable or not options.output:
        parser.error("Running the guest fixture requires an executable and an output path.")
    options.output.mkdir(parents=True, exist_ok=True)
    report = {"status": "unavailable", "appearance": options.appearance, "high_contrast": options.high_contrast}
    try:
        executable = options.executable.resolve(strict=True)
        check_session(executable)
        atspi, driver_type = browser_driver()
        atspi.init()
        with (
            tempfile.TemporaryDirectory(prefix="aven-child-material-") as root,
            page_fixtures(False) as (server, _),
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(root)
            origin = origin_for(server)
            path = seed_material(data, origin, options.appearance)
            driver = driver_type(executable, data, origin, log, server.requests)
            driver.force_high_contrast = options.high_contrast
            try:
                exercise(driver, atspi, server, path, report)
            finally:
                try:
                    driver.stop()
                finally:
                    report.update(requests=server.requests, loads=server.loads, events=server.events)
        report["status"] = "captured"
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        (options.output / "result.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
