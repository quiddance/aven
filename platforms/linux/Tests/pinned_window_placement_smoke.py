"""Verify primary window size restoration in a disposable pinned Wayland browser.

Coverage follows the regular-window restore scenario in docs/FEATURE_PARITY.md
and the existing WindowPlacement encoding in core/Sources/AvenCore/RegularWindows.swift.
The host must guard the native resize against the fresh placement-resize-source
capture before acknowledging page-actions-resize. Wayland owns window position.
"""

import argparse
import json
import tempfile
from pathlib import Path

from pinned_smoke import PAGES, browser_driver, check_session, origin_for, page_fixtures, seed_workspace

PAGE, MARKER = PAGES["personal"]
DRAFT = f"{PAGE} field"
DRAFT_TEXT = "placement draft"
DEFAULT_SIZE = (1240, 820)
SAVED_SIZE = (1000, 700)


def seed_placement(data, origin, *, restore=True):
    seed_workspace(data, origin)
    path = data / "Default" / "Workspace.json"
    workspace = json.loads(path.read_text(encoding="utf-8"))
    workspace["primaryWindowFrame"] = [[-42, 99], list(SAVED_SIZE)]
    workspace["preferences"] = {"restoreSession": restore}
    path.write_text(json.dumps(workspace), encoding="utf-8")
    return workspace


def workspace_identity(workspace):
    return (
        workspace["selectedSpaceID"],
        {profile["id"]: profile["name"] for profile in workspace["profiles"]},
        workspace["websiteProfiles"],
        [
            (
                space["id"],
                space["profileID"],
                space["selectedTabID"],
                [(tab["id"], tab["url"]) for tab in space["tabs"]],
            )
            for space in workspace["spaces"]
        ],
    )


def exercise(driver, atspi, server, seed, report, *, maximize_before_close):
    workspace = driver.workspace_path()
    identity = workspace_identity(seed)
    checks = report.setdefault("checks", [])

    def read_workspace():
        state = json.loads(workspace.read_text(encoding="utf-8"))
        if workspace_identity(state) != identity:
            raise RuntimeError("Primary placement changed the saved Space, profile, or tab identities or URLs.")
        return state

    def frame_size():
        frame = driver.find("Aven", "frame")
        if frame and frame.get_state_set().contains(atspi.StateType.ACTIVE):
            rect = frame.get_component_iface().get_extents(atspi.CoordType.WINDOW)
            return rect.width, rect.height
        return None

    def launch(expected, label):
        driver.launch()
        observed = frame_size()
        report[label] = observed
        if observed != expected:
            raise RuntimeError(f"First active {label} frame was {observed!r}, expected {expected!r}.")
        driver.present(PAGE, "document web")
        read_workspace()

    def close():
        roles = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(roles)
        driver.stop()

    def expect_profile_marker():
        token = server.loads["personal"][-1]
        marker = f"/event/storage/personal/{token}/{MARKER}|{MARKER}"
        driver.wait(lambda: marker in server.events, "the original profile's local storage and cookie marker")

    launch(SAVED_SIZE, "seeded")
    checks.append("first-active-frame-used-saved-logical-size")
    (token,) = server.loads["personal"]
    driver.click(f"Save {MARKER} marker", "button")
    expect_profile_marker()
    driver.edit(DRAFT, DRAFT_TEXT)
    driver.capture("placement-resize-source")
    driver.wait_for_active_window()
    driver.input("page-actions-resize", [])

    def resized():
        size = frame_size()
        return size if size and 0 < size[0] <= SAVED_SIZE[0] - 100 and 0 < size[1] <= SAVED_SIZE[1] - 80 else None

    driver.wait(resized, "the owned Wayland frame to shrink in both dimensions after native input")
    driver.present(PAGE, "document web")
    if (
        driver.text(DRAFT) != DRAFT_TEXT
        or server.loads["personal"] != [token]
        or server.requests.count("/personal") != 1
    ):
        raise RuntimeError("Resizing replaced the live Chromium page or changed its unsaved draft.")
    driver.capture("placement-resized")
    checks.append("native-resize-kept-the-same-page-and-draft")

    # Keep the exit path unprompted after testing retention of the unsaved draft.
    driver.edit(DRAFT, "")
    final_size = driver.wait(resized, "the final native frame size before closing")
    report["resized"] = final_size
    if maximize_before_close:
        driver.focus("Maximize", "button")
        driver.key("Space")
        driver.present("Restore Window", "button")
        report["maximized"] = driver.wait(
            lambda: (size := frame_size()) and size[0] > final_size[0] and size[1] > final_size[1] and size,
            "a maximized frame larger than the last normal frame",
        )
        driver.capture("placement-maximized")
    close()
    stored_frame = read_workspace()["primaryWindowFrame"]
    report["stored_frame"] = stored_frame
    if tuple(stored_frame[1]) != final_size:
        raise RuntimeError(f"Saved normal frame {stored_frame!r} did not retain measured logical size {final_size!r}.")
    if stored_frame[0] != seed["primaryWindowFrame"][0]:
        raise RuntimeError("Wayland size save changed the existing Workspace origin token.")
    if maximize_before_close:
        checks.append("maximized-close-saved-the-last-normal-size")

    launch(final_size, "relaunched")
    expect_profile_marker()
    driver.capture("placement-relaunched")
    close()
    checks.append("clean-relaunch-restored-size-selection-and-profile")

    state = read_workspace()
    original_frame = state["primaryWindowFrame"]
    state["preferences"]["restoreSession"] = False
    workspace.write_text(json.dumps(state), encoding="utf-8")
    launch(DEFAULT_SIZE, "restore_disabled")
    expect_profile_marker()
    close()
    state = read_workspace()
    if state["primaryWindowFrame"] != original_frame or state["preferences"]["restoreSession"] is not False:
        raise RuntimeError("Restore disabled overwrote the previous frame or changed the preference.")
    if len(server.loads["personal"]) != 3 or server.requests.count("/personal") != 3:
        raise RuntimeError("Expected one Personal document request per launch.")
    checks.extend(("restore-disabled-started-at-default-and-retained-frame", "all-owned-processes-exited"))


def self_test():
    with tempfile.TemporaryDirectory(prefix="aven-placement-seed-") as directory:
        origin = "http://127.0.0.1:8000"
        for restore in (True, False):
            data = Path(directory) / str(restore)
            data.mkdir()
            expected = seed_placement(data, origin, restore=restore)
            supplied = json.loads((data / "Default" / "Workspace.json").read_text(encoding="utf-8"))
            assert workspace_identity(supplied) == workspace_identity(expected)
            assert supplied["primaryWindowFrame"] == [[-42, 99], list(SAVED_SIZE)]
            assert supplied["preferences"]["restoreSession"] is restore
            personal = supplied["spaces"][0]
            assert supplied["selectedSpaceID"] == personal["id"]
            assert personal["tabs"][0]["url"] == f"{origin}/personal"
            assert personal["profileID"] != supplied["websiteProfiles"]["localhost"]
            personal["tabs"][0]["url"] = f"{origin}/work"
            assert workspace_identity(supplied) != workspace_identity(expected)
    print("Pinned placement seed and workspace identity checks passed.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--maximize-before-close", action="store_true")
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
            tempfile.TemporaryDirectory(prefix="aven-placement-") as directory,
            page_fixtures(False) as (server, _),
            (options.output / "browser.log").open("xb") as log,
        ):
            data = Path(directory)
            origin = origin_for(server)
            seed = seed_placement(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, seed, report, maximize_before_close=options.maximize_before_close)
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
