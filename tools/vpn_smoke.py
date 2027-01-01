#!/usr/bin/env python3
"""Run the real VPN policy matrix in an already prepared, signed, hidden test app."""

import argparse
import ctypes as C
import fcntl
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from contextlib import closing
from http.client import HTTPConnection
from pathlib import Path
from urllib.parse import urlsplit

try:
    from . import engine, macos_run
except ImportError:
    import engine
    import macos_run

PROTOCOL = "aven-local-headless-vpn-v1"
FIXTURE = "aven-vpn-fixture-v1"
OUTPUT = engine.LOCAL / "vpn-test"


def server_request(config, path):
    """Talk only to the Go fixture's local control listener."""
    origin = urlsplit(config["public"])
    if not origin.port or origin.geturl() != f"http://127.0.0.1:{origin.port}":
        raise ValueError("Expected a loopback VPN fixture origin")
    with closing(HTTPConnection("127.0.0.1", origin.port, timeout=3)) as connection:
        connection.request("GET", path)
        with connection.getresponse() as response:
            if path == "/counts" and response.status == 200:
                return json.load(response)
            if path in ("/routing/full", "/routing/split") and response.status == 204:
                return None
            raise RuntimeError(f"Unexpected VPN fixture status {response.status}")


def preflight(app):
    library = app / "Contents/Frameworks/AvenUI.dylib"
    if PROTOCOL.encode() not in library.read_bytes():
        raise ValueError("This app lacks the hidden VPN suite; no browser was launched.")
    result = subprocess.run(
        [str(app / "Contents/Helpers/aven-vpn"), "--fixture-version"],
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )
    if result.returncode or result.stdout.strip() != FIXTURE:
        raise ValueError("Use a signed VPN fixture app, never the normal browser; no browser was launched.")
    if macos_run.processes(app, children=True):
        raise ValueError("The supplied app is already running; leave it untouched and use an isolated fixture app.")


def window_observer():
    """Read window metadata only; never focus or operate another application."""
    cf = C.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    cg = C.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    C.CDLL("/System/Library/Frameworks/AppKit.framework/AppKit")
    objc = C.CDLL("/usr/lib/libobjc.A.dylib")
    objc.objc_getClass.argtypes = [C.c_char_p]
    objc.objc_getClass.restype = C.c_void_p
    objc.sel_registerName.argtypes = [C.c_char_p]
    objc.sel_registerName.restype = C.c_void_p
    pointer = C.CFUNCTYPE(C.c_void_p, C.c_void_p, C.c_void_p)(("objc_msgSend", objc))
    integer = C.CFUNCTYPE(C.c_int, C.c_void_p, C.c_void_p)(("objc_msgSend", objc))
    workspace = pointer(objc.objc_getClass(b"NSWorkspace"), objc.sel_registerName(b"sharedWorkspace"))
    for name, args, result in [
        ("CFStringCreateWithCString", [C.c_void_p, C.c_char_p, C.c_uint32], C.c_void_p),
        ("CFArrayGetCount", [C.c_void_p], C.c_long),
        ("CFArrayGetValueAtIndex", [C.c_void_p, C.c_long], C.c_void_p),
        ("CFDictionaryGetValue", [C.c_void_p, C.c_void_p], C.c_void_p),
        ("CFNumberGetValue", [C.c_void_p, C.c_int, C.c_void_p], C.c_bool),
        ("CFRelease", [C.c_void_p], None),
    ]:
        function = getattr(cf, name)
        function.argtypes, function.restype = args, result
    cg.CGWindowListCopyWindowInfo.argtypes = [C.c_uint32, C.c_uint32]
    cg.CGWindowListCopyWindowInfo.restype = C.c_void_p
    key = cf.CFStringCreateWithCString(None, b"kCGWindowOwnerPID", 0x08000100)

    def observe(pid):
        front = pointer(workspace, objc.sel_registerName(b"frontmostApplication"))
        activated = bool(front and integer(front, objc.sel_registerName(b"processIdentifier")) == pid)
        windows = cg.CGWindowListCopyWindowInfo(1 | 16, 0)
        if not windows:
            raise RuntimeError("Window metadata is unavailable; refusing an unobserved host run.")
        try:
            for index in range(cf.CFArrayGetCount(windows)):
                row = cf.CFArrayGetValueAtIndex(windows, index)
                number = cf.CFDictionaryGetValue(row, key)
                value = C.c_int()
                if number and cf.CFNumberGetValue(number, 3, C.byref(value)) and value.value == pid:
                    return True, activated
            return False, activated
        finally:
            cf.CFRelease(windows)

    return observe


def retire(process):
    # The runner creates this group; never signal by application name or user profile.
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    process.wait(timeout=20)


def check_report(report, version):
    expected = {"vpn-off-public-only", "vpn-private-https-page"}
    for policy in ("block", "allowDirect"):
        expected.update(
            {
                f"vpn-connected-{policy}-both-origins",
                f"vpn-connected-auxiliary-pages-{policy}",
                f"vpn-retired-inflight-{policy}",
                f"vpn-disconnected-{policy}",
                f"vpn-disabled-{policy}-public-only",
            }
        )
    if (
        report.get("passed") is not True
        or report.get("headless") is not True
        or report.get("vpnProtocol") != PROTOCOL
        or report.get("chromiumVersion") != version
        or not expected <= set(report.get("checks", []))
    ):
        raise RuntimeError("VPN matrix failed or is incomplete: " + str(report.get("error", "invalid report")))


