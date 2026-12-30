"""Prepare the public Intel CI inputs without a shared build cache."""

import argparse
import os
import platform
import subprocess
from pathlib import Path

import folio_build


def require_native():
    if (
        os.getenv("RUNNER_ENVIRONMENT") != "github-hosted"
        or os.getenv("RUNNER_OS") != "macOS"
        or os.getenv("RUNNER_ARCH") != "X64"
        or platform.machine() != "x86_64"
        or subprocess.check_output(["sysctl", "-n", "machdep.cpu.vendor"]).strip() != b"GenuineIntel"
        or subprocess.check_output(["sysctl", "-in", "sysctl.proc_translated"]).strip() == b"1"
    ):
        raise SystemExit("Use a disposable native Intel Mac")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["toolchain", "prepare", "modules"])
    mode = parser.parse_args().mode
    require_native()
    pins = folio_build.pins()
    subprocess.run(["rustup", "toolchain", "install", pins["rust"], "--profile", "minimal"], check=True)
    if mode == "toolchain":
        return
    workspace = Path(os.environ["GITHUB_WORKSPACE"]).resolve()
    if folio_build.ROOT != workspace / "aven":
        raise SystemExit("Expected an isolated Aven checkout")
    sources = ("custos", "eidos") if mode == "modules" else ("custos",)
    folio_build.prepare(workspace, pins, sources)
    with Path(os.environ["GITHUB_ENV"]).open("a") as output:
        print("RUSTUP_TOOLCHAIN=" + pins["rust"], file=output)
    subprocess.run(
        ["cargo", "+" + pins["rust"], "build", "--locked", "--release"], cwd=workspace / "custos", check=True
    )
    subprocess.run(["lipo", workspace / "custos/target/release/libcustos.a", "-verify_arch", "x86_64"], check=True)


if __name__ == "__main__":
    main()
