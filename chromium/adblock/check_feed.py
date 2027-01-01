"""Opt-in release library smoke. Run with an absolute path to the built library."""

import ctypes
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PACKS = [
    (1, "germany", b"adnx.de"),
    (8, "italy", b"ad-hub.it"),
    (2, "cookie", b"acconsento.click"),
    (16, "china", b"l83ag8vxw.com"),
    (32, "dutch", b"crnsgngrpj.nl"),
    (64, "portuguese", b"adsmaster.dev"),
    (128, "spanish", b"adzonestatic.com"),
]
ALL_PACKS = sum(bit for bit, _, _ in PACKS)


class SitePolicy(ctypes.Structure):
    _fields_ = [(field, ctypes.c_bool) for field in ("ads", "trackers", "player_ads")]


def check(library, enabled, expected, packs):
    engine = ctypes.CDLL(str(library))
    engine.aven_adblock_initialize.restype = None
    engine.lorica_automatic_updates.argtypes = [ctypes.c_bool]
    engine.lorica_automatic_updates.restype = None
    engine.lorica_revision.restype = ctypes.c_uint64
    engine.lorica_matches.argtypes = [ctypes.c_char_p] * 4 + [ctypes.c_bool] * 2
    engine.lorica_matches.restype = ctypes.c_uint8

    engine.lorica_select_packs.argtypes = [ctypes.c_uint8, ctypes.c_bool, ctypes.c_void_p]
    engine.lorica_select_packs.restype = None
    engine.lorica_pack_revision.argtypes = [ctypes.c_uint8]
    engine.lorica_pack_revision.restype = ctypes.c_uint64
    engine.lorica_site_policy.argtypes = [ctypes.c_bool, ctypes.c_bool, ctypes.c_uint8, ctypes.c_bool]
    engine.lorica_site_policy.restype = SitePolicy
    engine.aven_adblock_initialize()
    if packs:
        engine.lorica_select_packs(ALL_PACKS, True, None)
    engine.lorica_automatic_updates(enabled)
    deadline = time.monotonic() + (300 if enabled else 15)
    while not (revision := engine.lorica_revision()):
        if time.monotonic() >= deadline:
            raise RuntimeError("no signed revision installed")
        time.sleep(0.1)
    versions = {"base": revision}
    if packs:
        for bit, channel, _ in PACKS:
            while not (active := engine.lorica_pack_revision(bit)):
                if time.monotonic() >= deadline:
                    raise RuntimeError(f"missing signed {channel} pack")
                time.sleep(0.1)
            versions[channel] = active
        cases = [(ALL_PACKS, True, ALL_PACKS), (ALL_PACKS, False, 2), (0, True, 0)]
        cases.extend((bit, True, bit) for bit, _, _ in PACKS)
        for selection, base_ads, blocked in cases:
            engine.lorica_select_packs(selection, base_ads, None)
            policy = engine.lorica_site_policy(base_ads, False, 0, False)
            exempt = engine.lorica_site_policy(base_ads, False, 1, False)
            if not policy.ads or policy.player_ads != base_ads or exempt.ads:
                raise RuntimeError("Wrong effective policy for optional lists")
            for bit, _, host in PACKS:

                def match(eligible, host=host):
                    return engine.lorica_matches(
                        b"https://" + host + b"/fixture.js", b"https://example.org/", b"script", b"GET", eligible, False
                    )

                if bool(match(policy.ads)) != bool(blocked & bit) or match(exempt.ads):
                    raise RuntimeError(f"Wrong site or pack eligibility for {host}")
    if expected and versions != expected:
        raise RuntimeError("unexpected restored revision")
    for url, category in [
        (b"https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js", 1),
        (b"https://www.google-analytics.com/analytics.js", 2),
    ]:
        mask = engine.lorica_matches(url, b"https://example.org/", b"script", b"GET", True, True)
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
