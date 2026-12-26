"""Build and bundle Aven's unprivileged Mac VPN helper in fixed output slots."""

import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / "network/vpn"
SLOT = ROOT / ".local/vpn-macos-arm64"


def run(*arguments, cwd=ROOT, env=None):
    return subprocess.check_output([str(value) for value in arguments], cwd=cwd, env=env, text=True)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources():
    return {
        str(path.relative_to(ROOT)): digest(path)
        for path in sorted(MODULE.rglob("*"))
        if path.is_file() and (path.suffix in (".go", ".c", ".h", ".mod", ".sum"))
    }


def build():
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise ValueError("The VPN provider currently supports native Apple Silicon Mac builds")
    SLOT.mkdir(parents=True, exist_ok=True)
    binary = SLOT / "aven-vpn"
    receipt = SLOT / "helper.json"
    current = sources()
    go = shutil.which("go") or "/opt/homebrew/bin/go"
    env = dict(
        os.environ,
        GOMODCACHE=str(ROOT / ".local/go-mod"),
        GOCACHE=str(ROOT / ".local/go-build"),
        GOMAXPROCS="4",
        CGO_CPPFLAGS="-I/opt/homebrew/include",
        CGO_LDFLAGS="-L/opt/homebrew/lib",
    )
    # The module can select a newer toolchain than the repository root.
    toolchain = {
        "go": run(go, "version", cwd=MODULE, env=env).strip(),
        "header": digest(Path("/opt/homebrew/include/openconnect.h")),
    }
    if receipt.is_file() and binary.is_file():
        previous = json.loads(receipt.read_text())
        sdk = {str(path): digest(path) for path in dependencies(binary).values()}
        if previous.get("sdk") is not None and (previous["sdk"] != sdk or previous.get("toolchain") != toolchain):
            raise ValueError("The VPN SDK changed; preserve a verified rollback before rebuilding the provider")
        if (
            previous.get("sources") == current
            and previous.get("sha256") == digest(binary)
            and previous.get("recipe") == digest(Path(__file__))
            and previous.get("sdk") == sdk
        ):
            return binary
    candidate = SLOT / "aven-vpn.next"
    if candidate.exists():
        raise ValueError("A VPN helper candidate already exists; inspect its prior build before replacing it")
    run(go, "build", "-trimpath", "-o", candidate, "./cmd/aven-vpn", cwd=MODULE, env=env)
    result = subprocess.run([str(candidate)], stdin=subprocess.DEVNULL, capture_output=True, timeout=5, check=False)
    if result.returncode != 1 or result.stdout or result.stderr or sources() != current:
        raise ValueError("The VPN helper did not reject a missing control channel, or its sources changed")
    sdk = {str(path): digest(path) for path in dependencies(candidate).values()}
    os.replace(candidate, binary)
    receipt.write_text(
        json.dumps(
            {
                "sources": current,
                "sha256": digest(binary),
                "recipe": digest(Path(__file__)),
                "sdk": sdk,
                "toolchain": toolchain,
            },
            indent=2,
        )
        + "\n"
    )
    return binary


def dependency_paths(output):
    return [line.strip().split(" (compatibility", 1)[0] for line in output.splitlines()[1:] if line.strip()]


def dependencies(binary):
    pending, libraries = [binary], {}
    while pending:
        source = pending.pop()
        for name in dependency_paths(run("otool", "-L", source)):
            if name.startswith(("/System/Library/", "/usr/lib/")):
                continue
            path = Path(name)
            if not path.is_absolute() or not path.is_file():
                raise ValueError(f"Unexpected non-system VPN dependency: {name}")
            path = path.resolve()
            if path == source.resolve():
                continue
            if not path.is_relative_to(Path("/opt/homebrew/Cellar")):
                raise ValueError(f"VPN dependency is outside the installed SDK: {path}")
            old = libraries.get(path.name)
            if old and old != path:
                raise ValueError(f"Conflicting VPN library identities: {path.name}")
            if not old:
                run("lipo", path, "-verify_arch", "arm64")
                libraries[path.name] = path
                pending.append(path)
    return libraries


def stage(app, *, binary=None):
    import engine

    binary = build() if binary is None else binary
    libraries = dependencies(binary)
    helper = app / "Contents/Helpers/aven-vpn"
    folder = app / "Contents/Frameworks/VPN"
    folder.mkdir(parents=True, exist_ok=True)
    helper.parent.mkdir(parents=True, exist_ok=True)
    engine.stage_file(binary, helper)
    helper.chmod(0o755)
    inventory = []
    for name, source in sorted(libraries.items()):
        engine.stage_file(source, folder / name)
        parts = source.relative_to("/opt/homebrew/Cellar").parts
        keg = Path("/opt/homebrew/Cellar") / parts[0] / parts[1]
        notices = sorted({*keg.glob("COPYING*"), *keg.glob("LICENSE*"), *keg.glob("NOTICE*")})
        notice_folder = app / "Contents/Resources/VPNNotices" / parts[0]
        for notice in notices:
            if notice.is_file():
                notice_folder.mkdir(parents=True, exist_ok=True)
                engine.stage_file(notice, notice_folder / notice.name)
        inventory.append(
            {
                "name": name,
                "formula": parts[0],
                "version": parts[1],
                "source_sha256": digest(source),
                "notices": [path.name for path in notices if path.is_file()],
            }
        )
    for target, original in [(helper, binary)] + [(folder / name, path) for name, path in libraries.items()]:
        for name in dependency_paths(run("otool", "-L", original)):
            if name.startswith(("/System/Library/", "/usr/lib/")):
                continue
            resolved = Path(name).resolve()
            if resolved == original.resolve():
                continue
            prefix = "@loader_path/../Frameworks/VPN/" if target == helper else "@loader_path/"
            run("install_name_tool", "-change", name, prefix + resolved.name, target)
        if target != helper:
            run("install_name_tool", "-id", "@loader_path/" + target.name, target)
        if "/opt/homebrew/" in run("otool", "-L", target):
            raise ValueError("A bundled VPN library still references the build machine")
    (app / "Contents/Resources/VPNNotices").mkdir(parents=True, exist_ok=True)
    for name in ("THIRD_PARTY.md", "README.md"):
        engine.stage_file(MODULE / name, app / "Contents/Resources/VPNNotices" / name)
    for notice in (MODULE / "licenses").rglob("*"):
        if notice.is_file():
            destination = app / "Contents/Resources/VPNNotices/Go" / notice.relative_to(MODULE / "licenses")
            destination.parent.mkdir(parents=True, exist_ok=True)
            engine.stage_file(notice, destination)
    (app / "Contents/Resources/VPNNotices/inventory.json").write_text(json.dumps(inventory, indent=2) + "\n")
    return helper


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path)
    options = parser.parse_args()
    print(stage(options.app) if options.app else build())
