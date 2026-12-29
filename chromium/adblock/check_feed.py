"""Opt-in release library smoke. Run with an absolute path to the built library."""

import ctypes
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def check(library, enabled, expected, packs):
    engine = ctypes.CDLL(str(library))
    engine.aven_adblock_initialize.restype = None
    engine.aven_adblock_automatic_updates.argtypes = [ctypes.c_bool]
    engine.aven_adblock_automatic_updates.restype = None
    engine.aven_adblock_revision.restype = ctypes.c_uint64
    engine.aven_adblock_matches.argtypes = [ctypes.c_char_p] * 4 + [ctypes.c_bool] * 2
    engine.aven_adblock_matches.restype = ctypes.c_uint8

    engine.aven_adblock_select_packs.argtypes = [ctypes.c_uint8, ctypes.c_bool, ctypes.c_void_p]
    engine.aven_adblock_select_packs.restype = None
    engine.aven_adblock_pack_revision.argtypes = [ctypes.c_uint8]
    engine.aven_adblock_pack_revision.restype = ctypes.c_uint64
    engine.aven_adblock_initialize()
    if packs:
        engine.aven_adblock_select_packs(11, True, None)
    engine.aven_adblock_automatic_updates(enabled)
    deadline = time.monotonic() + (300 if enabled else 15)
    while not (revision := engine.aven_adblock_revision()):
        if time.monotonic() >= deadline:
            raise RuntimeError("no signed revision installed")
        time.sleep(0.1)
    versions = {"base": revision}
    if packs:
        for bit, channel in [(1, "germany"), (8, "italy"), (2, "cookie")]:
            while not (active := engine.aven_adblock_pack_revision(bit)):
                if time.monotonic() >= deadline:
                    raise RuntimeError(f"missing signed {channel} pack")
                time.sleep(0.1)
            versions[channel] = active
        for selection, base_ads, blocked in [(11, True, 11), (2, False, 2), (1, True, 1), (8, True, 8), (0, True, 0)]:
            engine.aven_adblock_select_packs(selection, base_ads, None)
            for bit, host in [(1, b"adnx.de"), (8, b"ad-hub.it"), (2, b"acconsento.click")]:

                def match(eligible, host=host):
                    return engine.aven_adblock_matches(
                        b"https://" + host + b"/fixture.js", b"https://example.org/", b"script", b"GET", eligible, False
                    )

                if bool(match(True)) != bool(blocked & bit) or match(False):
                    raise RuntimeError(f"Wrong site or pack eligibility for {host}")
    if expected and versions != expected:
        raise RuntimeError("unexpected restored revision")
    for url, category in [
        (b"https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js", 1),
        (b"https://www.google-analytics.com/analytics.js", 2),
    ]:
        mask = engine.aven_adblock_matches(url, b"https://example.org/", b"script", b"GET", True, True)
        if not mask & category:
            raise RuntimeError("missing category match")
    print(json.dumps(versions))


def smoke(library, packs):
    with tempfile.TemporaryDirectory() as home:
        env = dict(os.environ, HOME=home, LOCALAPPDATA=home, LORICA_SMOKE_HOME=home)
        command = [sys.executable, __file__, str(library), "packs" if packs else "base"]
        revision = subprocess.check_output([*command, "fetch", "0"], env=env, text=True).strip()
        subprocess.run([*command, "restore", revision], env=env, check=True)
        print(f"Installed and restored signed revision {revision}")


if __name__ == "__main__":
    path = Path(sys.argv[1]).resolve(strict=True)
    if sys.argv[2:] in ([], ["--packs"]):
        smoke(path, len(sys.argv) == 3)
    elif os.environ["LORICA_SMOKE_HOME"] == os.environ["HOME"] == os.environ["LOCALAPPDATA"]:
        check(path, sys.argv[3] == "fetch", json.loads(sys.argv[4]), sys.argv[2] == "packs")
    else:
        sys.exit("requires an isolated directory")
