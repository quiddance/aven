#!/usr/bin/env python3
"""Exercise the actual additive Downloads/Media repository exports."""

import argparse
import ctypes as c
import tempfile
from pathlib import Path
from uuid import uuid4

from pinned_library_host import CP, IP, VP, Snapshot, bind, repository_checks

LV = c.CFUNCTYPE(None, VP, CP, CP, CP, CP, CP, CP, CP, c.c_double, c.c_double, c.c_int32, c.c_uint32, c.c_uint32)
FV = c.CFUNCTYPE(None, VP, CP, CP, CP, CP)
RV = c.CFUNCTYPE(None, VP, CP, CP, CP, CP, c.c_double, c.c_int32, c.c_uint32)


def media_checks(root, binary):
    lib = c.CDLL(str(binary))
    opened = bind(lib, "aven_download_repository_open", [CP, IP], VP)
    close = bind(lib, "aven_download_repository_close", [VP], None)
    upsert = bind(lib, "aven_download_repository_upsert", [VP, CP, c.POINTER(Snapshot), c.c_uint32], c.c_int32)
    capture = bind(lib, "aven_download_repository_upsert_capture", [VP, CP, c.POINTER(Snapshot)], c.c_int32)
    visit = bind(
        lib,
        "aven_download_repository_visit_library",
        [VP, c.POINTER(CP), c.c_uint32, CP, CP, CP, c.c_int32, c.c_int32, c.c_double, CP, c.c_int32, VP, LV],
        c.c_int32,
    )
    record = bind(lib, "aven_download_repository_library_record", [VP, CP, CP, VP, RV], c.c_int32)
    check = bind(lib, "aven_download_repository_check_library_file", [VP, CP, CP, CP, c.c_int32, CP, IP], c.c_int32)
    reference = bind(lib, "aven_download_repository_file_reference", [VP, CP, CP, c.c_double, VP, FV], c.c_int32)
    rename = bind(lib, "aven_download_repository_reconcile_rename", [VP, CP, CP, c.c_double, CP, CP, CP, CP], c.c_int32)
    remove = bind(lib, "aven_download_repository_remove_library_record", [VP, CP, CP], c.c_int32)
    profiles = [str(uuid4()).upper().encode() for _ in range(3)]
    status = c.c_int32(-1)
    handle = opened(str(root / "Media.sqlite").encode(), c.byref(status))
    assert handle and status.value == 0
    file = root / "photo.png"
    payload = b"Owned fixture, no file decoder involved in database tests."
    file.write_bytes(payload)
    identity = b"verified-fixture-identity"
    snapshots = []
    try:
        for index in range(45):
            row = Snapshot(
                str(uuid4()).upper().encode(),
                f"Photo {index}.png".encode(),
                str(file).encode(),
                b"https://downloads.example/photo",
                b"image/png",
                b"image",
                identity,
                1800000000,
                20,
                40,
                0,
                1,
                0,
            )
            snapshots.append(row)
            assert upsert(handle, profiles[index % 3], c.byref(row), 1) == 0
        shot = Snapshot(
            str(uuid4()).upper().encode(),
            b"Screenshot.png",
            str(file).encode(),
            b"",
            b"image/png",
            b"image",
            identity,
            1800000001,
            20,
            20,
            0,
            1,
            0,
        )
        assert capture(handle, profiles[0], c.byref(shot)) == 0
        assert capture(handle, profiles[1], c.byref(shot)) != 0
        shot_id = b"capture:" + shot.guid

        def page(allowed=profiles[:2], selected=None, kind=b"all", state=-1, media=1, cursor=None, query=b""):
            rows = []

            @LV
            def visitor(
                _, profile, item, name, _host, item_kind, _mime, _detail, started, progress, item_state, flags, actions
            ):
                rows.append(
                    dict(
                        profile=profile,
                        id=item,
                        name=name,
                        kind=item_kind,
                        started=started,
                        progress=progress,
                        state=item_state,
                        flags=flags,
                        actions=actions,
                    )
                )

            array = (CP * len(allowed))(*allowed)
            result = visit(
                handle,
                array,
                len(array),
                selected,
                query,
                kind,
                state,
                media,
                cursor["started"] if cursor else 0,
                cursor["id"] if cursor else None,
                20,
                None,
                visitor,
            )
            return result, rows

        code, first = page()
        code2, second = page(cursor=first[-1])
        assert code == code2 == 0 and len(first) == 20 and len(second) == 11
        rows = first + second
        assert len({row["id"] for row in rows}) == 31
        assert all(row["profile"] in profiles[:2] for row in rows)
        assert rows == sorted(rows, key=lambda row: (row["started"], row["id"]), reverse=True)
        screen = next(row for row in rows if row["id"] == shot_id)
        assert not screen["actions"] & 32 and screen["actions"] & 1
        assert page(selected=profiles[2])[0] != 0
        assert page(allowed=[profiles[0], profiles[0]])[0] != 0
        assert page(kind=b"document")[0] != 0
        assert page(cursor={"id": b"capture:../bad", "started": 1800000000})[0] != 0
        assert page(cursor={"id": profiles[2] + b":" + snapshots[2].guid, "started": 1800000000})[0] != 0
        assert page(state=99)[0] != 0
        assert page(media=0)[0] == 0 and all(not row["id"].startswith(b"capture:") for row in page(media=0)[1])
        output = []

        @RV
        def metadata(_, name, path, source, mime, started, state, flags):
            output.append((name, path, source, mime, started, state, flags))

        assert record(handle, profiles[0], shot_id, None, metadata) == 0 and output[0][1] == str(file).encode()
        assert record(handle, profiles[1], shot_id, None, metadata) != 0
        permitted = c.c_int32(-1)
        assert (
            check(handle, profiles[0], shot_id, str(file).encode(), 2, None, c.byref(permitted)) == 0
            and permitted.value == 0
        )
        assert record(handle, profiles[0], shot_id, None, metadata) == 0
        assert (
            check(handle, profiles[0], shot_id, str(file).encode(), 0, identity, c.byref(permitted)) == 0
            and permitted.value == 1
        )
        assert (
            check(handle, profiles[0], shot_id, str(file).encode(), 0, b"replaced", c.byref(permitted)) == 0
            and permitted.value == 0
        )
        assert record(handle, profiles[0], shot_id, None, metadata) == 0
        assert (
            check(handle, profiles[0], shot_id, str(file).encode(), 0, identity, c.byref(permitted)) != 0
            and permitted.value == 0
        )
        assert remove(handle, profiles[0], shot_id) == 0 and file.read_bytes() == payload
        original = snapshots[0]
        key = profiles[0] + b":" + original.guid
        paths = []

        @FV
        def inspect(_, engine_name, engine_path, path, file_id):
            paths.append((engine_name, engine_path, path, file_id))

        assert reference(handle, profiles[0], key, original.started, None, inspect) == 0
        assert reference(handle, profiles[1], key, original.started, None, inspect) != 0
        assert reference(handle, profiles[0], key, original.started + 1, None, inspect) != 0
        assert paths == [(original.name, original.path, original.path, identity)]
        renamed = root / "Renamed.png"
        file.rename(renamed)
        file.write_bytes(b"Replacement")
        changed = str(renamed).encode()

        def reconcile(old=original.path, new=changed, name=b"Renamed.png", observed=identity, started=original.started):
            return rename(handle, profiles[0], key, started, old, new, name, observed)

        assert reconcile(observed=b"replacement") != 0
        assert reconcile(started=original.started + 1) != 0
        assert reconcile(new=str(root / "other" / renamed.name).encode()) != 0
        assert reconcile(name=b"Renamed.exe", new=str(renamed.with_suffix(".exe")).encode()) != 0
        assert reconcile(name=b"Mismatch.png") != 0
        assert reconcile() == 0
        assert reconcile() != 0  # A late callback cannot overwrite the new path.
        original.identity = b"replacement"
        assert upsert(handle, profiles[0], c.byref(original), 1) == 0
        assert reference(handle, profiles[0], key, original.started, None, inspect) == 0
        assert paths[-1] == (original.name, original.path, changed, identity)
        match = page(query=b"Renamed")[1]
        assert len(match) == 1 and match[0]["id"] == key and match[0]["actions"] & (64 | 128) == (64 | 128)
        assert check(handle, profiles[0], key, original.path, 0, b"replacement", c.byref(permitted)) != 0
        assert permitted.value == 0
        assert check(handle, profiles[0], key, changed, 0, identity, c.byref(permitted)) == 0 and permitted.value == 1
        assert remove(handle, profiles[0], key) == 0
        assert reference(handle, profiles[0], key, original.started, None, inspect) != 0
        assert renamed.read_bytes() == payload and file.read_bytes() == b"Replacement"
        running = Snapshot(
            str(uuid4()).upper().encode(),
            b"Running.png",
            str(file).encode(),
            b"https://downloads.example/running",
            b"image/png",
            b"image",
            None,
            1800000002,
            20,
            40,
            2,
            0,
            0,
        )
        assert upsert(handle, profiles[0], c.byref(running), 1) == 0
        _, active = page(state=0)
        assert (
            len(active) == 1
            and active[0]["progress"] == 0.5
            and active[0]["actions"] & 4
            and not active[0]["actions"] & (1 | 64 | 128)
        )
        assert remove(handle, profiles[0], active[0]["id"]) != 0
        running.flags = 4
        assert upsert(handle, profiles[0], c.byref(running), 1) == 0
        _, active = page(state=0)
        assert active[0]["flags"] & 4 and not active[0]["actions"] & (1 | 128)
        assert (
            check(handle, profiles[0], active[0]["id"], str(file).encode(), 0, identity, c.byref(permitted)) != 0
            and permitted.value == 0
        )
        print(
            "Media repository: all-profile stable pagination, capture/profile isolation, shared actions/progress, malformed/foreign inputs, guarded renames, unverified/replaced/blocked files and metadata-only removal passed."
        )
    finally:
        close(handle)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repository", required=True, type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="aven-media-abi-") as temporary:
        root = Path(temporary)
        repository_checks(root, args.repository.resolve())
        media_checks(root, args.repository.resolve())


if __name__ == "__main__":
    main()
