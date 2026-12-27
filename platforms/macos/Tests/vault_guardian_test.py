"""Exercise only a disposable encrypted image; never read a browser profile."""

import argparse
import base64
import json
import os
import plistlib
import select
import shutil
import stat
import subprocess
import time
from pathlib import Path


def inventory(image):
    data = subprocess.check_output(["/usr/bin/hdiutil", "info", "-plist"], timeout=15)
    return next((item for item in plistlib.loads(data).get("images", []) if item.get("image-path") == str(image)), None)


def event(process, timeout=45):
    ready, _, _ = select.select([process.stdout], [], [], timeout)
    assert ready, "Guardian response timed out"
    return json.loads(process.stdout.readline())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--helper", type=Path, required=True)
    parser.add_argument("--root", type=Path, required=True)
    args = parser.parse_args()
    helper, root = args.helper.resolve(), args.root.resolve()
    root.mkdir(parents=True, exist_ok=True)
    assert not any(root.iterdir()), "Use an empty, disposable test directory"
    image, mount = root / "fixture.sparsebundle", root / "mount"
    mount.mkdir(mode=0o000)
    key = base64.b64encode(os.urandom(32)) + b"\0"
    marker = b"aven-vault-dummy-secret-527bf1d8"
    receipt = {}
    guardian = None
    try:
        created = subprocess.run([str(helper), "create", str(image)], input=key, capture_output=True, timeout=45)
        assert created.returncode == 0 and json.loads(created.stdout)["phase"] == "created"
        encrypted = subprocess.check_output(["/usr/bin/hdiutil", "isencrypted", "-plist", str(image)], timeout=15)
        assert plistlib.loads(encrypted)["encrypted"]
        receipt["aes_image_created"] = True
        for name, secret in [("missing_key", b""), ("wrong_key", base64.b64encode(os.urandom(32)) + b"\0")]:
            start = time.monotonic()
            rejected = subprocess.run(
                [str(helper), "attach", str(image), str(mount), str(os.getpid())],
                input=secret,
                capture_output=True,
                timeout=10,
            )
            assert rejected.returncode != 0 and json.loads(rejected.stdout)["phase"] == "failed"
            receipt[name + "_rejected_seconds"] = round(time.monotonic() - start, 3)
        guardian = subprocess.Popen(
            [str(helper), "attach", str(image), str(mount), str(os.getpid())],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        guardian.stdin.write(key)
        guardian.stdin.flush()
        ready = event(guardian)
        assert ready["phase"] == "ready" and mount.stat().st_dev != root.stat().st_dev
        (mount / "fixture-secret").write_bytes(marker)
        assert (mount / "fixture-secret").read_bytes() == marker
        receipt["mode_zero_mountpoint_supported"] = True
        duplicate = subprocess.run(
            [str(helper), "attach", str(image), str(mount), str(os.getpid())],
            input=key,
            capture_output=True,
            timeout=10,
        )
        assert duplicate.returncode != 0
        receipt["already_attached_rejected"] = True
        guardian.stdin.close()
        assert event(guardian)["phase"] == "sealed"
        assert guardian.wait(timeout=10) == 0
        assert inventory(image) is None
        assert stat.S_IMODE(mount.stat().st_mode) == 0
        try:
            (mount / "unexpected").write_bytes(marker)
        except PermissionError:
            receipt["sealed_mountpoint_denies_writes"] = True
        else:
            raise AssertionError("Sealed mountpoint accepted plaintext")
        for band in (image / "bands").iterdir():
            assert marker not in band.read_bytes()
        receipt["no_plaintext_marker_in_bands"] = True
        # Closing the actual parent's control pipe is also the crash cleanup signal.
        child_code = """
import os, subprocess, sys
args=sys.argv[1:]; args[-1]=str(os.getpid())
p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=sys.stdout.buffer, stderr=subprocess.DEVNULL)
p.stdin.write(sys.stdin.buffer.read(45)); p.stdin.flush()
sys.stdin.buffer.read(1)
os._exit(0)
"""
        parent = subprocess.Popen(
            ["/usr/bin/python3", "-c", child_code, str(helper), "attach", str(image), str(mount), "PARENT"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        parent.stdin.write(key)
        parent.stdin.flush()
        assert event(parent)["phase"] == "ready"
        parent.stdin.close()
        assert event(parent)["phase"] == "sealed"
        assert parent.wait(timeout=10) == 0 and inventory(image) is None
        receipt["parent_crash_seals_image"] = True
    finally:
        if guardian and guardian.poll() is None:
            if not guardian.stdin.closed:
                guardian.stdin.close()
            guardian.wait(timeout=45)
        mounted = inventory(image)
        if mounted:
            devices = [item.get("dev-entry", "") for item in mounted.get("system-entities", [])]
            device = next(value for value in devices if value.startswith("/dev/disk") and value[9:].isdigit())
            subprocess.run(["/usr/bin/hdiutil", "detach", "-force", device], check=True, timeout=30)
        # The sealed mount point is empty. Remove it via its parent without reopening access.
        mount.rmdir()
    print(json.dumps(receipt, indent=2))
    shutil.rmtree(root)


if __name__ == "__main__":
    main()
