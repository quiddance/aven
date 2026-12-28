"""Opt-in release library smoke. Run with an absolute path to the built library."""

import ctypes
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def check(library, enabled, expected):
    engine = ctypes.CDLL(str(library))
    engine.aven_adblock_initialize.restype = None
    engine.aven_adblock_automatic_updates.argtypes = [ctypes.c_bool]
    engine.aven_adblock_automatic_updates.restype = None
    engine.aven_adblock_revision.restype = ctypes.c_uint64
    engine.aven_adblock_matches.argtypes = [ctypes.c_char_p] * 4 + [ctypes.c_bool] * 2
    engine.aven_adblock_matches.restype = ctypes.c_uint8

    engine.aven_adblock_initialize()
    engine.aven_adblock_automatic_updates(enabled)
    deadline = time.monotonic() + (150 if enabled else 10)
    while not (revision := engine.aven_adblock_revision()):
        if time.monotonic() >= deadline:
            raise RuntimeError("no signed revision installed")
        time.sleep(0.1)
    if expected and revision != expected:
        raise RuntimeError("unexpected restored revision")
    for url, category in [
        (b"https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js", 1),
        (b"https://www.google-analytics.com/analytics.js", 2),
    ]:
        mask = engine.aven_adblock_matches(url, b"https://example.org/", b"script", b"GET", True, True)
        if not mask & category:
            raise RuntimeError("missing category match")
    print(revision)


def smoke(library):
    with tempfile.TemporaryDirectory() as home:
        env = dict(os.environ, HOME=home, LOCALAPPDATA=home, LORICA_SMOKE_HOME=home)
        command = [sys.executable, __file__, str(library)]
        revision = subprocess.check_output([*command, "fetch", "0"], env=env, text=True).strip()
        subprocess.run([*command, "restore", revision], env=env, check=True)
        print(f"Installed and restored signed revision {revision}")


if __name__ == "__main__":
    path = Path(sys.argv[1]).resolve(strict=True)
    if len(sys.argv) == 2:
        smoke(path)
    elif os.environ["LORICA_SMOKE_HOME"] == os.environ["HOME"] == os.environ["LOCALAPPDATA"]:
        check(path, sys.argv[2] == "fetch", int(sys.argv[3]))
    else:
        sys.exit("requires an isolated directory")
