"""Exercise one independent native regular child in a pinned Linux build.

The fixture uses Aven's documented regular-window behavior and the pinned
browser fixture's loopback pages, owned process checks, and Chromium dialogs.
The guest display and input relay must be the ones for the disposable run.
"""

import argparse
import json
import os
import stat
import tempfile
from contextlib import contextmanager
from pathlib import Path
from urllib.request import urlopen

from pinned_smoke import BLOCKED_PATH, PAGES, browser_driver, check_session, origin_for, page_fixtures, seed_workspace

PRIMARY = "Aven"
CHILD = "Aven — New Window"
ADDRESS = "Search or Enter URL"
PEER_STATUS = "In another window"
SPACE_NAMES = {"personal": "Personal Space", "work": "Work Space"}
DRAFTS = {"personal": "parent draft", "shared": "child draft", "work": "work draft"}


def seed_regular_windows(data, origin):
    spaces = seed_workspace(data, origin)
    path = data / "Default" / "Workspace.json"
    workspace = json.loads(path.read_bytes())
    spaces = {key: spaces[key] for key in SPACE_NAMES}
    for key, space in spaces.items():
        space["name"] = SPACE_NAMES[key]
    spaces["work"]["tabs"] = []
    spaces["work"].pop("selectedTabID")
    workspace["spaces"] = list(spaces.values())
    path.write_text(json.dumps(workspace), encoding="utf-8")
    return spaces


def workspace_witness(path):
    with path.open("rb") as stream:
        identity = os.fstat(stream.fileno())
        return identity.st_dev, identity.st_ino, identity.st_mtime_ns, stream.read()


def durable_tab(workspace, url, space_id):
    matches = [(space, tab) for space in workspace["spaces"] for tab in space["tabs"] if tab["url"] == url]
    if len(matches) != 1 or matches[0][0]["id"] != space_id:
        raise RuntimeError(f"Expected exactly one Workspace tab for {url!r} in {space_id}.")
    return matches[0][1]


@contextmanager
def frame_scope(driver, name):
    previous = driver.frame_scope
    driver.frame_scope = name
    try:
        yield
    finally:
        driver.frame_scope = previous