def check_routing_counts(before, after, routing):
    expected = {"public:/probe": 12, "private:/probe": 6, "direct-public:/probe": 8 if routing == "full" else 12}
    if mode := os.environ.get("AVEN_SMOKE_LORICA_VPN"):
        expected.update(
            {"private:/alias-body": 2, "private:/alias-redirect": 2, "private:/alias-final": 0 if mode == "both" else 2}
        )
    if any(after.get(key, 0) - before.get(key, 0) != count for key, count in expected.items()):
        raise RuntimeError(f"VPN {routing} matrix used an unexpected origin or route")


def run(app, version, server_binary):
    if sys.platform != "darwin":
        raise ValueError("The browser VPN suite currently requires macOS.")
    if os.environ.get("AVEN_SMOKE_VM"):
        raise ValueError("Run this prepared fixture inside the selected hidden guest; no host browser was launched.")
    app, server_binary = app.resolve(strict=True), server_binary.resolve(strict=True)
    preflight(app)
    observe = window_observer()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    with (OUTPUT / "run.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        (OUTPUT / "result.json").unlink(missing_ok=True)
        (OUTPUT / "routing-results.json").unlink(missing_ok=True)
        temporary = Path(tempfile.mkdtemp(prefix="aven-vpn-test-"))
        server = None
        try:
            with (OUTPUT / "server.log").open("w") as server_log:
                server = subprocess.Popen(
                    [str(server_binary), str(temporary / "server")],
                    stdout=server_log,
                    stderr=server_log,
                    start_new_session=True,
                )
                try:
                    metadata = temporary / "server/server.json"
                    deadline = time.monotonic() + 10
                    while not metadata.exists() and server.poll() is None and time.monotonic() < deadline:
                        time.sleep(0.02)
                    config = json.loads(metadata.read_text())
                    if (app / "Contents/Resources/VPNFixture/ca.pem").read_bytes() != (
                        temporary / "server/ca.pem"
                    ).read_bytes():
                        raise ValueError("The test app and server certificates differ; rebuild the fixture app.")
                    results = {}
                    for routing in ("full", "split"):
                        server_request(config, "/routing/" + routing)
                        before = server_request(config, "/counts")
                        profile = temporary / routing
                        profile.mkdir()
                        results[routing] = run_browser(app, version, profile, config, observe)
                        check_routing_counts(before, results[routing]["counts"], routing)
                        engine.atomic_json(OUTPUT / "routing-results.json", results)
                finally:
                    retire(server)
        finally:
            if (server is None or server.poll() is not None) and not macos_run.processes(app, children=True):
                shutil.rmtree(temporary)
    print(f"VPN HTTP/HTTPS policy matrix passed headlessly. Receipt: {OUTPUT / 'result.json'}")


def run_browser(app, version, temporary, config, observe):
    result = temporary / "result.json"
    args = [
        str(app / "Contents/MacOS/Aven"),
        "--no-first-run",
        "--no-default-browser-check",
        "--no-startup-window",
        "--disable-sync",
        "--disable-background-networking",
        "--use-mock-keychain",
        "--mute-audio",
        f"--user-data-dir={temporary / 'profiles'}",
        f"--aven-smoke-result={result}",
        "--aven-smoke-url=" + config["public"],
        "--aven-smoke-bad-tls-url=" + config["publicTLS"],
        "--aven-smoke-vpn-gateway=" + config["gateway"],
        "--ignore-certificate-errors-spki-list=" + config["spki"],
        "--host-resolver-rules=MAP public.aven.test 127.0.0.1, MAP private.aven.test ~NOTFOUND",
        "--aven-smoke-vpn-only",
        "--aven-smoke-headless",
        "about:blank",
    ]
    if os.environ.get("AVEN_SMOKE_LORICA_VPN") == "both":
        enabled = '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><true/></plist>'
        args.extend(["-AvenDNSAliases", enabled, "-AvenReduceWebGL", enabled])
    with (OUTPUT / "browser.log").open("w") as log:
        process = subprocess.Popen(
            args,
            env=dict(
                os.environ,
                AVEN_WORKSPACE_PATH=str(temporary / "workspace.json"),
                HOME=str(temporary),
                CFFIXED_USER_HOME=str(temporary),
            ),
            stdout=log,
            stderr=log,
            start_new_session=True,
        )
        observation = {"visible": False, "activated": False, "samples": 0}
        try:
            deadline = time.monotonic() + 600
            while process.poll() is None and time.monotonic() < deadline:
                visible, activated = observe(process.pid)
                observation["visible"] |= visible
                observation["activated"] |= activated
                observation["samples"] += 1
                if visible or activated:
                    raise RuntimeError("Hidden VPN test unexpectedly became visible or active.")
                time.sleep(0.02)
            if process.poll() is None:
                raise RuntimeError("VPN browser test timed out.")
            report = json.loads(result.read_text()) if result.exists() else {"error": "No result"}
            counts = server_request(config, "/counts")
            receipt = {"report": report, "observation": observation, "counts": counts, "exit": process.returncode}
            engine.atomic_json(OUTPUT / "result.json", receipt)
            check_report(report, version)
            if process.returncode != 0:
                raise RuntimeError(f"VPN browser exited {process.returncode}")
        finally:
            retire(process)
            deadline = time.monotonic() + 20
            while macos_run.processes(app, children=True) and time.monotonic() < deadline:
                time.sleep(0.1)
            if macos_run.processes(app, children=True):
                raise RuntimeError("Owned fixture processes have not retired; inspect before another run.")
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("version")
    parser.add_argument("--server", type=Path, default=OUTPUT / "vpn-test-server")
    options = parser.parse_args()
    run(options.app, options.version, options.server)
