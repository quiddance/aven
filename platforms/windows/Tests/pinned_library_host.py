#!/usr/bin/env python3
"""Exercise the actual shared Library ABIs; never opens a native browser."""

import argparse
import ctypes as c
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

P, W, HOME, WORK, LIVE, A, B, BAD, PRIMARY = [f"F0000000-0000-0000-0000-{i:012d}" for i in range(1, 10)]
VP, CP, IP, PP = c.c_void_p, c.c_char_p, c.POINTER(c.c_int32), c.POINTER(c.c_void_p)
AV = c.CFUNCTYPE(None, VP, CP, CP, CP, CP, c.c_double, c.c_int32)
WV = c.CFUNCTYPE(None, VP, c.c_int32, CP, CP, CP, CP, CP, CP, c.c_uint32)
DV = c.CFUNCTYPE(None, VP, CP, CP, CP, CP, CP, c.c_double, c.c_int64, c.c_int64, c.c_int64, c.c_int32, c.c_uint32)


def bind(lib, name, args, result):
    function = getattr(lib, name)
    function.argtypes, function.restype = args, result
    return function


def archive_checks(path, binary):
    lib = c.CDLL(str(binary))
    dispose = bind(lib, "aven_core_dispose_string", [VP], None)
    opened = bind(lib, "aven_core_workspace_open", [CP, IP, PP], VP)
    closed = bind(lib, "aven_core_workspace_close", [VP], None)
    child_open = bind(lib, "aven_core_regular_window_open", [VP, VP], VP)
    child_close = bind(lib, "aven_core_regular_window_close", [VP], None)
    selection = bind(lib, "aven_core_regular_window_selection", [VP, PP, PP], c.c_int32)
    visit = bind(lib, "aven_core_workspace_visit", [VP, VP, WV], None)
    archive = bind(lib, "aven_core_workspace_visit_archive", [VP, CP, CP, VP, AV], c.c_int32)
    restore = bind(lib, "aven_core_workspace_restore_archived_tab_in_window", [VP, VP, CP, CP, IP, PP], VP)
    legacy = bind(lib, "aven_core_workspace_restore_archived_tab", [VP, CP, CP, IP, PP], VP)

    def take(pointer):
        text = c.string_at(pointer).decode() if pointer else None
        dispose(pointer)
        return text

    def open_owner(file):
        status, error = c.c_int32(-1), VP()
        handle = opened(str(file).encode(), c.byref(status), c.byref(error))
        assert handle and status.value == 0, take(error)
        return handle

    def selected(child):
        space, tab = VP(), VP()
        assert selection(child, c.byref(space), c.byref(tab)) == 0
        return take(space), take(tab)

    def primary_selected(owner):
        result = []

        @WV
        def visitor(_, kind, item, _container, _profile, _title, _url, _icon, flags):
            if kind == 3 and flags & 1:
                result.append(item.decode())

        visit(owner, None, visitor)
        return result

    def rows(owner, query=b"", profile=None):
        result = []

        @AV
        def visitor(_, item, title, _host, profile_id, _closed, available):
            result.append((item.decode(), title.decode(), profile_id.decode(), available))

        assert archive(owner, query, profile, None, visitor) == 0
        return result

    def restored(owner, child, item, profile, old=False):
        status, error = c.c_int32(-1), VP()
        args = [owner, item.encode(), profile.encode(), c.byref(status), c.byref(error)]
        if not old:
            args.insert(1, child)
        result = (legacy if old else restore)(*args)
        return status.value, take(result), take(error)

    seed = {
        "version": 1,
        "profiles": [{"id": P, "name": "Personal"}, {"id": W, "name": "Work"}],
        "spaces": [
            {
                "id": HOME,
                "name": "Home",
                "symbol": "house.fill",
                "profileID": P,
                "tabs": [{"id": LIVE, "url": "https://live.example/", "title": "Live draft", "pinned": False}],
                "selectedTabID": LIVE,
            },
            {"id": WORK, "name": "Work", "symbol": "briefcase", "profileID": W, "tabs": []},
        ],
        "selectedSpaceID": HOME,
        "archivedTabs": [],
    }
    for index, (item, profile, space, url, title) in enumerate(
        [
            (A, P, HOME, "https://archive.example/personal", "Saved Personal"),
            (B, W, WORK, "https://archive.example/work", "Saved Work"),
            (BAD, P, HOME, "about:blank", "Unsupported"),
            (PRIMARY, P, HOME, "https://archive.example/primary", "Primary route"),
        ]
    ):
        seed["archivedTabs"].append(
            {
                "id": item,
                "closedAt": 1,
                "spaceID": space,
                "profileID": profile,
                "tab": {
                    "id": f"F0000000-0000-0000-0000-{100 + index:012d}",
                    "url": url,
                    "title": title,
                    "pinned": False,
                },
            }
        )
    path.write_text(json.dumps(seed))
    other_path = path.with_name("other.json")
    other_path.write_text(json.dumps(seed))
    owner, other = open_owner(path), open_owner(other_path)
    child, wrong_child = child_open(owner, None), child_open(other, None)
    assert child and wrong_child
    try:
        assert selected(child) == (HOME, None) and primary_selected(owner) == [LIVE]
        all_rows = rows(owner)
        assert len(all_rows) == 4 and next(row for row in all_rows if row[0] == BAD)[3] == 0
        assert rows(owner, b"saved personal", P.encode())[0][0] == A
        assert rows(owner, b"saved personal", W.encode()) == []
        before = path.read_bytes()
        for target, item, profile in [(child, A, W), (child, BAD, P), (wrong_child, A, P)]:
            status, tab, _ = restored(owner, target, item, profile)
            assert status != 0 and tab is None and path.read_bytes() == before
            assert selected(child) == (HOME, None) and primary_selected(owner) == [LIVE]
            assert rows(owner) == all_rows
        backup = path.with_suffix(".saved")
        path.rename(backup)
        path.mkdir()
        try:
            status, tab, _ = restored(owner, child, A, P)
            assert status != 0 and tab is None and backup.read_bytes() == before
            assert selected(child) == (HOME, None) and primary_selected(owner) == [LIVE]
            assert rows(owner) == all_rows
        finally:
            path.rmdir()
            backup.rename(path)
        status, first, error = restored(owner, child, A, P)
        assert status == 0 and first and error is None
        assert selected(child) == (HOME, first) and primary_selected(owner) == [LIVE]
        assert first not in {LIVE, A, seed["archivedTabs"][0]["tab"]["id"]}
        after = path.read_bytes()
        assert restored(owner, child, A, P)[0] != 0 and path.read_bytes() == after
        assert selected(child) == (HOME, first) and primary_selected(owner) == [LIVE]
        status, second, error = restored(owner, child, B, W)
        assert status == 0 and second and error is None
        assert selected(child) == (WORK, second) and primary_selected(owner) == [LIVE]
        durable = json.loads(path.read_text())
        assert durable["selectedSpaceID"] == HOME and durable["spaces"][0]["selectedTabID"] == LIVE
        assert {first, second, LIVE}.issubset({tab["id"] for space in durable["spaces"] for tab in space["tabs"]})
        assert {row[0] for row in rows(owner)} == {BAD, PRIMARY}
        child_close(child)
        child = None
        assert primary_selected(owner) == [LIVE]
        status, primary, error = restored(owner, None, PRIMARY, P, old=True)
        assert status == 0 and primary and error is None and primary_selected(owner) == [primary]
        return [
            "archive_search_profile_filter",
            "unsupported_row",
            "profile_mismatch_preserves_bytes",
            "foreign_child_rejected",
            "atomic_save_refusal_rolls_back",
            "child_restore_preserves_primary_selection",
            "fresh_stable_restore_identity",
            "stale_archive_rejected",
            "cross_profile_child_restore",
            "child_close_retains_durable_tabs",
            "legacy_primary_restore",
        ]
    finally:
        if child:
            child_close(child)
        child_close(wrong_child)
        closed(other)
        closed(owner)


