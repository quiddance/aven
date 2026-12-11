#!/usr/bin/env python3
"""Build/relaunch or reopen the qualified local macOS Aven snapshot."""

import argparse
import fcntl
import json
import math
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

import engine
import vpn

ROOT = engine.ROOT
LOCAL = engine.LOCAL
STATE = LOCAL / "macos-arm64-build.json"
ROLLBACK = LOCAL / "macos-build-rollback.json"
PENDING = LOCAL / "macos-build-pending.json"
RUN = LOCAL / "macos-run"
# Keep the existing bounded runtime slots; a new naming scheme would need another full copy.
SLOTS = [LOCAL / name for name in ("macos-arm64-vpn", "macos-arm64-vpn-next", "macos-arm64-vpn-ui")]


def require_python():
    if sys.version_info >= (3, 11):
        return
    for directory in (Path("/opt/homebrew/bin"), Path("/usr/local/bin")):
        candidates = [directory / "python3", *sorted(directory.glob("python3.[0-9]*"), reverse=True)]
        for path in candidates:
            if not re.fullmatch(r"python3(?:\.[0-9]+)?", path.name):
                continue
            if path.is_file() and path.resolve() != Path(sys.executable).resolve():
                result = subprocess.run(
                    [str(path), "-c", "import sys; sys.exit(sys.version_info < (3, 11))"], check=False
                )
                if result.returncode == 0:
                    os.execv(path, [str(path), str(Path(__file__).resolve()), *sys.argv[1:]])
    raise ValueError("Use Python 3.11 or newer; installed Homebrew Python is selected automatically.")


def read_snapshot():
    path = STATE if STATE.is_file() else LOCAL / "accepted.json"
    if not path.is_file():
        raise ValueError("No built Mac runtime. Run tools/engine.py verify and accept first.")
    value = json.loads(path.read_text())
    value.setdefault("launch_profile", str(LOCAL / "aven-data"))
    value.setdefault("launch_workspace", str(LOCAL / "aven-workspace.json"))
    value.setdefault("launch_arguments", [])
    # Retire the former development opt-in without invalidating older build receipts.
    value["launch_arguments"] = [arg for arg in value["launch_arguments"] if arg != "--aven-enable-widevine"]
    validate(value)
    return value


def validate(value):
    app = Path(value["app"])
    if not app.is_absolute() or app.resolve() != app or not app.is_relative_to(LOCAL.resolve()):
        raise ValueError("The Mac build must be an unaliased recorded snapshot inside .local.")
    if engine.artifacts(app) != value["artifacts"]:
        raise ValueError("Mac runtime changed since its build receipt; preserve it for review.")
    for key in ("launch_profile", "launch_workspace"):
        path = Path(value[key])
        if (
            not path.is_absolute()
            or path.resolve().is_relative_to(app.parent)
            or any(path.resolve().is_relative_to(slot / "out") for slot in SLOTS)
        ):
            raise ValueError("Profile and workspace must be absolute paths outside the generated runtime.")
    if value["launch_arguments"]:
        raise ValueError("Unrecognized saved launch argument.")


def product_sources():
    paths = [ROOT / "Package.swift"]
    for name in (
        "core/Sources/AvenCore",
        "platforms/macos/Sources",
        "platforms/macos/chromium",
        "assets/icons",
        "network/vpn",
    ):
        paths.extend(path for path in (ROOT / name).rglob("*") if path.is_file() and "__pycache__" not in path.parts)
    return {str(path.relative_to(ROOT)): engine.digest(path) for path in sorted(paths)}


def inventory(directory):
    result = {}
    for path in sorted(directory.rglob("*")):
        result[str(path.relative_to(directory))] = (
            "link:" + os.readlink(path) if path.is_symlink() else "directory" if path.is_dir() else engine.digest(path)
        )
    return result


