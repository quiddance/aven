#!/usr/bin/env python3
"""Build the macOS UI with a trusted external Eidos bundle in an isolated scratch directory."""

import argparse
import contextlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "modules/example"
LOCAL = ROOT / ".local"


def build(bundle: Path, eidos: Path, test_example: bool) -> None:
    if not (bundle / "Cargo.toml").is_file():
        raise ValueError(f"Expected a Cargo package in {bundle}")
    if test_example and bundle != EXAMPLE:
        raise ValueError("Only the public example is supported by --test-example")
    environment = os.environ.copy()
    session = Path(environment["AVEN_BUILD_SCRATCH"]) if "AVEN_BUILD_SCRATCH" in environment else None
    environment["CARGO_TARGET_DIR"] = str(session / "cargo" if session else LOCAL / "modules-cargo")

    def run(*args):
        subprocess.run(args, cwd=ROOT, env=environment, check=True)

    staging = session / "stage" if session else LOCAL
    staging.mkdir(exist_ok=True)
    # A fresh import path invalidates SwiftPM's cached link plan even when only Rust changed.
    # Keep the managed input under the lease until all child processes retire.
    workspace = (
        contextlib.nullcontext(tempfile.mkdtemp(prefix="module-input-", dir=staging))
        if session
        else tempfile.TemporaryDirectory(prefix="module-input-", dir=staging)
    )
    with workspace as temporary:
        generated = Path(temporary)
        run(
            "cargo",
            "run",
            "--locked",
            "--manifest-path",
            eidos / "Cargo.toml",
            "-p",
            "eidos-cli",
            "--",
            "build",
            bundle,
            "--target",
            "macos",
            "--out",
            generated,
        )
        config = json.loads((generated / "eidos-build.json").read_text())
        if config["native"].get("entry") != "external":
            raise ValueError("The Eidos bundle must use external host mode")
        run(sys.executable, eidos / "scripts/build.py", "macos", generated)
        environment["AVEN_MODULES_PATH"] = str(generated / "build")
        identity = bundle == ROOT / "modules/identity"
        scratch = session / "swift" if session else LOCAL / ("identity-managed" if identity else "modules-enabled")
        environment.pop("AVEN_TEST_EXAMPLE_MODULES", None)
        if test_example:
            environment["AVEN_TEST_EXAMPLE_MODULES"] = "1"
        run("swift", "build", "--scratch-path", scratch, "--product", "AvenUI")
        if test_example or identity:
            run(
                "swift",
                "test",
                "--scratch-path",
                scratch,
                "--filter",
                "ModuleSettingsTests|HeadlessSmokeTests|ModuleRegistryTests|HostedAccountRequestTests|AccountSessionTests|BrowserSubscriptionTests|DevicePairingTests|managedProvider|managedIdentity",
            )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True, help="Directory of the Rust bundle package")
    parser.add_argument("--eidos", type=Path, default=ROOT.parent / "eidos")
    parser.add_argument("--test-example", action="store_true")
    parser.add_argument("--retain", action="store_true", help="Keep the example library for an active browser test")
    args = parser.parse_args()
    import build_sessions

    if build_sessions.current(ROOT) is None and args.test_example and not args.retain:
        raise SystemExit(build_sessions.run(ROOT, "module-host", [sys.executable, __file__, *sys.argv[1:]]))
    os.environ["PATH"] = build_sessions.managed_path()
    try:
        build(args.bundle.resolve(), args.eidos.resolve(), args.test_example)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
