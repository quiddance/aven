"""Exercise the real updater parser with a temporary key and a local-only test manifest."""

import base64
import datetime
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path


def check(folder):
    plan = json.loads((folder / "plan.json").read_bytes())
    notes = (folder / "notes.md").read_bytes().decode()
    data = b"test fixture"
    manifest = {
        "product": "Aven",
        "schema": 1,
        "version": plan["version"],
        "expires": (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=1)).isoformat(
            timespec="seconds"
        ),
        "notes": notes,
        "artifacts": [
            {
                "os": plan["os"],
                "arch": plan["arch"],
                "size": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
                "url": "https://example.invalid/test.tar.gz",
            }
        ],
    }
    with tempfile.TemporaryDirectory() as tmp:
        key = Path(tmp) / "key"
        path = Path(tmp) / "test.json"
        path.write_text(json.dumps(manifest))
        command = ["go", "-C", "updater", "run", "."]
        subprocess.check_output([*command, "keygen", key])
        envelope = json.loads(subprocess.check_output([*command, "sign", key, path]))
        if json.loads(base64.b64decode(envelope["manifest"])) != manifest:
            raise ValueError("The Go updater did not preserve the preview manifest")
    print("Updater accepted preview notes and numeric version.")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