class Snapshot(c.Structure):
    _fields_ = [(field, CP) for field in ["guid", "name", "path", "source", "mime", "kind", "identity"]] + [
        ("started", c.c_double),
        ("received", c.c_int64),
        ("total", c.c_int64),
        ("speed", c.c_int64),
        ("state", c.c_int32),
        ("flags", c.c_uint32),
    ]


def repository_checks(root, binary):
    lib = c.CDLL(str(binary))
    opened = bind(lib, "aven_download_repository_open", [CP, IP], VP)
    close = bind(lib, "aven_download_repository_close", [VP], None)
    upsert = bind(lib, "aven_download_repository_upsert", [VP, CP, c.POINTER(Snapshot), c.c_uint32], c.c_int32)
    visit = bind(
        lib,
        "aven_download_repository_visit",
        [VP, CP, CP, CP, c.c_int32, c.c_int32, c.c_double, CP, c.c_int32, VP, DV],
        c.c_int32,
    )
    check = bind(lib, "aven_download_repository_check_completed_file", [VP, CP, CP, CP, c.c_int32, CP, IP], c.c_int32)
    status = c.c_int32(-1)
    handle = opened(str(root / "Downloads.sqlite").encode(), c.byref(status))
    assert handle and status.value == 0
    path = root / "fixture.bin"
    path.write_bytes(b"shared repository fixture")

    def observed_identity():
        metadata = path.stat()
        return f"host:{metadata.st_dev}:{metadata.st_ino}:{metadata.st_ctime_ns}".encode()

    original_identity = observed_identity()
    try:
        records = [
            Snapshot(
                f"D0000000-0000-0000-0000-{index:012d}".encode(),
                f"File {index}.bin".encode(),
                str(path).encode(),
                b"https://downloads.example/file",
                b"application/octet-stream",
                b"other",
                None if index == 45 else original_identity,
                1800000000 + index,
                25,
                25,
                0,
                1,
                4 if index == 45 else 0,
            )
            for index in range(46)
        ]
        batch = (Snapshot * len(records))(*records)
        assert upsert(handle, P.encode(), batch, len(batch)) == 0
        assert upsert(handle, W.encode(), c.byref(records[0]), 1) == 0

        def page(profile, query=b"", cursor=None):
            result = []

            @DV
            def visitor(_, profile, guid, name, host, _kind, started, _received, _total, _speed, state, flags):
                result.append((profile.decode(), guid.decode(), name.decode(), host.decode(), started, state, flags))

            assert (
                visit(
                    handle,
                    profile.encode(),
                    query,
                    None,
                    1,
                    0,
                    cursor[4] if cursor else 0,
                    cursor[1].encode() if cursor else None,
                    40,
                    None,
                    visitor,
                )
                == 0
            )
            return result

        first = page(P)
        second = page(P, cursor=first[-1])
        assert len(first) == 40 and len(second) == 6 and len({row[1] for row in first + second}) == 46
        assert first[0][6] & 4 and all(row[0] == P for row in first + second)
        assert len(page(W)) == 1 and len(page(P, b"File 12")) == 1 and not page(P, b"no match")
        unverified = Snapshot(
            b"D0000000-0000-0000-0000-000000000099",
            b"Unverified.bin",
            str(path).encode(),
            b"https://downloads.example/unverified",
            b"application/octet-stream",
            b"other",
            None,
            1800000099,
            25,
            25,
            0,
            1,
            0,
        )
        assert upsert(handle, P.encode(), c.byref(unverified), 1) == 0
        assert not page(P, b"Unverified")
        unverified.identity = original_identity
        assert upsert(handle, P.encode(), c.byref(unverified), 1) == 0
        assert len(page(P, b"Unverified")) == 1
        can_reveal = c.c_int32(-1)
        assert (
            check(handle, P.encode(), records[0].guid, str(path).encode(), 0, original_identity, c.byref(can_reveal))
            == 0
        )
        assert can_reveal.value == 1
        content = path.read_bytes()
        replacement = root / "replacement.bin"
        replacement.write_bytes(content)
        replacement.replace(path)
        changed_identity = observed_identity()
        assert changed_identity != original_identity
        assert (
            check(handle, P.encode(), records[0].guid, str(path).encode(), 0, changed_identity, c.byref(can_reveal))
            == 0
        )
        assert can_reveal.value == 0 and path.read_bytes() == content
        assert upsert(handle, P.encode(), c.byref(records[0]), 1) == 0
        assert not page(P, b"File 0")
        assert len(page(W)) == 1 and len(page(P)) == 40
        path.unlink()
        assert check(handle, P.encode(), records[1].guid, str(path).encode(), 1, None, c.byref(can_reveal)) == 0
        assert not path.exists()
        assert can_reveal.value == 0
        return [
            "repository_real_pagination",
            "repository_profile_and_search_filter",
            "repository_blocked_row_metadata",
            "repository_unverified_completion_hidden_until_verified",
            "repository_identity_mismatch",
            "repository_missing_observation",
            "repository_never_modifies_file",
        ]
    finally:
        close(handle)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bridge", type=Path, required=True)
    parser.add_argument("--repository", type=Path, required=True)
    parser.add_argument("--legacy-bridge", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="aven-library-abi-") as temporary:
        root = Path(temporary)
        cases = archive_checks(root / "Workspace.json", args.bridge.resolve())
        cases += repository_checks(root, args.repository.resolve())
    if args.legacy_bridge:
        subprocess.run(
            [
                sys.executable,
                "-c",
                "import ctypes,sys; assert not hasattr(ctypes.CDLL(sys.argv[1]), "
                "'aven_core_workspace_restore_archived_tab_in_window')",
                str(args.legacy_bridge.resolve()),
            ],
            check=True,
        )
        cases.append("legacy_runtime_missing_optional_child_restore")
    result = {
        "status": "passed",
        "basis": "real host Swift ABIs; no Windows, Chromium, or Shell execution",
        "cases": cases,
        "artifacts": {
            str(path.resolve()): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in [args.bridge, args.repository] + ([args.legacy_bridge] if args.legacy_bridge else [])
        },
    }
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"Passed {len(cases)} real shared ABI cases")


if __name__ == "__main__":
    main()
