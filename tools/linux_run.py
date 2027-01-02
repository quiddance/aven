#!/usr/bin/env python3
"""Run the latest Aven preview, optionally building a replacement first."""

import argparse
import fcntl
import hashlib
import json
import os
import platform
import select
import shlex
import shutil
import signal
import subprocess
import sys
import time
from contextlib import nullcontext
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVICE = "aven-linux-preview.service"
MARKER = ".aven-preview-runtime.json"
VM = "d39d409f-1816-4fdb-ac55-8ba86e467df8"


def run(*args, **kwargs):
    print("+", " ".join(str(arg) for arg in args), flush=True)
    return subprocess.run(args, check=True, **kwargs)


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def inventory(directory):
    entries = []
    for path in directory.rglob("*"):
        # Chromium creates this empty directory at startup; populated directories remain protected.
        if path == directory / "extensions" and path.is_dir() and not path.is_symlink() and not any(path.iterdir()):
            continue
        if path.name != MARKER:
            entries.append(str(path.relative_to(directory)))
    return sorted(entries)


def copy_sources(source, destination):
    """Keep incremental caches; copy only source trees explicitly selected here."""
    if source.is_symlink() or destination.is_symlink():
        raise ValueError(f"Refuse a source/destination symlink: {source}, {destination}")
    if source.is_dir():
        destination.mkdir(parents=True, exist_ok=True)
        for path in source.iterdir():
            if path.name != "__pycache__":
                copy_sources(path, destination / path.name)
        for path in destination.iterdir():
            if path.name != "__pycache__" and not (source / path.name).exists():
                if path.is_dir() and not path.is_symlink():
                    shutil.rmtree(path)
                else:
                    path.unlink()
    elif not destination.is_file() or source.read_bytes() != destination.read_bytes():
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
        shutil.copymode(source, destination)


def build_on_host():
    """Run the locally qualified Mac builder; never fall back to a guest build."""
    work = ROOT / ".local/linux-cross"
    qualification = work / "preview-qualification.json"
    if not qualification.is_file():
        raise RuntimeError("Linux macOS-host build is not yet qualified; use make linux-run for the existing preview")
    config = json.loads(qualification.read_text())
    builder = work / "preview-build.py"

    def verify_builder():
        if json.loads(qualification.read_text()) != config:
            raise ValueError("Linux host qualification changed during build")
        if (
            config.get("qualified") is not True
            or builder.is_symlink()
            or digest(builder) != config.get("builderSHA256")
        ):
            raise ValueError("Linux host builder changed; requalify it before preview replacement")
        for name, expected in config["baseline"].items():
            path = ROOT / name
            if not path.resolve().is_relative_to(ROOT.resolve()) or digest(path) != expected:
                raise ValueError(f"Linux host build baseline changed: {name}")

    verify_builder()
    python = config["python"]
    if python not in config["baseline"]:
        raise ValueError("Linux host Python must be part of the qualified baseline")
    lease = nullcontext()
    if (ROOT / ".git").exists():
        import chromium_host

        lease = chromium_host.cross(
            chromium_host.preview_source(ROOT, config), "linux", "arm64", qualified=config["chromium"]
        )
    with lease:
        run(ROOT / python, builder, cwd=ROOT)
        verify_builder()
    artifact = work / "runtime-staging"
    verify_host_artifact(artifact)
    return artifact


def verify_host_artifact(directory):
    if directory.is_symlink() or (directory / MARKER).is_symlink():
        raise ValueError("Host staging and its receipt must not be symbolic links")
    receipt = json.loads((directory / MARKER).read_text())
    files = set()
    for path in directory.rglob("*"):
        if path.is_symlink():
            raise ValueError("Host staging must contain independent files, not symbolic links")
        if path.is_file() and path != directory / MARKER:
            files.add(str(path.relative_to(directory)))
    if files != set(receipt["files"]):
        raise ValueError("Every host runtime file must have a verified hash")
    verify_owned(directory)
    receipt = verify_runtime(directory)
    if (
        receipt.get("buildHost") != "Darwin"
        or receipt.get("architecture") != "arm64"
        or receipt.get("coreConfiguration") != "release"
    ):
        raise ValueError("Expected a macOS-built ARM64 Linux package with release Core")
    required = {"chrome", "libAvenCoreDesktopBridge.so", "custos-owner", "gocryptfs", "libui_ozone.so"}
    if not required.issubset(receipt["files"]):
        raise ValueError("Host package is missing required runtime hashes")
    for name in required:
        with (directory / name).open("rb") as stream:
            header = stream.read(20)
        if header[:6] != b"\x7fELF\x02\x01" or int.from_bytes(header[18:20], "little") != 183:
            raise ValueError(f"Host package has the wrong Linux architecture: {name}")
    for name in ("chrome", "custos-owner", "gocryptfs"):
        if not (directory / name).stat().st_mode & 0o111:
            raise ValueError(f"Host package cannot execute: {name}")
    sys.path.insert(0, str(ROOT / "tools"))
    from package_update import check_linux_vault

    check_linux_vault(directory, "arm64")
    return receipt


