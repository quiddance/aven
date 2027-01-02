"""Consume one approved package on a native, disposable worker. Never upload results."""

import hashlib
import json
import os
import platform
import re
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile

HOSTS = {
    "macos-intel": ("Darwin", "x86_64", "X64"),
    "macos-arm64": ("Darwin", "arm64", "ARM64"),
    "linux-arm64": ("Linux", "aarch64", "ARM64"),
    "windows-arm64": ("Windows", "arm64", "ARM64"),
    "windows-x64": ("Windows", "amd64", "X64"),
}
WORKFLOW = "quiddance/aven/.github/workflows/desktop-build.yml@refs/heads/main"
PHASES = ("startup", "source", "engine", "assembly", "smoke", "sdk", "native", "client", "test-setup")
WINDOWS_SETUP = (
    "setup-shell",
    "setup-desktop",
    "setup-preflight",
    "setup-hash",
    "setup-launch",
    "setup-window",
    "setup-process",
    "setup-offscreen",
    "setup-terms",
    "setup-agreement",
    "setup-consent",
    "setup-install",
    "setup-retry",
    "setup-close",
    "setup-registration",
    "setup-files",
    "setup-runtime",
    "smoke-preflight",
    "smoke-launch",
    "smoke-process",
    "smoke-path",
    "smoke-stable",
    "smoke-modules",
    "smoke-missing-dll",
    "smoke-entry-point",
    "smoke-bad-image",
    "smoke-exit",
    "smoke-window",
    "smoke-foreground",
    "smoke-no-input-desktop",
    "smoke-foreground-empty",
    "smoke-foreground-owned",
    "smoke-foreground-other",
    "smoke-onboarding",
    "smoke-close",
    "smoke-confirm",
    "smoke-shutdown",
    "smoke-exit-status",
    "smoke-profile",
    "smoke-window-class",
    "smoke-window-ready",
    "smoke-quit-window",
    "smoke-quit-action",
    "smoke-local-state",
    "smoke-winui",
    "smoke-bridge",
    "smoke-chromium",
    "smoke-access",
    "smoke-breakpoint",
    "smoke-initialization",
    "smoke-fast-fail",
)


def failure_phase(root, target):
    marker = root / "phase"
    if not marker.exists():
        return "startup"
    if marker.is_symlink() or not marker.is_file() or marker.stat().st_size > 32:
        return None
    phase = marker.read_bytes().decode("ascii", errors="replace")
    if phase in PHASES or (target in ("windows-x64", "windows-arm64") and phase in WINDOWS_SETUP):
        return phase
    return None


def guard(target, digest):
    expected = {
        "GITHUB_REPOSITORY": "quiddance/aven",
        "GITHUB_EVENT_NAME": "workflow_dispatch",
        "GITHUB_REF": "refs/heads/main",
        "GITHUB_REF_PROTECTED": "true",
        "GITHUB_RUN_ATTEMPT": "1",
        "GITHUB_ACTOR_ID": "767890",
        "GITHUB_WORKFLOW_REF": WORKFLOW,
        "GITHUB_JOB": "client",
        "RUNNER_ENVIRONMENT": "github-hosted",
    }
    if (
        any(os.environ.get(k) != v for k, v in expected.items())
        or os.getenv("RUNNER_DEBUG") == "1"
        or not re.fullmatch("[a-f0-9]{64}", digest)
        or HOSTS.get(target) != (platform.system(), platform.machine().lower(), os.getenv("RUNNER_ARCH"))
    ):
        raise ValueError("Incorrect native job")


def verify(path, digest):
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != digest:
            raise ValueError("Package changed")


def fetch(path, target, digest):
    if path.exists() or not os.getenv("AWS_SESSION_TOKEN"):
        raise ValueError("Expected clean session")
    subprocess.run(
        [
            "aws",
            "s3api",
            "get-object",
            "--region",
            "eu-central-1",
            "--bucket",
            os.environ["CLIENT_BUCKET"],
            "--key",
            f"probe/desktop-v1/{target}.zip",
            path,
        ],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=420,
    )
    verify(path, digest)


def build(path, target, digest):
    verify(path, digest)
    root = path.parent / "native-client"
    with ZipFile(path) as archive:
        if json.loads(archive.read("client.json"))["target"] != target:
            raise ValueError("Different client")
        root.mkdir(mode=0o700)
        archive.extractall(root)
    path.unlink()
    script = Path(__file__).with_name("linux_engine_client.py") if target == "linux-arm64" else "client_check.py"
    run_worker(root, target, worker_env(target), script)


def worker_env(target):
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("AWS_", "ACTIONS_", "TEST_", "INPUT_", "GH_"))
        and k not in ("GITHUB_TOKEN", "GITHUB_ENV", "GITHUB_OUTPUT", "GITHUB_PATH", "GITHUB_STEP_SUMMARY")
    }
    env.update(AVEN_DISABLE_DIAGNOSTICS="1", MODE="main-check")
    if target.startswith("macos-"):
        env.update(MACOSX_DEPLOYMENT_TARGET="14.0", RUSTUP_TOOLCHAIN="1.96.0")
    return env


def run_worker(root, target, env, script, *args):
    result = subprocess.run(
        [sys.executable, "-E", "-s", script, *args],
        cwd=root,
        env=env,
        check=False,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if result.returncode:
        phase = failure_phase(root, target)
        if phase:
            sys.exit(f"Native client failed during {phase}.")
        sys.exit("Native client failed.")


if __name__ == "__main__":
    try:
        client = os.environ["CLIENT_TARGET"]
        sha = os.environ["ENGINE_DIGEST"]
        guard(client, sha)
        if sys.argv[1] != "check":
            {"fetch": fetch, "build": build}[sys.argv[1]](Path(os.environ["RUNNER_TEMP"]) / "desktop.zip", client, sha)
    except Exception:
        sys.exit("Desktop check failed. Review the selected engine, digest and native toolchain.")
    print("Desktop check passed.")
