#!/usr/bin/env python3
"""Build the local-only macOS Folio editor without relying on sibling repositories."""

import argparse
import hashlib
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from ci_swift import CASE

ROOT = Path(__file__).resolve().parents[1]
SDK = ROOT / ".local/folio-sdk"
PINS = ROOT / "tools/folio-eidos/pins.json"
REPOS = ("custos", "aven-canvas", "eidos")


def pins(path=PINS):
    values = json.loads(path.read_text())
    if set(values) != {*REPOS, "rust"} or not re.fullmatch(r"\d+\.\d+\.\d+", values["rust"]):
        raise ValueError("Expected the Folio repositories and an exact Rust version")
    for name in REPOS:
        if not re.fullmatch("[0-9a-f]{40}", values[name]):
            raise ValueError(f"Expected a full Git commit for {name}")
    return values


def git(root, *args):
    return subprocess.check_output(["git", "-C", root, *args], text=True).strip()


def verify(root, commit):
    if root.is_symlink() or Path(git(root, "rev-parse", "--show-toplevel")) != root:
        raise ValueError(f"Expected a dedicated checkout at {root}")
    if git(root, "rev-parse", "HEAD") != commit or git(root, "status", "--porcelain", "--untracked-files=all"):
        raise ValueError(f"Expected clean {root} at {commit}. Move the old checkout aside before retrying.")


def prepare(root, versions, sources=REPOS):
    if root.is_symlink():
        raise ValueError("The Folio SDK directory cannot be a symlink")
    root.mkdir(parents=True, exist_ok=True)
    for name in sources:
        if name not in REPOS:
            raise ValueError("Unexpected public dependency")
        checkout = root / name
        commit = versions[name]
        if not checkout.exists():
            # Publish a complete checkout only. Never switch or clean an existing working tree.
            with tempfile.TemporaryDirectory(dir=root) as staging:
                temp = Path(staging) / name
                git(root, "init", "--quiet", str(temp))
                git(temp, "fetch", "--quiet", "--depth=1", f"https://github.com/quiddance/{name}.git", commit)
                git(temp, "checkout", "--quiet", "--detach", commit)
                verify(temp, commit)
                temp.rename(checkout)
        verify(checkout, commit)


def configure(versions):
    for key in (
        "AVEN_CANVAS_PATH",
        "AVEN_MODULES_PATH",
        "AVEN_TESSERA_PATH",
        "AVEN_FOLIO_SHARING",
        "AVEN_FOLIO_DISTRIBUTION",
        "AVEN_FOLIO_OWNER_PATH",
        "AVEN_FOLIO_TOOLBAR",
        "CARGO_BUILD_TARGET",
        "CARGO_TARGET_DIR",
        "CARGO_BUILD_TARGET_DIR",
        "CARGO_BUILD_BUILD_DIR",
    ):
        os.environ.pop(key, None)
    os.environ.update(
        AVEN_FOLIO_SDK=str(SDK),
        RUSTUP_TOOLCHAIN=versions["rust"],
        MACOSX_DEPLOYMENT_TARGET="14.0",
    )
    if subprocess.check_output(["rustc", "--version"], text=True).split()[1] != versions["rust"]:
        raise ValueError(
            f"Install the pinned compiler with rustup toolchain install {versions['rust']} --profile minimal"
        )


EDITOR_TESTS = (
    "testMountedSettingsAndPage",
    "testListHealthKeepsFallbackExplicit",
    "testProtectionChangesRequireDurableStorage",
    "testPreviewFileSurvivesFirstEditAndRecovery",
    "testWorkspaceRollbackKeepsMediaTrashAndLaterExport",
    "testNativeEditingAndReopenWithoutWindow",
    "testEditorMountsToRightOfLibraryWithoutWindow",
    "testTwoPalettesAndMenus",
    "testFileImportAndHistory",
    "testProviderRouting",
    "testStoredProvidersMustMatchTheirSource",
    "testFinderOpensIndependentPrivateCopiesWithoutNavigation",
    "testCancelAndInvalidFilesLeaveLibraryIntact",
    "testFinderOpenWhileCancellingImportOrExport",
    "testMixedBatchReportsOmissionsAndFailures",
    "testInvalidNestedDrawingUsesTheNativeReader",
)