def exercise(driver, atspi, server, spaces, report, *, tab_close=False):
    checks = report.setdefault("checks", [])
    path = driver.workspace_path()
    origin = driver.origin

    def workspace():
        return json.loads(path.read_bytes())

    def browser_frames(expected):
        def visible_titles():
            return sorted(
                item.get_name()
                for item in driver.showing_nodes()
                if item.get_role_name() == "frame" and item.get_name().startswith(PRIMARY)
            )

        with frame_scope(driver, None):
            driver.wait(lambda: visible_titles() == sorted(expected), f"only the owned browser frames {expected!r}")

    def activate(name):
        # GNOME's within-application switcher keeps the interaction scoped to
        # the already-active owned Aven window. Verify the destination too.
        driver.shortcut("`", "alt")
        driver.frame_scope = name
        driver.wait_for_active_window()

    def menu_item(names):
        # Chromium may expose the popup as a separate native frame.
        with frame_scope(driver, None):
            return driver.wait(
                lambda: next(
                    (
                        item
                        for item in driver.showing_nodes()
                        if item.get_role_name() in {"menu item", "check menu item"}
                        and " ".join(item.get_name().split()) in names
                    ),
                    None,
                ),
                f"the owned menu item {names!r}",
            )

    def raise_child_from_menu():
        driver.focus("Aven Menu", "button")
        driver.key("Space")
        target = menu_item({"New Window", "New Window Ctrl+N"}).get_name()

        def selection():
            for item in driver.showing_nodes():
                if item.get_role_name() == "menu item":
                    states = item.get_state_set()
                    if states.contains(atspi.StateType.FOCUSED) or states.contains(atspi.StateType.SELECTED):
                        return item.get_name()
            return None

        # The first two entries are New Tab and New Window. Verify selection
        # on the owned item before Return gives GNOME a trusted activation.
        with frame_scope(driver, None):
            for _ in range(3):
                current = selection()
                if current == target:
                    driver.input("key", "Return")
                    return
                driver.input("key", "Down")
                driver.wait(
                    lambda previous=current: (selected := selection()) and selected != previous,
                    "the next owned menu item to receive keyboard selection",
                )
        raise RuntimeError("Keyboard navigation did not select the owned New Window item.")

    def choose_space(key):
        driver.wait_for_active_window()
        driver.click("Switch Space", "combo box")
        item = menu_item({SPACE_NAMES[key]})
        action = item.get_action_iface()
        if not action or not action.do_action(0):
            raise RuntimeError(f"Could not activate the owned Space {item.get_name()!r}.")
        driver.wait_for_active_window()

    def active_document(key):
        driver.wait_for_active_window()
        driver.present(PAGES[key][0], "document web")

    def event(name, key, detail="", *, load=0):
        return f"/event/{name}/{key}/{server.loads[key][load]}/{detail}"

    def storage(key, value, *, load=0):
        driver.wait(
            lambda: event("storage", key, f"{value}|{value}", load=load) in server.events,
            f"{key} storage {value!r}",
        )

    def expect_draft(key):
        active_document(key)
        field = f"{PAGES[key][0]} field"
        driver.wait(lambda: driver.text(field) == DRAFTS[key], f"the retained {key} draft")

    def disabled_row(predicate, description):
        row = driver.wait(
            lambda: next(
                (
                    item
                    for item in driver.showing_nodes()
                    if item.get_role_name() == "button" and predicate(item.get_name())
                ),
                None,
            ),
            description,
        )
        if row.get_state_set().contains(atspi.StateType.SENSITIVE):
            raise RuntimeError(f"A command that must be unavailable was enabled: {row.get_name()!r}.")

    def close_check(key, expected_count, action, capture, *, following=None):
        check = event("check", key)
        driver.wait(lambda: server.events.count(check) == expected_count, f"the {key} beforeunload check")
        if following and server.events.count(event("check", following)) >= expected_count:
            raise RuntimeError(f"The {following} page requested approval before the {key} prompt was answered.")
        with frame_scope(driver, None):
            driver.prompt(action, capture=capture, keyboard=True, page_origin=origin)

    def close_child_tabs(work_tab, parent_tab):
        field = "Work Draft field"
        close_label = "Close Work Draft"
        remaining_title = "Allowed Profile Address"
        original = workspace_witness(path)
        original_mode = path.stat().st_mode
        original_requests = list(server.requests)

        def check_retained():
            expect_draft("work")
            if (
                workspace_witness(path) != original
                or path.stat().st_mode != original_mode
                or event("retired", "work") in server.events
                or server.requests != original_requests
            ):
                raise RuntimeError("The attempted child close saved, retired, or reloaded the original page.")

        driver.focus(field, "entry")
        driver.shortcut("w", "ctrl")
        close_check("work", 1, "Cancel", "regular-child-tab-veto")
        check_retained()
        driver.wait(lambda: driver.field_focused(driver.present(field, "entry")), "the original draft field focus")
        checks.append("keyboard-tab-close-veto-retained-child-document-focus-and-workspace")

        directory = path.parent
        directory_stat = directory.stat()
        directory_mode = stat.S_IMODE(directory_stat.st_mode)
        if os.geteuid() == 0 or directory_stat.st_uid != os.geteuid() or not directory_mode & stat.S_IWUSR:
            raise RuntimeError("The atomic-write check requires the unprivileged owner's disposable browser directory.")
        directory.chmod(directory_mode & ~0o222)
        try:
            try:
                with tempfile.NamedTemporaryFile(prefix=".aven-atomic-write-probe-", dir=directory):
                    pass
            except PermissionError as error:
                report["atomic_write_denied"] = {"errno": error.errno, "directory_mode": oct(directory_mode)}
            else:
                raise RuntimeError("The guest process can still create an atomic-write temporary file.")
            driver.focus(close_label, "button")
            driver.key("Space")
            close_check("work", 2, "Leave", "regular-child-tab-denied-approval")
            with frame_scope(driver, None):
                driver.present("Could not close tab")
                driver.wait(
                    lambda: any(
                        "Could not read or save the workspace." in (node.get_name() or "")
                        and "The tab is still open. Try closing it again." in (node.get_name() or "")
                        for node in driver.showing_nodes()
                    ),
                    "the child warning to explain the save failure and how to retry",
                )
                driver.capture("regular-child-tab-denied-write")
                driver.click("OK")
            check_retained()
            driver.wait(
                lambda: (
                    driver.field_focused(driver.present(close_label, "button"))
                    or driver.field_focused(driver.present(field, "entry"))
                ),
                "focus in the retained child tab row or document",
            )
        finally:
            directory.chmod(directory_mode)
        checks.append("owned-warning-and-denied-save-retained-exact-child-page-for-retry")

        driver.focus(close_label, "button")
        driver.key("Space")
        close_check("work", 3, "Leave", "regular-child-tab-retry-approval")
        driver.wait(lambda: event("retired", "work") in server.events, "the approved child draft to retire")
        driver.present(remaining_title, "document web")
        state = workspace()
        records = state.get("archivedTabs", [])
        if (
            len(records) != 1
            or records[0]["tab"]["id"] != work_tab["id"]
            or records[0]["tab"]["url"] != work_tab["url"]
            or records[0]["spaceID"] != spaces["work"]["id"]
            or records[0]["profileID"] != spaces["work"]["profileID"]
            or any(tab["id"] == work_tab["id"] for space in state["spaces"] for tab in space["tabs"])
            or state["selectedSpaceID"] != spaces["personal"]["id"]
            or state["spaces"][0]["selectedTabID"] != parent_tab
            or state["spaces"][1].get("selectedTabID")
            or server.requests != original_requests
        ):
            raise RuntimeError("The child close changed the primary or failed to archive only the original tab.")
        checks.append("approved-retry-archived-once-and-selected-existing-local-page")

        driver.shortcut("w", "ctrl")
        driver.wait(
            lambda: not driver.find(remaining_title, "document web") and not driver.find(f"Close {remaining_title}"),
            "the last child page without a beforeunload listener to leave",
        )
        browser_frames([PRIMARY, CHILD])
        archive = workspace()["archivedTabs"]
        if len(archive) != 2 or archive[0] != records[0] or server.requests != original_requests:
            raise RuntimeError("Closing the last local page did not preserve the child and its two archive records.")
        checks.append("no-handler-last-local-tab-kept-an-empty-child")

        if any(event(name, "personal") in server.events for name in ("check", "retired")):
            raise RuntimeError("The original primary renderer was checked or retired by a child tab close.")
        choose_space("personal")
        driver.click(PAGES["shared"][0], "button")
        expect_draft("shared")
        report["processes"] = driver.process_roles()
        driver.click("Close Window", "button")
        close_check("shared", 1, "Leave", "regular-child-tab-saved-child-close")
        driver.frame_scope = PRIMARY
        browser_frames([PRIMARY])
        expect_draft("personal")
        driver.request_close()
        close_check("personal", 1, "Leave", "regular-child-tab-primary-close")
        driver.wait_for_clean_exit(report["processes"])
        driver.stop()
        driver.launch()
        browser_frames([PRIMARY])
        active_document("personal")
        if workspace()["archivedTabs"] != archive or server.requests != [*original_requests, "/personal"]:
            raise RuntimeError("The exact child archive or retained primary was lost on relaunch.")
        processes = driver.process_roles()
        driver.request_close()
        driver.wait_for_clean_exit(processes)
        checks.append("peer-drafts-retained-and-both-archive-records-persisted-across-relaunch")

    personal_id = spaces["personal"]["id"]
    work_id = spaces["work"]["id"]
    parent_tab = spaces["personal"]["selectedTabID"]
    driver.launch()
    driver.frame_scope = PRIMARY
    active_document("personal")
    storage("personal", "empty")
    driver.click("Save Personal marker", "button")
    storage("personal", "Personal")
    driver.edit("Personal Draft field", DRAFTS["personal"])
    browser_frames([PRIMARY])
    before = workspace_witness(path)
    requests = list(server.requests)

    driver.shortcut("n", "ctrl")
    driver.frame_scope = CHILD
    driver.wait_for_active_window()
    browser_frames([PRIMARY, CHILD])
    driver.wait(
        lambda: (field := driver.find(ADDRESS, "entry")) and driver.field_focused(field),
        "the blank child command field focus",
    )
    if driver.text(ADDRESS) or any(item.get_role_name() == "document web" for item in driver.showing_nodes()):
        raise RuntimeError("The new child did not open with an empty address and no live document.")
    driver.capture("regular-window-blank")
    driver.edit(ADDRESS, "Personal Draft")
    disabled_row(lambda name: name.startswith("Personal Draft · ") and name.endswith(PEER_STATUS), "the peer-owned tab")
    if workspace_witness(path) != before or server.requests != requests:
        raise RuntimeError("Opening or searching in the blank window wrote the Workspace or made a page request.")
    checks.append("blank-child-focused-with-no-write-or-request-and-peer-tab-unavailable")

    driver.edit(ADDRESS, origin + "/shared")
    driver.submit_address()
    active_document("shared")
    storage("shared", "Personal")
    driver.edit("Shared Work field", DRAFTS["shared"])
    shared_tab = durable_tab(workspace(), origin + "/shared", personal_id)
    if not tab_close:
        activate(PRIMARY)
        expect_draft("personal")
        before = workspace_witness(path)
        requests = list(server.requests)
        raise_child_from_menu()
        driver.frame_scope = CHILD
        expect_draft("shared")
        browser_frames([PRIMARY, CHILD])
        if workspace_witness(path) != before or server.requests != requests:
            raise RuntimeError("Repeating New Window replaced the child or changed a browsing session.")
        checks.append("menu-raised-exact-child-with-its-draft-and-original-shared-profile")

    driver.shortcut("t", "ctrl")
    local = origin.replace("127.0.0.1", "localhost")
    blocked = local + BLOCKED_PATH
    driver.edit(ADDRESS, blocked)
    disabled_row(lambda name: name == f"{blocked} · Open URL", "the denied address in the child")
    before = workspace_witness(path)
    driver.key("Return")
    driver.wait(lambda: driver.text(ADDRESS) == blocked, "the rejected address to remain editable")
    if workspace_witness(path) != before or BLOCKED_PATH in server.requests:
        raise RuntimeError("The typed wrong-profile address changed the Workspace or reached HTTP.")
    driver.key("Escape")
    expect_draft("shared")
    driver.open("/probe", "Route Probe")
    probe_tab = durable_tab(workspace(), origin + "/probe", personal_id)
    driver.click("Follow profile redirect", "link")
    driver.wait(lambda: server.requests.count("/route") == 1, "the wrong-profile redirect source request")

    choose_space("work")
    driver.open("/work", PAGES["work"][0])
    storage("work", "empty")
    driver.click("Save Work marker", "button")
    storage("work", "Work")
    driver.edit("Work Draft field", DRAFTS["work"])
    work_tab = durable_tab(workspace(), origin + "/work", work_id)
    driver.open("/allowed", "Allowed Profile Address", local)
    driver.click(PAGES["work"][0], "button")
    expect_draft("work")
    state = workspace()
    if (
        BLOCKED_PATH in server.requests
        or server.requests.count("/allowed") != 1
        or durable_tab(state, origin + "/probe", personal_id)["id"] != probe_tab["id"]
        or any(tab["url"] == blocked for space in state["spaces"] for tab in space["tabs"])
    ):
        raise RuntimeError(
            "The profile guard sent a denied HTTP request, lost the original tab, or blocked the Work route."
        )
    if state["selectedSpaceID"] != personal_id or state["spaces"][0]["selectedTabID"] != parent_tab:
        raise RuntimeError("Child selection changed the primary's durable selection.")
    if state["spaces"][1].get("selectedTabID"):
        raise RuntimeError("The child's Work tab became the primary's selected Work tab.")
    driver.capture("regular-window-child-work")
    checks.append("independent-space-selection-and-profile-safe-typed-and-redirected-navigation")

    if tab_close:
        close_child_tabs(work_tab, parent_tab)
        return

    activate(PRIMARY)
    expect_draft("personal")
    report["processes"] = driver.process_roles()
    before = workspace_witness(path)
    archive = workspace().get("archivedTabs")
    driver.request_close()
    driver.frame_scope = CHILD
    expect_draft("work")
    with frame_scope(driver, PRIMARY):
        driver.wait(
            lambda: not driver.find("Browser Toolbar") and not driver.find(PAGES["personal"][0], "document web"),
            "the parked primary chrome and document to leave accessibility navigation",
        )
    if workspace_witness(path) != before or event("check", "personal") in server.events:
        raise RuntimeError("Parking the primary wrote its Workspace or began unloading its page.")

    driver.click("Close Window", "button")
    close_check("work", 1, "Leave", "regular-window-child-visible-prompt", following="shared")
    close_check("shared", 1, "Cancel", "regular-window-child-background-veto")
    expect_draft("work")
    if workspace_witness(path) != before or any(event("retired", key) in server.events for key in DRAFTS):
        raise RuntimeError("A late veto changed the Workspace or retired a live document.")
    choose_space("personal")
    driver.click(PAGES["shared"][0], "button")
    expect_draft("shared")
    choose_space("work")
    expect_draft("work")
    if any(len(server.loads[key]) != 1 for key in DRAFTS):
        raise RuntimeError("The switch or the veto reloaded an owned document.")
    checks.append("late-child-veto-kept-both-drafts-with-primary-parked")

    before = workspace_witness(path)
    driver.click("Close Window", "button")
    close_check("work", 2, "Leave", "regular-window-child-work-retry", following="shared")
    close_check("shared", 2, "Leave", "regular-window-child-background-retry")
    driver.frame_scope = PRIMARY
    expect_draft("personal")
    browser_frames([PRIMARY])
    for key in ("work", "shared"):
        driver.wait(lambda key=key: event("retired", key) in server.events, f"the approved child {key} page to retire")
    if event("retired", "personal") in server.events or event("check", "personal") in server.events:
        raise RuntimeError("Closing the child retired or checked the parked primary page.")
    state = workspace()
    if (
        workspace_witness(path) != before
        or state.get("archivedTabs") != archive
        or durable_tab(state, origin + "/shared", personal_id)["id"] != shared_tab["id"]
        or durable_tab(state, origin + "/work", work_id)["id"] != work_tab["id"]
        or any(len(server.loads[key]) != 1 for key in DRAFTS)
    ):
        raise RuntimeError("Child close lost a saved tab, archived it, or eagerly reloaded a document.")
    driver.capture("regular-window-primary-return")
    checks.append("approved-child-close-retired-only-child-and-returned-parked-primary")

    driver.request_close()
    close_check("personal", 1, "Leave", "regular-window-primary-final-close")
    driver.wait_for_clean_exit(report["processes"])
    driver.stop()
    driver.launch()
    active_document("personal")
    storage("personal", "Personal", load=1)
    browser_frames([PRIMARY])
    saved = workspace()
    if (
        saved["selectedSpaceID"] != personal_id
        or durable_tab(saved, origin + "/personal", personal_id)["id"] != parent_tab
        or durable_tab(saved, origin + "/shared", personal_id)["id"] != shared_tab["id"]
        or durable_tab(saved, origin + "/work", work_id)["id"] != work_tab["id"]
        or saved.get("archivedTabs") != archive
        or any(len(server.loads[key]) != (2 if key == "personal" else 1) for key in DRAFTS)
        or BLOCKED_PATH in server.requests
    ):
        raise RuntimeError("Relaunch changed tab identities, loaded hidden child content, or restored a child window.")
    report["tab_ids"] = {"primary": parent_tab, "child_personal": shared_tab["id"], "child_work": work_tab["id"]}
    processes = driver.process_roles()
    driver.request_close()
    driver.wait_for_clean_exit(processes)
    checks.append("primary-clean-exit-and-relaunch-preserved-tabs-without-child-restore")


