"""Stage the Aven desktop sources in a pinned Chromium checkout and build Chrome."""

import argparse
import json
import re
import shutil
import subprocess
from pathlib import Path

DESKTOP = Path(__file__).resolve().parent
PLATFORMS = DESKTOP.parent
SWIFT_BRIDGE_LIBRARIES = {
    "linux": "libAvenCoreDesktopBridge.so",
    "windows": "AvenCoreDesktopBridge.dll",
}


def run(*args: str | Path, cwd: Path) -> None:
    subprocess.run(args, cwd=cwd, check=True)


def stage(chromium: Path, platform: str, arch: str, *, preserve_gn_args: bool = False) -> Path:
    os_name = "win" if platform == "windows" else platform
    output = Path("out") / f"aven-{os_name}-{arch}"
    args_file = chromium / output / "args.gn"
    if preserve_gn_args and (args_file.is_symlink() or not args_file.is_file()):
        msg = f"--preserve-gn-args requires an existing regular file at {args_file}"
        raise ValueError(msg)

    lock = json.loads((PLATFORMS / "macos/chromium/lock.json").read_text(encoding="utf-8"))
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=chromium, text=True).strip()
    if head != lock["commit"]:
        msg = f"Expected Chromium {lock['commit']}, found {head}"
        raise ValueError(msg)

    overlay = chromium / "aven_desktop"
    marker = overlay / ".aven-platform"
    if overlay.exists() and (not marker.is_file() or marker.read_text(encoding="utf-8").strip() != platform):
        msg = "Use a separate Chromium checkout for each desktop platform"
        raise ValueError(msg)

    client = PLATFORMS / platform
    patches = [DESKTOP / "chromium" / name for name in ("desktop.patch", "navigation.patch", "download_index.patch")]
    if platform == "linux":
        patches.append(client / "chromium/dialog_parent.patch")
    else:
        patches.append(client / "chromium/pinned_winui_startup.patch")
        patches.append(client / "chromium/pinned_winui_input.patch")
        patches.append(client / "chromium/pinned_beforeunload_dialog.patch")
    pending = []
    for patch in patches:
        applied = subprocess.run(
            ["git", "apply", "--reverse", "--check", patch], cwd=chromium, capture_output=True, check=False
        )
        if applied.returncode:
            pending.append(patch)
    if pending:
        run("git", "apply", "--check", *pending, cwd=chromium)
        run("git", "apply", *pending, cwd=chromium)

    overlay.mkdir(exist_ok=True)
    marker.write_text(f"{platform}\n", encoding="utf-8")
    for source in [*(DESKTOP / "chromium").glob("*"), *(client / "chromium").glob("*")]:
        if source.suffix in {".cc", ".h"}:
            shutil.copyfile(source, overlay / source.name)
    shutil.copyfile(DESKTOP / "prototype/aven_core_bridge.h", overlay / "aven_core_bridge.h")
    shutil.copyfile(
        PLATFORMS.parent / "core/Sources/AvenDownloadRepositoryABI/aven_download_repository_bridge.h",
        overlay / "aven_download_repository_bridge.h",
    )
    shutil.copyfile(DESKTOP / "prototype/appearance.h", overlay / "appearance.h")
    if platform == "linux":
        shutil.copyfile(DESKTOP / "prototype/aven_store.h", overlay / "aven_store.h")
        shutil.copyfile(DESKTOP / "prototype/aven_menu_mark.h", overlay / "aven_menu_mark.h")
        shutil.copyfile(client / "space_icon_paths.h", overlay / "space_icon_paths.h")

    if preserve_gn_args:
        return output

    args = (client / "args.gn").read_text(encoding="utf-8")
    args, matches = re.subn(r'^target_cpu = "[^"]+"$', f'target_cpu = "{arch}"', args, flags=re.M)
    if matches != 1:
        msg = f"Expected one target_cpu in {client / 'args.gn'}"
        raise ValueError(msg)
    args_file.parent.mkdir(parents=True, exist_ok=True)
    args_file.write_text(args, encoding="utf-8")
    return output


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("chromium", type=Path, help="Path to the pinned Chromium src checkout")
    parser.add_argument("platform", choices=("linux", "windows"))
    parser.add_argument("--arch", choices=("arm64", "x64"), default="arm64")
    parser.add_argument("--stage-only", action="store_true")
    parser.add_argument("--preserve-gn-args", action="store_true", help="Keep the existing args.gn when staging only")
    parser.add_argument("--gn-args", help="Additional GN settings for the local toolchain")
    parser.add_argument("--swift-bridge", type=Path, help="Target-architecture AvenCoreDesktopBridge library")
    args = parser.parse_args()
    if args.preserve_gn_args and (not args.stage_only or args.gn_args is not None):
        parser.error("--preserve-gn-args requires --stage-only and cannot be used with --gn-args")
    bridge = args.swift_bridge.resolve() if args.swift_bridge else None
    if bridge and (not bridge.is_file() or bridge.name != SWIFT_BRIDGE_LIBRARIES[args.platform]):
        parser.error(f"Expected an existing {SWIFT_BRIDGE_LIBRARIES[args.platform]} for {args.platform}")
    chromium = args.chromium.resolve()
    output = stage(chromium, args.platform, args.arch, preserve_gn_args=args.preserve_gn_args)
    if bridge:
        destination = chromium / output / bridge.name
        if bridge != destination.resolve():
            shutil.copy2(bridge, destination)
    if args.gn_args:
        with (chromium / output / "args.gn").open("a", encoding="utf-8") as build_args:
            build_args.write(f"\n{args.gn_args}\n")
    print(chromium / output, flush=True)
    if args.stage_only:
        return

    gn = shutil.which("gn")
    autoninja = shutil.which("autoninja")
    if not gn or not autoninja:
        parser.error("Put the pinned depot_tools on your PATH before building")
    run(gn, "gen", output, cwd=chromium)
    run(autoninja, "-C", output, "chrome", cwd=chromium)


if __name__ == "__main__":
    main()
