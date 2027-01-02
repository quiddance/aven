"""Cross-build Aven's existing Rust content blocker on macOS using an explicit Windows SDK."""

import argparse
import os
import subprocess
import sys
from pathlib import Path

from build import blocker_id

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arch", choices=("arm64", "x64"), default="arm64")
    parser.add_argument("--linker", type=Path, required=True, help="macOS-hosted lld-link")
    parser.add_argument("--visualc-tools", type=Path, required=True, help="Pinned VC/Tools/MSVC/version directory")
    parser.add_argument(
        "--windows-sdk-lib", type=Path, required=True, help="Pinned Windows Kits/10/Lib/version directory"
    )
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Build Windows VM artifacts on the macOS host")
    if not args.linker.is_file():
        parser.error("The host linker does not exist")
    libraries = [
        args.visualc_tools / "lib" / args.arch,
        args.windows_sdk_lib / "ucrt" / args.arch,
        args.windows_sdk_lib / "um" / args.arch,
    ]
    if not all(path.is_dir() for path in libraries):
        parser.error("The explicit Windows SDK lacks the selected architecture's libraries")
    target = "aarch64-pc-windows-msvc" if args.arch == "arm64" else "x86_64-pc-windows-msvc"
    sys.path.insert(0, str(ROOT / "tools"))
    import build_sessions

    env = dict(os.environ, PATH=build_sessions.managed_path())
    env.update(
        CARGO_HOME=str(ROOT / ".local/cargo-home"),
        CARGO_TARGET_DIR=str(ROOT / ".local/adblock-target"),
        CARGO_ENCODED_RUSTFLAGS="\x1f".join(
            value for path in libraries for value in ("-L", "native=" + str(path.resolve()))
        ),
    )
    env["CARGO_TARGET_" + target.upper().replace("-", "_") + "_LINKER"] = str(args.linker.resolve())
    lock = ROOT / "chromium/adblock/Cargo.lock"
    before = lock.read_bytes()
    subprocess.run(
        [
            "cargo",
            "build",
            "--locked",
            "--release",
            "--target",
            target,
            "--jobs",
            "2",
            "--manifest-path",
            str(ROOT / "chromium/adblock/Cargo.toml"),
        ],
        env=env,
        check=True,
    )
    library = Path(env["CARGO_TARGET_DIR"]) / target / "release/aven_adblock.dll"
    identity = blocker_id(ROOT, args.arch, library)
    if before != lock.read_bytes():
        raise ValueError("Lorica dependencies changed during the Windows build")
    library.with_suffix(".sdk").write_text(identity)


if __name__ == "__main__":
    main()