def self_test():
    with (
        tempfile.TemporaryDirectory(prefix="aven-pinned-regular-window-seed-") as root,
        page_fixtures(False) as fixtures,
    ):
        server, _ = fixtures
        data = Path(root)
        origin = origin_for(server)
        spaces = seed_regular_windows(data, origin)
        path = data / "Default" / "Workspace.json"
        identity = workspace_witness(path)
        state = json.loads(identity[-1])
        assert state["spaces"] == list(spaces.values()) and state["selectedSpaceID"] == spaces["personal"]["id"]
        assert state["websiteProfiles"]["localhost"] == spaces["work"]["profileID"] != spaces["personal"]["profileID"]
        assert spaces["work"]["tabs"] == [] and "selectedTabID" not in spaces["work"]
        parent = durable_tab(state, origin + "/personal", spaces["personal"]["id"])
        assert parent["id"] == spaces["personal"]["selectedTabID"]
        for key in DRAFTS:
            with urlopen(origin + "/" + key, timeout=3) as response:
                assert PAGES[key][0].encode() in response.read()
        assert all(len(server.loads[key]) == 1 for key in DRAFTS)
        assert workspace_witness(path) == identity
    print("Pinned regular-window seed, stable file witness and loopback pages passed. Chromium was not launched.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--tab-close", action="store_true", help="Exercise ordinary tab closure in the child.")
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
            tempfile.TemporaryDirectory(prefix="aven-pinned-regular-window-") as root,
            page_fixtures(False) as fixtures,
            (options.output / "browser.log").open("xb") as log,
        ):
            server, _ = fixtures
            data = Path(root)
            origin = origin_for(server)
            spaces = seed_regular_windows(data, origin)
            driver = driver_type(executable, data, origin, log, server.requests)
            try:
                exercise(driver, atspi, server, spaces, report, tab_close=options.tab_close)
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
