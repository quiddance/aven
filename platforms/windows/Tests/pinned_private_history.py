"""Read only the disposable native fixture's SQLite download-history counts."""

import argparse
import json
import os
import re
import sqlite3
import sys
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--profile-root", type=Path, required=True)
    parser.add_argument("--profile-id", required=True)
    args = parser.parse_args()
    if os.name != "nt" or not sys.flags.isolated or not sys.dont_write_bytecode:
        raise SystemExit("Use the pinned Windows interpreter -I -B.")
    root = args.profile_root
    temp = Path(os.environ["TEMP"]).resolve(strict=True)
    if (
        root.name != "profile"
        or not re.fullmatch(r"aven-private-fixture-[a-f0-9]{32}", root.parent.name)
        or not re.fullmatch(r"[A-Fa-f0-9]{8}(?:-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}", args.profile_id)
        or root.resolve(strict=True) != root
        or root.parent.parent != temp
        or root.parent.is_symlink()
        or not root.is_dir()
        or root.is_symlink()
    ):
        raise ValueError("Expected the exact plain disposable fixture profile")
    output = {"status": "failed", "databases": []}
    for profile in ("Default", "Profile " + args.profile_id):
        path = root / profile / "History"
        if not path.exists():
            if profile != "Default":
                raise ValueError("The exact ordinary registered profile has no History database")
            continue
        if not path.is_file() or path.is_symlink() or path.parent.is_symlink():
            raise ValueError("Expected a plain fixture History database")
        with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as database:
            database.execute("PRAGMA query_only=ON")
            count = database.execute(
                "SELECT COUNT(*) FROM downloads "
                "WHERE target_path LIKE ? OR target_path LIKE ? OR current_path LIKE ? OR current_path LIKE ?",
                (
                    "%\\aven-private.txt",
                    "%\\aven-private-slow.bin",
                    "%\\aven-private.txt%",
                    "%\\aven-private-slow.bin%",
                ),
            ).fetchone()[0]
            private_urls = database.execute(
                "SELECT COUNT(*) FROM downloads_url_chains WHERE url LIKE 'http://127.0.0.1:%/attachment-private%'"
            ).fetchone()[0]
            ordinary = database.execute(
                "SELECT COUNT(*) FROM downloads WHERE target_path = ?",
                (str(root / "Downloads" / "aven-complete.txt"),),
            ).fetchone()[0]
        output["databases"].append(
            {
                "registered_profile": profile != "Default",
                "private_path_rows": count,
                "private_url_rows": private_urls,
                "ordinary_completed_rows": ordinary,
            }
        )
    regular = [row for row in output["databases"] if row["registered_profile"]]
    if (
        len(regular) != 1
        or regular[0]["ordinary_completed_rows"] != 1
        or any(row["private_path_rows"] or row["private_url_rows"] for row in output["databases"])
    ):
        raise ValueError("Private or ordinary download-history counts differ from the exact fixture")
    repository = root / "Default" / "AvenDownloads.sqlite"
    if not repository.is_file() or repository.is_symlink() or repository.parent.is_symlink():
        raise ValueError("The current native drawer requires its exact regular repository")
    with sqlite3.connect(repository.as_uri() + "?mode=ro", uri=True) as database:
        database.execute("PRAGMA query_only=ON")
        private_rows = database.execute(
            "SELECT COUNT(*) FROM downloads WHERE name IN (?,?) OR source LIKE ?",
            ("aven-private.txt", "aven-private-slow.bin", "http://127.0.0.1:%/attachment-private%"),
        ).fetchone()[0]
        ordinary_rows = database.execute(
            "SELECT COUNT(*) FROM downloads WHERE name=? AND profile=? AND state=1",
            ("aven-complete.txt", args.profile_id.upper()),
        ).fetchone()[0]
    if private_rows or ordinary_rows != 1:
        raise ValueError("Private drawer records contaminated the regular repository")
    output["repository"] = {"private_rows": private_rows, "ordinary_completed_rows": ordinary_rows}
    output["status"] = "passed"
    print(json.dumps(output), flush=True)


if __name__ == "__main__":
    main()