def check_results(output):
    # SwiftPM exits successfully when a conditional target contributes zero tests.
    passed = {name.split()[-1] for name, result in CASE.findall(output) if result == "passed"}
    missing = sorted(set(EDITOR_TESTS) - passed)
    if missing:
        raise ValueError("Required Folio tests did not pass: " + ", ".join(missing))


NATIVE_INPUTS = (
    "custos/target/release/libcustos.a",
    "aven-canvas/target/release/libaven_folio.a",
    "folio-eidos/host/libEidosHost.a",
    "folio-eidos/host/EidosHost.swiftmodule",
    "folio-eidos/host/eidos_ui.h",
    "folio-eidos/host/module.modulemap",
)


def swift_flags(sdk):
    # SwiftPM sees the native archives as linker arguments, not build inputs.
    # Invalidate both configurations even when the paths did not change.
    key = hashlib.sha256()
    for relative in NATIVE_INPUTS:
        with (sdk / relative).open("rb") as stream:
            key.update(hashlib.file_digest(stream, "sha256").digest())
    return ["--scratch-path", sdk / "swift", "-Xswiftc", "-DAVEN_FOLIO_NATIVE_" + key.hexdigest()]


def run_tests(flags):
    args = ["swift", "test", *flags, "--filter", "|".join(EDITOR_TESTS)]
    with subprocess.Popen(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) as process:
        results = []
        for line in process.stdout:
            print(line, end="", flush=True)
            if "Test Case " in line:
                results.append(line)
        if process.wait():
            raise SystemExit(process.returncode)
    check_results("".join(results))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--test", action="store_true", help="Run the windowless native editor suite")
    mode.add_argument("--prepare", action="store_true", help="Fetch and verify sources only")
    mode.add_argument("--custos", action="store_true", help="Print the verified Custos pin for CI")
    args = parser.parse_args()
    if args.custos:
        print("custos=" + pins()["custos"])
        return
    if sys.platform != "darwin":
        raise SystemExit("Use a macOS build host for the Folio editor")
    if args.test and os.environ.get("GITHUB_ACTIONS") != "true":
        import build_sessions

        if build_sessions.current(ROOT) is None:
            raise SystemExit(build_sessions.run(ROOT, "folio", [sys.executable, __file__, "--test"]))
    import fcntl

    SDK.parent.mkdir(exist_ok=True)
    with (SDK.parent / "folio-build.lock").open("a") as guard:
        fcntl.flock(guard, fcntl.LOCK_EX)
        build(args)


def build(args):
    versions = pins()
    prepare(SDK, versions)
    if args.prepare:
        return
    configure(versions)
    import engine

    triple = {"arm64": "aarch64", "x86_64": "x86_64"}[platform.machine()] + "-apple-darwin"
    engine.run("cargo", "fetch", "--locked", "--target", triple, cwd=SDK / "custos")
    engine.build_custos()
    engine.build_canvas()
    flags = swift_flags(SDK)
    if args.test:
        if "AVEN_BUILD_SCRATCH" in os.environ:
            flags[1] = Path(os.environ["AVEN_BUILD_SCRATCH"]) / "swift"
        run_tests(flags)
    else:
        for product in ("AvenUI", "CustosGuardian"):
            engine.run("swift", "build", "-c", "release", *flags, "--product", product)
    for name in REPOS:
        verify(SDK / name, versions[name])
    if pins() != versions:
        raise ValueError("Folio pins changed during the build. Run it again.")


if __name__ == "__main__":
    main()