def processes(app, children=False):
    prefix = Path(app).parent if children else Path(app) / "Contents/MacOS/Aven"
    pattern = "^" + re.escape(str(prefix)) + ("/" if children else "( |$)")
    result = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True, check=False)
    if result.returncode not in (0, 1):
        raise subprocess.CalledProcessError(result.returncode, result.args, stderr=result.stderr)
    return [int(pid) for pid in result.stdout.split()]


def application_control(action, pid, app):
    source = ROOT / "tools/macos_application.swift"
    binary, receipt = RUN / "application-control", RUN / "application-control.json"
    previous = json.loads(receipt.read_text()) if receipt.is_file() else {}
    if binary.exists() and (
        binary.is_symlink() or binary.stat().st_nlink != 1 or engine.digest(binary) != previous.get("binary")
    ):
        raise ValueError("Application-control cache changed; preserve it for review.")
    if not binary.exists() or previous.get("source") != engine.digest(source):
        engine.require_stopped("^" + re.escape(str(binary)) + "( |$)", "Application control is still running.")
        engine.run("xcrun", "swiftc", source, "-o", binary)
        engine.atomic_json(receipt, {"source": engine.digest(source), "binary": engine.digest(binary)})
    subprocess.run([str(binary), action, str(pid), str(Path(app) / "Contents/MacOS/Aven")], check=True)


def stop(value):
    print("Asking Aven to quit normally; confirm any existing quit or unsaved-page dialog.", flush=True)
    for pid in processes(value["app"]):
        application_control("quit", pid, value["app"])
    deadline = time.monotonic() + 120
    while processes(value["app"], children=True):
        if time.monotonic() >= deadline:
            raise ValueError("Aven did not finish quitting. No force quit or runtime replacement was performed.")
        time.sleep(0.2)


def application_registration():
    script = """
ObjC.import('AppKit');
var workspace = $.NSWorkspace.sharedWorkspace;
var urls = workspace.URLsForApplicationsWithBundleIdentifier('dev.aven.browser');
var apps = [];
for (var i = 0; i < Number(urls.count); i++) apps.push(ObjC.unwrap(urls.objectAtIndex(i).path));
var defaults = {};
['http', 'https'].forEach(function(scheme) {
    var url = workspace.URLForApplicationToOpenURL($.NSURL.URLWithString(scheme + '://example.invalid'));
    defaults[scheme] = url ? {
        app: ObjC.unwrap(url.path), bundle: ObjC.unwrap($.NSBundle.bundleWithURL(url).bundleIdentifier)
    } : null;
});
JSON.stringify({apps: apps, defaults: defaults});
"""
    return json.loads(subprocess.check_output(["osascript", "-l", "JavaScript", "-e", script], text=True))


def register_application(value):
    validate(value)
    app = Path(value["app"])
    if len(processes(app)) != 1:
        raise ValueError("Register only the exact running personal build.")
    before = application_registration()
    registrar = (
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    )
    # Equal-version test bundles otherwise outrank the running build for external URLs.
    retired = []
    for name in before["apps"]:
        path = Path(name).resolve()
        if path != app and path.name == "Aven.app" and path.is_relative_to(LOCAL.resolve()):
            if not processes(path, children=True):
                subprocess.run([registrar, "-u", str(path)], check=True)
                retired.append(str(path))
    subprocess.run([registrar, "-f", str(app)], check=True)
    after = application_registration()
    for scheme, previous in before["defaults"].items():
        current = after["defaults"][scheme]
        if (previous or {}).get("bundle") == "dev.aven.browser":
            if not current or current["bundle"] != "dev.aven.browser" or Path(current["app"]).resolve() != app:
                raise ValueError(f"macOS still routes {scheme} links to another Aven copy.")
        elif current != previous:
            raise ValueError(f"The existing {scheme} default browser changed unexpectedly.")
    engine.atomic_json(
        LOCAL / "browser-registration.json",
        {"app": str(app), "before": before, "after": after, "unregistered_inactive_copies": retired},
    )


