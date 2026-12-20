#!/usr/bin/env python3
"""Rebuild media or substitute compatible libraries in a fresh, unsigned-by-Quiddance Mac copy."""

import argparse
import json
import platform
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path

import engine

KIT = engine.ROOT.parent
RESOURCES = Path("Contents/Resources")
FRAMEWORKS = Path("Contents/Frameworks")
FRAMEWORK = FRAMEWORKS / "Aven Framework.framework/Versions"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def checked_path(root, relative):
    require(not relative.is_absolute() and ".." not in relative.parts, "Invalid package path")
    path = root / relative
    require(path.resolve(strict=True) == path and path.is_file(), f"Expected a regular file at {relative}")
    return path


def verify_kit(root):
    root = root.resolve(strict=True)
    manifest = json.loads(checked_path(root, Path("sources.json")).read_bytes())
    require(manifest["schema"] == 1 and manifest["target"] == "macos-arm64", "Unexpected source kit")
    for name, digest in manifest["sha256"].items():
        require(engine.digest(checked_path(root, Path(name))) == digest, f"Changed kit file {name}")
    return manifest


def prepare(manifest, lock):
    require(lock == manifest["chromium"], "Unexpected engine lock")
    require(not engine.workspace(lock).exists(), "Use a fresh kit for preparation. Keep your modified checkout.")
    engine.sync(lock)
    src, out = engine.prepare(lock)
    engine.require_head(src / "third_party/ffmpeg", manifest["ffmpeg"])
    engine.require_head(src / "third_party/openh264/src", manifest["openh264"])
    args = KIT / "distribution.gn"
    shutil.copyfile(args, out / "args.gn")
    print("Edit your pinned FFmpeg checkout here:", src / "third_party/ffmpeg")


def rebuild(manifest, lock, jobs):
    require(lock == manifest["chromium"] and jobs > 0, "Check the lock and job count")
    src = engine.workspace(lock) / "src"
    engine.require_head(src, lock["commit"])
    engine.require_head(engine.LOCAL / "depot_tools", lock["depot_tools_commit"])
    require((src / "out/Aven/args.gn").read_bytes() == (KIT / "distribution.gn").read_bytes(), "Wrong GN profile")
    engine.run("gn", "gen", "out/Aven", "--fail-on-unused-args", cwd=src)
    engine.run("autoninja", "-C", "out/Aven", "-j", str(jobs), "chrome", cwd=src)
    return src / "out/Aven/Aven.app" / FRAMEWORK / lock["version"] / "Aven Framework"


def output_slot(app, output):
    source = app.resolve(strict=True)
    dest = output.parent.resolve(strict=True) / output.name
    require(source.is_dir() and source.suffix == ".app", "Select the matching app")
    require(dest.suffix == ".app" and not dest.is_relative_to(source), "Choose a separate .app")
    require(not dest.exists() and not dest.is_symlink(), "Destination must not exist")
    return source, dest


def libraries(path):
    lines = subprocess.check_output(["otool", "-L", path], text=True).splitlines()[1:]
    return [line.strip().split(" (compatibility")[0] for line in lines]


def substitute(target, replacement):
    """Reuse the release's install names for dependencies of an ABI-compatible replacement."""
    require(replacement.is_file() and replacement.name == target.name, f"Unexpected replacement for {target.name}")
    replacement = replacement.absolute()
    engine.run("lipo", replacement, "-verify_arch", "arm64")
    old = libraries(target)
    require(old, "Missing install name")
    new = libraries(replacement)
    require(new, "Expected a dynamic library")
    edits = ["-id", old[0]]
    for dep in new[1:]:
        if dep in old[1:] or dep.startswith(("/System/Library/", "/usr/lib/")):
            continue
        # Homebrew links an ABI alias such as libhogweed.7 to a bundled libhogweed.7.0.
        names = {Path(dep).name}
        if Path(dep).is_absolute():
            names.add(Path(dep).resolve().name)
        matches = [name for name in old[1:] if Path(name).name in names]
        require(len(matches) == 1, f"Review new dependency {dep}")
        edits.extend(["-change", dep, matches[0]])
    target.unlink()
    shutil.copyfile(replacement, target)
    target.chmod(0o755)
    engine.run("install_name_tool", *edits, target)


def relink(manifest, app, output, framework, replacements):
    require(framework or replacements, "Specify a rebuilt framework or at least one VPN library")
    source, dest = output_slot(app, output)
    engine.run("codesign", "--verify", "--deep", "--strict", source)
    notices = checked_path(source, RESOURCES / "Libraries/source.json")
    require(json.loads(notices.read_bytes()) == manifest, "Use the app distributed with this source kit")
    allowed = {entry["name"] for entry in manifest["vpn"]}
    require(len(set(p.name for p in replacements)) == len(replacements), "Duplicate replacement")
    require(all(p.name in allowed for p in replacements), "Library is not in the release")
    with tempfile.TemporaryDirectory(dir=dest.parent) as temp:
        copy = Path(temp).resolve() / "Aven.app"
        engine.run("ditto", source, copy)
        for item in copy.rglob("*"):
            if item.is_symlink():
                require(item.resolve(strict=True).is_relative_to(copy), "External application link")
            elif item.is_file():
                require(item.stat().st_nlink == 1, "Aliased application file")
        for replacement in replacements:
            substitute(checked_path(copy, FRAMEWORKS / "VPN" / replacement.name), replacement)
        if framework:
            target = FRAMEWORK / manifest["chromium"]["version"] / "Aven Framework"
            substitute(checked_path(copy, target), framework)
        # Local builds have no access to the official updater or production diagnostics.
        checked_path(copy, RESOURCES / "AvenUpdate.json").unlink()
        path = checked_path(copy, Path("Contents/Info.plist"))
        info = plistlib.loads(path.read_bytes())
        info.update(CFBundleIdentifier="dev.aven.browser.relinked", CFBundleDisplayName="Aven Local")
        path.write_bytes(plistlib.dumps(info))
        for target in engine.signing_targets(copy):
            engine.run("codesign", "--force", "--sign", "-", "--timestamp=none", target)
        engine.run("codesign", "--verify", "--deep", "--strict", copy)
        require(not dest.exists() and not dest.is_symlink(), "Destination is now in use")
        copy.rename(dest)
    print("Local copy ready. Use a separate macOS account for testing:", dest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("verify")
    commands.add_parser("prepare")
    build = commands.add_parser("media")
    build.add_argument("-j", type=int, default=8)
    link = commands.add_parser("copy")
    link.add_argument("app", type=Path)
    link.add_argument("output", type=Path)
    link.add_argument("--vpn", action="append", type=Path, default=[])
    link.add_argument("--media", action="store_true")
    args = parser.parse_args()
    manifest = verify_kit(KIT)
    if args.action == "verify":
        print("Verified source kit for Aven", manifest["version"], manifest["source"])
        return
    require(platform.system() == "Darwin" and platform.machine() == "arm64", "Use a native Apple silicon Mac")
    lock = engine.read_lock(engine.ROOT / engine.MAC_CHROMIUM / "lock.json")
    if args.action == "prepare":
        prepare(manifest, lock)
    elif args.action == "media":
        print("Rebuilt:", rebuild(manifest, lock, args.j))
    else:
        binary = engine.workspace(lock) / "src/out/Aven/Aven.app" / FRAMEWORK / lock["version"] / "Aven Framework"
        relink(manifest, args.app, args.output, binary if args.media else None, args.vpn)


if __name__ == "__main__":
    main()