def record_host_install(artifact):
    """Allow retirement of the host copy only after the guest transaction succeeds."""
    verify_host_artifact(artifact)
    receipt = artifact.parent / "installed-host.json"
    pending = receipt.with_suffix(".pending")
    pending.write_text(json.dumps({"markerSHA256": digest(artifact / MARKER)}, indent=2) + "\n")
    pending.replace(receipt)


def stage_host_build(stage, source):
    expected = ROOT / ".local/linux-cross/runtime-staging"
    if source != expected or source.is_symlink():
        raise ValueError("Only the configured host staging package may be installed")
    receipt = verify_host_artifact(source)
    candidate = stage / "runtime-staging"
    if candidate.exists() or candidate.is_symlink():
        raise RuntimeError("Preserve and review the existing staging build before replacement")
    size = sum((source / name).stat().st_size for name in receipt["files"])
    if shutil.disk_usage(stage).free < size + 512 * 1024 * 1024:
        raise RuntimeError("Not enough guest disk space for staging and 512 MiB of preview headroom")
    copy_sources(source, candidate)
    if verify_host_artifact(candidate) != receipt or verify_host_artifact(source) != receipt:
        raise ValueError("Host package changed during transfer; existing preview preserved")
    return receipt["files"]


def browser_process(arguments):
    # Chromium may rewrite /proc/cmdline as a single space-separated title.
    arguments = [arg for arg in arguments if arg]
    if len(arguments) == 1:
        try:
            arguments = shlex.split(arguments[0])
        except ValueError:
            return False
    return "--aven-desktop" in arguments and not any(arg.startswith("--type=") for arg in arguments)


def stop_browsers():
    run("systemctl", "--user", "stop", SERVICE, timeout=120)
    handles = []
    try:
        for proc in Path("/proc").iterdir():
            if not proc.name.isdigit():
                continue
            try:
                if proc.stat().st_uid != os.getuid():
                    continue
                arguments = (proc / "cmdline").read_bytes().decode().split("\0")
                if not browser_process(arguments):
                    continue
                handle = os.pidfd_open(int(proc.name))
                # Recheck after pinning the PID; do not signal a reused process.
                if (proc / "cmdline").read_bytes().decode().split("\0") != arguments:
                    os.close(handle)
                    continue
                signal.pidfd_send_signal(handle, signal.SIGTERM)
                handles.append(handle)
            except (ProcessLookupError, FileNotFoundError):
                continue
        deadline = time.monotonic() + 120
        while handles and time.monotonic() < deadline:
            ready, _, _ = select.select(handles, [], [], 1)
            for handle in ready:
                os.close(handle)
                handles.remove(handle)
        if handles:
            raise RuntimeError(
                "Aven is still closing. Preserve its files and retry; no forced private-storage shutdown."
            )
    finally:
        for handle in handles:
            os.close(handle)


def verify_runtime(directory):
    if directory.is_symlink():
        raise ValueError(f"Refuse a symbolic runtime directory: {directory}")
    receipt = json.loads((directory / MARKER).read_text())
    if any(digest(directory / name) != value for name, value in receipt["files"].items()):
        raise ValueError(f"Runtime identity changed; preserve it for review: {directory}")
    return receipt


def verify_owned(directory):
    receipt = verify_runtime(directory)
    entries = receipt["entries"]
    extensions = directory / "extensions"
    if extensions.is_dir() and not extensions.is_symlink() and not any(extensions.iterdir()):
        entries = [name for name in entries if name != "extensions"]
    if inventory(directory) != entries:
        raise ValueError(f"Runtime contents changed; preserve it for review: {directory}")