def stage(base):
    # shortcut: incremental builds reuse the qualified native/SDK cohort; requalify those before changing them.
    lock = base["lock"]
    if engine.native_inputs(lock) != base["native_inputs"]:
        raise ValueError("Native Chromium/toolchain inputs changed; qualify the native baseline before macos-build.")
    sdk = engine.custos_inputs()
    if sdk != base.get("custos_inputs", base.get("security_core_inputs", base.get("task_sources", {}).get("sdk"))):
        raise ValueError("Custos sources changed; qualify that SDK cohort before macos-build.")
    before, sources = engine.inputs(lock), product_sources()
    candidate = None
    if PENDING.is_file():
        pending = json.loads(PENDING.read_text())
        validate(pending)
        if pending.get("previous_app") != base["app"] or inventory(Path(pending["app"]).parent) != pending.get(
            "runtime_entries"
        ):
            raise ValueError("Pending build baseline/inventory changed; preserve it for review.")
        candidate = Path(pending["app"]).parent.parent
    if candidate is None:
        for slot in SLOTS:
            if slot.is_symlink():
                continue
            if not slot.exists():
                candidate = slot
                break
            marker = slot / "slot.json"
            if (
                marker.is_file()
                and json.loads(marker.read_text()) == {"owner": "macos-aven-crypto", "status": "retired"}
                and not (slot / "out").exists()
            ):
                candidate = slot
                break
    protected = {Path(base["app"]).parent.parent}
    if ROLLBACK.is_file():
        protected.add(Path(json.loads(ROLLBACK.read_text())["app"]).parent.parent)
    if candidate not in SLOTS or candidate.is_symlink() or candidate in protected:
        raise ValueError("No empty staging slot. Preserve current, rollback and any failed reproduction for review.")
    engine.require_stopped("^" + re.escape(str(candidate / "out")) + "/", "Staging browser is active.")
    engine.build_custos()
    for product in ("AvenUI", "CustosGuardian"):
        engine.run(
            "swift",
            "build",
            "--configuration",
            "release",
            "--scratch-path",
            LOCAL / "swift-macos",
            "--product",
            product,
        )
    binary = Path(
        engine.run(
            "swift",
            "build",
            "--configuration",
            "release",
            "--scratch-path",
            LOCAL / "swift-macos",
            "--show-bin-path",
            capture=True,
        ).strip()
    )
    vpn_binary = vpn.build()
    if engine.inputs(lock) != before or product_sources() != sources:
        raise ValueError("Sources changed during compilation; the running browser was left intact.")
    candidate.mkdir(exist_ok=True)
    engine.atomic_json(candidate / "slot.json", {"owner": "macos-aven-crypto", "status": "staging"})
    if not (candidate / "out").exists():
        engine.run("cp", "-cR", Path(base["app"]).parent, candidate / "out")
    app = candidate / "out/Aven.app"
    ui, guardian = app / "Contents/Frameworks/AvenUI.dylib", app / "Contents/Helpers/CustosGuardian"
    old_sources = {
        key: value for key, value in base.get("task_sources", {}).get("browser", {}).items() if key != "tools/engine.py"
    }
    reuse_trace = (
        bool(base.get("diagnostic_receipt")) and base.get("swift_configuration") == "release" and old_sources == sources
    )
    if reuse_trace:
        engine.stage_file(Path(base["app"]) / "Contents/Frameworks/AvenUI.dylib", ui)
        engine.stage_file(Path(base["app"]) / "Contents/Helpers/CustosGuardian", guardian)
    else:
        engine.stage_file(binary / "libAvenUI.dylib", ui)
        engine.stage_profile_storage_helper(binary, app)
    engine.stage_swift_resources(binary, app)
    vpn_helper = vpn.stage(app, binary=vpn_binary)
    development = bool(plistlib.loads((app / "Contents/Info.plist").read_bytes()).get("AvenDevelopmentBuild"))
    branding_changed = engine.stage_browser_branding(app, development=development)
    for name in (
        "Contents/MacOS/Aven",
        "Contents/Frameworks/AvenUI.dylib",
        "Contents/Helpers/CustosGuardian",
        "Contents/Helpers/aven-vpn",
    ):
        previous = Path(base["app"]) / name
        if previous.exists() and (app / name).stat().st_ino == previous.stat().st_ino:
            raise ValueError("Mutable runtime output aliases the current build.")
    identity = engine.signing_identity()
    vpn_targets = [*sorted((app / "Contents/Frameworks/VPN").glob("*.dylib")), vpn_helper]
    targets = [ui, guardian, *vpn_targets, app]
    if branding_changed:
        targets = [
            target
            for target in engine.signing_targets(app)
            if target in (ui, guardian) or target.suffix in (".app", ".framework")
        ]
        targets = [*vpn_targets, *targets]
    engine.sign_code(targets, identity)
    engine.verify_signatures(app, identity)
    if engine.designated_requirement(app) != engine.designated_requirement(Path(base["app"])):
        raise ValueError("Signing identity changed; current Aven was left intact.")
    validate(base)
    if engine.inputs(lock) != before:
        raise ValueError("Sources changed during staging; current Aven was left intact.")
    value = dict(
        base,
        builder="macos-run",
        swift_configuration="release",
        app=str(app),
        artifacts=engine.artifacts(app),
        inputs=before,
        previous_app=base["app"],
        custos_inputs=sdk,
        task_sources={"browser": sources, "sdk": sdk},
        pid=None,
        launch_pid=None,
        status="built",
        full_verification=False,
        runtime_entries=inventory(app.parent),
    )
    if reuse_trace:
        value["diagnostic_origin"] = base["diagnostic_receipt"]
        value["diagnostic_receipt"] = str(candidate / "macos-build.json")
    else:
        value.pop("diagnostic_receipt", None)
    engine.atomic_json(candidate / "macos-build.json", value)
    engine.atomic_json(PENDING, value)
    engine.atomic_json(candidate / "slot.json", {"owner": "macos-aven-crypto", "status": "built"})
    return value


