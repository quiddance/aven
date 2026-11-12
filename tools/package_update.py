#!/usr/bin/env python3
"""Configure an Aven distribution and package an artifact for the signed release feed."""

import argparse
import base64
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
PLATFORMS = ("darwin", "linux", "windows")
ARCHITECTURES = ("amd64", "arm64")


def https(value):
    parsed = urlsplit(value)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username is not None or parsed.fragment:
        raise ValueError("Use an HTTPS URL without credentials or a fragment")
    return value


def paths(root, platform):
    if platform == "darwin":
        if root.suffix != ".app" or (root.parent / "libchrome_dll.dylib").exists():
            raise ValueError("Provide a self-contained macOS release bundle, separate from the Chromium build output")
        return (
            root / "Contents/MacOS/Aven",
            root / "Contents/Helpers/aven-updater",
            root / "Contents/Resources/AvenUpdate.json",
        )
    if platform == "windows":
        return root / "Aven.exe", root / "aven-updater.exe", root / "AvenUpdate.json"
    return root / "aven", root / "aven-updater", root / "AvenUpdate.json"


def configure(args):
    root = args.root.resolve(strict=True)
    executable, helper, config = paths(root, args.os)
    if not executable.is_file():
        raise ValueError("The release installation is missing the browser executable")
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", args.version) or any(
        int(part) > 0xFFFFFFFF for part in args.version.split(".")
    ):
        raise ValueError("Use a numeric major.minor.patch version")
    if args.os == "darwin":
        with (root / "Contents/Info.plist").open("rb") as stream:
            if plistlib.load(stream).get("CFBundleShortVersionString") != args.version:
                raise ValueError("The macOS bundle version must match the update version")
    key = base64.b64decode(args.public_key, validate=True)
    if len(key) != 32:
        raise ValueError("The release public key must be a base64 Ed25519 public key")
    settings = {"version": args.version, "feed": https(args.feed), "publicKey": args.public_key}
    with tempfile.TemporaryDirectory(prefix="aven-updater-build-") as directory:
        binary = Path(directory) / helper.name
        subprocess.run(
            ["go", "build", "-trimpath", "-o", str(binary), "."],
            cwd=ROOT / "updater",
            env={**os.environ, "GOOS": args.os, "GOARCH": args.arch, "CGO_ENABLED": "0", "GOTOOLCHAIN": "local"},
            check=True,
        )
        helper.parent.mkdir(parents=True, exist_ok=True)
        config.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(binary, helper)
        config.write_text(json.dumps(settings, indent=2) + "\n", encoding="utf-8")


def pack(args):
    root = args.root.resolve(strict=True)
    output = args.output.resolve()
    address = https(args.url)
    if output.is_relative_to(root):
        raise ValueError("Keep the update archive outside the installation")
    executable, helper, config = paths(root, args.os)
    if not all(path.is_file() for path in (executable, helper, config)):
        raise ValueError("Configure the release installation before packaging")
    if args.os == "darwin":
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(root)], check=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, prefix=".aven-artifact-", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            with tarfile.open(fileobj=stream, mode="w:gz", compresslevel=6) as archive:
                for entry in sorted(root.rglob("*")):
                    name = entry.relative_to(root).as_posix()
                    if (
                        "\\" in name
                        or ":" in name
                        or (args.os == "windows" and any(part.endswith((".", " ")) for part in name.split("/")))
                    ):
                        raise ValueError(f"Unsupported archive path {name!r}")
                    info = archive.gettarinfo(entry, arcname=name)
                    if info is None:
                        raise ValueError(f"Unsupported release file {name!r}")
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    if info.issym():
                        if (
                            args.os == "windows"
                            or Path(info.linkname).is_absolute()
                            or not entry.resolve(strict=True).is_relative_to(root)
                        ):
                            raise ValueError(f"Unsupported release symlink {name!r}")
                        archive.addfile(info)
                    elif info.isdir():
                        archive.addfile(info)
                    elif info.isfile() or info.islnk():
                        info.type = tarfile.REGTYPE
                        info.linkname = ""
                        info.size = entry.stat().st_size
                        with entry.open("rb") as source:
                            archive.addfile(info, source)
                    else:
                        raise ValueError(f"Unsupported release file {name!r}")
            stream.close()
            size = temporary.stat().st_size
            if size > 4 << 30:
                raise ValueError("The archive exceeds the updater’s download limit")
            with temporary.open("rb") as source:
                digest = hashlib.file_digest(source, "sha256").hexdigest()
            os.replace(temporary, output)
        finally:
            temporary.unlink(missing_ok=True)
    print(json.dumps({"os": args.os, "arch": args.arch, "url": address, "size": size, "sha256": digest}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("configure", "pack"):
        sub = commands.add_parser(command)
        sub.add_argument("--root", type=Path, required=True)
        sub.add_argument("--os", choices=PLATFORMS, required=True)
        sub.add_argument("--arch", choices=ARCHITECTURES, required=True)
        if command == "configure":
            sub.add_argument("--version", required=True)
            sub.add_argument("--feed", required=True)
            sub.add_argument("--public-key", required=True)
        else:
            sub.add_argument("--url", required=True)
            sub.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        (configure if args.command == "configure" else pack)(args)
    except (OSError, ValueError, subprocess.CalledProcessError, tarfile.TarError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
