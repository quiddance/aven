"""Check the previously qualified ARM64 preview on an isolated Linux runner."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

# Only runtime files from the verified Chromium 159 build. The Swift bridge
# and the vault are compiled on the consumer. No local SDK or profile travels.
RUNTIME = "0b120ab9c41eb30dd48cf014ac2cf3d8152e4ad1a1b5cf852d85722678d9b54b"
SOURCE = "d212cf37a5625e2a8781bb52f41fa08e8e603bd8"
CUSTOS = "b0ffc57d7b1a659e912b1fc13515b89aa83adf62"


def verify(root):
    files = {}
    for path in root.rglob("*"):
        if path.is_symlink():
            raise ValueError("Linked input")
        if path.is_file():
            with path.open("rb") as src:
                files[path.relative_to(root).as_posix()] = hashlib.file_digest(src, "sha256").hexdigest()
    if hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest() != RUNTIME:
        raise ValueError("Different engine inventory")


def run(*args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def checkout(name, revision):
    Path(name).mkdir()
    run("git", "init", "-q", cwd=name)
    run("git", "fetch", "--depth=1", "--no-tags", f"https://github.com/quiddance/{name}.git", revision, cwd=name)
    run("git", "checkout", "--detach", revision, cwd=name)
    if run("git", "rev-parse", "HEAD", cwd=name) != revision:
        raise ValueError("Unexpected checkout")


@contextmanager
def sandbox(executable):
    # Ubuntu 24.04 requires an AppArmor attachment for Chromium's user namespace.
    # Load it only in memory on this VM and bind it to the verified executable.
    restriction = Path("/proc/sys/kernel/apparmor_restrict_unprivileged_userns")
    if not restriction.exists() or restriction.read_text().strip() == "0":
        yield
        return
    expected = Path(os.environ["RUNNER_TEMP"]) / "native-client/engine/chrome"
    if (
        os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted"
        or executable.resolve(strict=True) != expected
        or not re.fullmatch(r"/[a-zA-Z0-9_./-]+", str(expected))
        or executable.is_symlink()
    ):
        raise ValueError("Require the isolated Chromium executable")
    policy = f"""abi <abi/4.0>,
profile aven-desktop-check {expected} flags=(unconfined) {{
  userns,
}}
"""
    parser = ["sudo", "-n", "apparmor_parser"]
    subprocess.run([*parser, "--add"], input=policy, text=True, check=True)
    try:
        yield
    finally:
        subprocess.run([*parser, "--remove"], input=policy, text=True, check=True)


def main():
    if os.environ["CLIENT_TARGET"] != "linux-arm64" or os.uname().machine != "aarch64":
        raise ValueError("Require native Linux ARM64")
    phase = Path("phase")
    phase.write_text("engine")
    root = Path("engine").resolve(strict=True)
    verify(root)
    for name in ("chrome", "chrome_crashpad_handler"):
        (root / name).chmod(0o755)
    phase.write_text("source")
    checkout("aven", SOURCE)
    checkout("custos", CUSTOS)
    pins = json.loads(Path("aven/tools/folio-eidos/pins.json").read_text())
    if pins["custos"] != CUSTOS:
        raise ValueError("Custos pin changed")
    phase.write_text("assembly")
    run("swift", "build", "-c", "release", "--product", "AvenCoreDesktopBridge", cwd="aven")
    directory = run("swift", "build", "-c", "release", "--show-bin-path", cwd="aven")
    shutil.copyfile(Path(directory) / "libAvenCoreDesktopBridge.so", root / "libAvenCoreDesktopBridge.so")
    os.environ["LD_LIBRARY_PATH"] = ":".join(
        [str(root), *json.loads(run("swiftc", "-print-target-info"))["paths"]["runtimeLibraryPaths"]]
    )
    phase.write_text("sdk")
    run("rustup", "toolchain", "install", pins["rust"], "--profile", "minimal")
    os.environ["RUSTUP_TOOLCHAIN"] = pins["rust"]
    run(sys.executable, "custos/linux/build.py", "sdk", "--arch", "arm64")
    run(
        sys.executable,
        "aven/platforms/linux/vault/build.py",
        root,
        "--arch",
        "arm64",
        "--cache",
        "providers",
        "--custos-sdk",
        "sdk",
    )
    phase.write_text("smoke")
    with tempfile.TemporaryDirectory() as tmp:
        run(
            "c++",
            "-std=c++20",
            "aven/platforms/desktop/prototype/Tests/workspace_test.cc",
            "-L",
            root,
            "-lAvenCoreDesktopBridge",
            "-o",
            "workspace-test",
        )
        run("./workspace-test", tmp)
    with (root / "chrome").open("rb") as binary:
        if (
            hashlib.file_digest(binary, "sha256").hexdigest()
            != "d1b2fb0ed52e850b2915a1572a2e2f42c4885056a2ff409d387925004fe90a14"
        ):
            raise ValueError("Engine changed during assembly")
    with sandbox(root / "chrome"), tempfile.TemporaryDirectory() as profile:
        page = subprocess.check_output(
            [
                root / "chrome",
                "--headless",
                "--disable-gpu",
                "--no-first-run",
                "--no-default-browser-check",
                "--user-data-dir=" + profile,
                "--dump-dom",
                "data:text/html,<strong>aven-linux-ok</strong>",
            ],
            text=True,
            timeout=90,
        )
        if "<strong>aven-linux-ok</strong>" not in page:
            raise ValueError("Missing rendered document")


if __name__ == "__main__":
    main()