def valid_timing(value):
    return (
        isinstance(value, dict)
        and set(value) == {"name", "start", "end", "ms", "pid"}
        and isinstance(value["name"], str)
        and re.fullmatch(r"[A-Za-z0-9_.:-]{1,100}", value["name"]) is not None
        and all(type(value[key]) in (int, float) and math.isfinite(value[key]) for key in ("start", "end", "ms", "pid"))
    )


def renderer_rejection(line):
    match = re.fullmatch(
        rb"\[(\d{1,10}):\d+:[^\]\r\n]*\] Message (\d{1,10}) rejected by interface ([A-Za-z_][A-Za-z0-9_.]{0,60})\s*",
        line,
    )
    if match is None:
        return None
    now = time.monotonic() * 1000
    return {
        "name": f"renderer.ipc.reject.{match[3].decode('ascii')}.{int(match[2])}",
        "start": now,
        "end": now,
        "ms": 0,
        "pid": int(match[1]),
    }


def monitor(value):
    if RUN.is_symlink():
        raise ValueError("Refuse an aliased launch-control directory.")
    environment = os.environ.copy()
    environment["AVEN_WORKSPACE_PATH"] = value["launch_workspace"]
    flags = [
        "--no-first-run",
        "--no-default-browser-check",
        "--no-startup-window",
        "--user-data-dir=" + value["launch_profile"],
    ]
    process = subprocess.Popen(
        [str(Path(value["app"]) / "Contents/MacOS/Aven"), *flags, "about:blank"],
        env=environment,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    print(process.pid, flush=True)
    fd = os.open(RUN / "performance.jsonl", os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w") as output:
        written = os.fstat(output.fileno()).st_size
        for line in iter(lambda: process.stdout.readline(128 * 1024), b""):
            try:
                record = json.loads(line[10:]) if line.startswith(b"AVEN_PERF ") else renderer_rejection(line)
                if not valid_timing(record):
                    continue
                encoded = json.dumps(record) + "\n"
                if written + len(encoded) <= 8 * 1024 * 1024:
                    output.write(encoded)
                    output.flush()
                    written += len(encoded)
            except (ValueError, TypeError):
                continue
    return process.wait()


def launch(value):
    active = processes(value["app"])
    if len(active) > 1:
        raise ValueError("Several Aven instances use this build; close the extras before continuing.")
    if active:
        pid = active[0]
    else:
        if processes(value["app"], children=True) or any(
            processes(slot / "out/Aven.app", children=True)
            for slot in SLOTS
            if slot / "out/Aven.app" != Path(value["app"])
        ):
            raise ValueError("Another Aven build or its profile helpers are still running; finish closing it first.")
        child = subprocess.Popen(
            [sys.executable, str(Path(__file__).resolve()), "--monitor"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=None,
            text=True,
            start_new_session=True,
        )
        child.stdin.write(json.dumps(value) + "\n")
        child.stdin.close()
        line = child.stdout.readline().strip()
        child.stdout.close()
        if not line.isdecimal():
            raise ValueError("Aven could not be launched; the previous build remains available.")
        pid = int(line)
    application_control("activate", pid, value["app"])
    register_application(value)
    print(f"Aven running (PID {pid}); profile preserved.", flush=True)
    return pid


def retire(value):
    app = Path(value["app"])
    if app.parent.parent not in SLOTS:
        return  # Accepted engine snapshots are authoritative inputs, never preview garbage.
    marker = json.loads((app.parent.parent / "slot.json").read_text())
    if marker.get("owner") != "macos-aven-crypto":
        raise ValueError("Rollback ownership changed; preserve it for review.")
    validate(value)
    if processes(app, children=True) or inventory(app.parent) != value.get("runtime_entries"):
        raise ValueError("Rollback is active or its inventory changed; preserve it for review.")
    shutil.rmtree(app.parent)
    engine.atomic_json(app.parent.parent / "slot.json", {"owner": "macos-aven-crypto", "status": "retired"})


def main():
    require_python()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", action="store_true", help="Build first, then quit and replace the current preview")
    parser.add_argument("--monitor", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.monitor:
        value = json.loads(sys.stdin.readline())
        validate(value)
        return monitor(value)
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise ValueError("These targets require Apple Silicon macOS and Xcode.")
    LOCAL.mkdir(exist_ok=True)
    if RUN.is_symlink():
        raise ValueError("Refuse an aliased launch-control directory.")
    RUN.mkdir(mode=0o700, exist_ok=True)
    with (LOCAL / "engine-operation.lock").open("a") as guard:
        fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
        base = read_snapshot()
        if not args.build:
            launch(base)
            return 0
        candidate = stage(base)
        previous = json.loads(ROLLBACK.read_text()) if ROLLBACK.is_file() else None
        if previous and Path(previous["app"]).parent.parent in SLOTS:
            validate(previous)
            if inventory(Path(previous["app"]).parent) != previous.get("runtime_entries"):
                raise ValueError("Older rollback inventory changed; current browser was left intact.")
        stop(base)
        try:
            pid = launch(candidate)
        except BaseException:
            stop(candidate)
            launch(base)
            raise
        base["runtime_entries"] = inventory(Path(base["app"]).parent)
        base.update(status="retained-working-rollback", pid=None, launch_pid=None)
        engine.atomic_json(ROLLBACK, base)
        if Path(base["app"]).parent.parent in SLOTS:
            engine.atomic_json(
                Path(base["app"]).parent.parent / "slot.json",
                {"owner": "macos-aven-crypto", "status": "retained-working-rollback"},
            )
        candidate.update(
            status="running-for-user-testing",
            pid=pid,
            launch_pid=pid,
            verification_scope="Incremental development build/signing and native application startup; full qualification remains separate.",
        )
        engine.atomic_json(STATE, candidate)
        PENDING.unlink()
        if previous and previous["app"] not in (base["app"], candidate["app"]):
            retire(previous)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
