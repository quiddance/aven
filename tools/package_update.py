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


def check_linux_vault(root, arch):
    receipt = json.loads((root / "aven-vault-runtime.json").read_text(encoding="utf-8"))
    if receipt.get("architecture") != {"amd64": "x64", "arm64": "arm64"}[arch]:
        raise ValueError("The private Space runtime architecture does not match the release")
    sdk = json.loads((root / "custos-linux.json").read_text(encoding="utf-8"))
    if (
        receipt.get("securityCore") != "custos"
        or receipt.get("abi") != 1
        or sdk.get("abi") != 1
        or sdk.get("sqlite") is not True
        or sdk.get("hardware") != "tpm2-tss"
        or sdk.get("architecture") != receipt["architecture"]
    ):
        raise ValueError("Missing architecture-matched custos SDK receipt")
    if sdk.get("files", {}).get("custos-owner") != receipt.get("files", {}).get("custos-owner"):
        raise ValueError("SDK owner checksum does not match release runtime")
    machine = {"amd64": 62, "arm64": 183}[arch]
    for name in ("custos-owner", "gocryptfs"):
        path = root / name
        if path.is_symlink() or not path.is_file() or not path.stat().st_mode & 0o111:
            raise ValueError(f"Missing regular executable for private Spaces: {name}")
        data = path.read_bytes()
        if (
            len(data) < 64
            or data[:6] != b"\x7fELF\x02\x01"
            or int.from_bytes(data[18:20], "little") != machine
            or hashlib.sha256(data).hexdigest() != receipt.get("files", {}).get(name)
        ):
            raise ValueError(f"Private Space runtime architecture or checksum mismatch: {name}")
    if not (root / "CustosVault-LICENSE.txt").read_text(encoding="utf-8").strip():
        raise ValueError("The private Space runtime license notices are missing")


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


def windows_updater_source(directory, arch):
    # Go links .syso files from the package directory. Keep the target-specific
    # resource in this build only, including during concurrent cross-builds.
    source = shutil.copytree(ROOT / "updater", directory / "updater", ignore=shutil.ignore_patterns("*.syso"))
    machine = {"arm64": "ARM64", "amd64": "X64"}[arch]
    # Resource 1 (RT_MANIFEST) declares that the helper runs as the browser user.
    (source / "helper.rc").write_text('1 24 "aven-updater.exe.manifest"\n', encoding="ascii")
    subprocess.run(["llvm-rc", "/no-preprocess", "/FO", "helper.res", "helper.rc"], cwd=source, check=True)
    subprocess.run(
        ["llvm-cvtres", f"/MACHINE:{machine}", "/TIMESTAMP:0", "/OUT:helper.syso", "helper.res"],
        cwd=source,
        check=True,
    )
    return source


def windows_updater_notices():
    licenses = ROOT / "network/vpn/licenses"
    return (
        "Aven Windows updater\n\nGo runtime and standard library, golang.org/x/sys v0.29.0\n\n"
        + (licenses / "x-sys-LICENSE").read_text(encoding="utf-8")
        + "\n"
        + (licenses / "x-sys-PATENTS").read_text(encoding="utf-8")
    )


def stage_mac_installer(helper, info):
    """Package the background installer separately so Launch Services owns its lifetime."""
    installer = helper.parent / "Aven Installer.app" / "Contents"
    (installer / "MacOS").mkdir(parents=True, exist_ok=True)
    shutil.copy2(helper, installer / "MacOS" / helper.name)
    metadata = {
        "CFBundleExecutable": helper.name,
        "CFBundleIdentifier": info["CFBundleIdentifier"] + ".installer",
        "CFBundlePackageType": "APPL",
        "CFBundleName": "Aven Installer",
        "CFBundleVersion": info["CFBundleVersion"],
        "CFBundleShortVersionString": info["CFBundleShortVersionString"],
        "LSBackgroundOnly": True,
    }
    (installer / "Info.plist").write_bytes(plistlib.dumps(metadata))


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
            info = plistlib.load(stream)
            if info.get("CFBundleShortVersionString") != args.version:
                raise ValueError("The macOS bundle version must match the update version")
    key = base64.b64decode(args.public_key, validate=True)
    if len(key) != 32:
        raise ValueError("The release public key must be a base64 Ed25519 public key")
    settings = {"version": args.version, "feed": https(args.feed), "publicKey": args.public_key}
    with tempfile.TemporaryDirectory(prefix="aven-updater-build-") as directory:
        binary = Path(directory) / helper.name
        subprocess.run(
            ["go", "build", "-trimpath", "-o", str(binary), "."],
            cwd=windows_updater_source(binary.parent, args.arch) if args.os == "windows" else ROOT / "updater",
            env={**os.environ, "GOOS": args.os, "GOARCH": args.arch, "CGO_ENABLED": "0", "GOTOOLCHAIN": "local"},
            check=True,
        )
        helper.parent.mkdir(parents=True, exist_ok=True)
        config.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(binary, helper)
        if args.os == "windows":
            (root / "AvenUpdaterNotices.txt").write_text(windows_updater_notices(), encoding="utf-8")
        if args.os == "darwin":
            stage_mac_installer(helper, info)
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
    entries = sorted(root.rglob("*"))
    if args.os == "windows":
        pattern = (ROOT / "updater/windows_browser_data.regex").read_text(encoding="utf-8").strip()
        browser_data = re.compile(pattern)
        if any(browser_data.fullmatch(path.name) for path in entries):
            raise ValueError("Remove browser data from the Windows installation before packaging")
        notice = root / "AvenUpdaterNotices.txt"
        if (
            notice.is_symlink()
            or not notice.is_file()
            or notice.read_text(encoding="utf-8") != windows_updater_notices()
        ):
            raise ValueError("Missing or changed AvenUpdaterNotices.txt. Reconfigure the Windows release.")
    if args.os == "linux":
        check_linux_vault(root, args.arch)
    if args.os == "darwin":
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(root)], check=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, prefix=".aven-artifact-", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            with tarfile.open(fileobj=stream, mode="w:gz", compresslevel=6) as archive:
                for entry in entries:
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