def promote(stage):
    current, candidate, rollback = (stage / name for name in ("runtime", "runtime-staging", "runtime-rollback"))
    for directory in (current, candidate, rollback):
        if directory.exists():
            verify_owned(directory)
    if rollback.exists():
        shutil.rmtree(rollback)
    current.rename(rollback)
    try:
        candidate.rename(current)
    except BaseException:
        rollback.rename(current)
        raise


def install_desktop_identity():
    assets = ROOT / "platforms/linux/assets"
    data = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
    for name, relative in (
        ("aven.desktop", "applications/aven.desktop"),
        ("aven.png", "icons/hicolor/256x256/apps/aven.png"),
    ):
        destination = data / relative
        if destination.is_symlink():
            raise ValueError(f"Refuse a desktop identity symlink: {destination}")
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(assets / name, destination)


def start_browser():
    run("systemctl", "--user", "start", SERVICE)
    time.sleep(3)
    run("systemctl", "--user", "is-active", "--quiet", SERVICE)
    pid = subprocess.check_output(
        ["systemctl", "--user", "show", SERVICE, "--property=MainPID", "--value"], text=True
    ).strip()
    if int(pid) <= 0:
        raise RuntimeError("Preview service has no browser process")
    return int(pid)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--build", action="store_true", help="Build on macOS and replace the VM preview")
    actions.add_argument("--install", type=Path, help=argparse.SUPPRESS)
    options = parser.parse_args(argv)
    if platform.system() == "Darwin":
        if options.install:
            raise RuntimeError("Package installation runs in the configured Ubuntu VM")
        work = ROOT / ".local/linux-cross"
        if options.build:
            work.mkdir(parents=True, exist_ok=True)
        with (work / "preview.lock").open("a") if options.build else nullcontext() as lock:
            if lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if options.build and (ROOT / ".git").exists():
                import chromium_host

                _, pin = chromium_host.active(ROOT)
            else:
                pin = None
            artifact = build_on_host() if options.build else None
            if pin:
                chromium_host.require_pin(ROOT, pin)
            prlctl = "/Applications/Parallels Desktop.app/Contents/MacOS/prlctl"
            run(
                prlctl,
                "exec",
                VM,
                "--current-user",
                "/usr/bin/python3",
                "/media/psf/AvenSource/tools/linux_run.py",
                *(["--install", Path("/media/psf/AvenSource") / artifact.relative_to(ROOT)] if artifact else []),
            )
            if artifact:
                record_host_install(artifact)
        return
    if options.build:
        raise RuntimeError("VM builds are disabled; run make linux-build on the macOS host")
    if platform.system() != "Linux" or platform.machine() != "aarch64":
        raise RuntimeError("This command targets the configured Ubuntu ARM64 preview VM")
    config = json.loads((Path.home() / ".config/aven-linux-run.json").read_text())
    stage = Path(config["stage"])
    os.environ.update(
        XDG_RUNTIME_DIR=f"/run/user/{os.getuid()}", DBUS_SESSION_BUS_ADDRESS=f"unix:path=/run/user/{os.getuid()}/bus"
    )
    with (stage / "preview-build.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if options.install:
            receipt = stage_host_build(stage, options.install)
        else:
            receipt = verify_runtime(stage / "runtime")["files"]
        install_desktop_identity()
        try:
            stop_browsers()
            if options.install:
                promote(stage)
            try:
                pid = start_browser()
            except BaseException:
                if options.install:
                    run("systemctl", "--user", "stop", SERVICE, timeout=120)
                    (stage / "runtime").rename(stage / "runtime-staging")
                    (stage / "runtime-rollback").rename(stage / "runtime")
                    start_browser()
                raise
        except BaseException:
            run("systemctl", "--user", "start", SERVICE)
            raise
        (stage / "preview-run.json").write_text(
            json.dumps({"pid": pid, "runtime": str(stage / "runtime"), "files": receipt}, indent=2) + "\n"
        )
        print(f"Aven preview running (PID {pid}); profile preserved.", flush=True)


if __name__ == "__main__":
    main()
