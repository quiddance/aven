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
WINDOWS_LIBRARIES = (
    "chrome.dll",
    "chrome_elf.dll",
    "d3dcompiler_47.dll",
    "AvenWinUI.dll",
    "AvenCoreDesktopBridge.dll",
    "swiftCore.dll",
    "FoundationNetworking.dll",
    "FoundationXML.dll",
    "aven_adblock.dll",
    "custos.dll",
)
# Verbatim license and attribution from Microsoft.WindowsAppSDK 2.6.5.
WINDOWS_SDK_NOTICES = {
    "WindowsAppSDK-LICENSE.txt": "5b11e6347756e40fe0274bc08c97f89201b94f0d50181a09a00f1f4740840501",
    "WindowsAppSDK-NOTICE.txt": "572b43d41dea717dae7dc5de69acb20a74df025e8f5a3c0aa6f7bca02615e23c",
}
WINDOWS_NOTICES = (
    "Aven-LICENSE.txt",
    "Aven-NOTICE.txt",
    "AvenIcons-LICENSE.txt",
    "Arc-Import-LICENSE.txt",
    "ContentBlockingNotices.txt",
    "ContentBlockingEngine-LICENSE.txt",
    "ZenInternetStyles-LICENSE.txt",
)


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


def update_settings(version, feed, public_key):
    if not all(isinstance(value, str) for value in (version, feed, public_key)):
        raise ValueError("The update configuration requires a version, feed and public key")
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version) or any(
        int(part) > 0xFFFFFFFF for part in version.split(".")
    ):
        raise ValueError("Use a numeric major.minor.patch version")
    if len(base64.b64decode(public_key, validate=True)) != 32:
        raise ValueError("The release public key must be a base64 Ed25519 public key")
    return {"version": version, "feed": https(feed), "publicKey": public_key}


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


def check_windows_image(path, machine):
    """Read only the DOS, COFF and PE32+ identifiers, even for a large chrome.dll."""
    with path.open("rb") as source:
        dos = source.read(64)
        offset = int.from_bytes(dos[60:64], "little")
        if len(dos) != 64 or dos[:2] != b"MZ" or offset < 64:
            raise ValueError(f"Invalid Windows image: {path.name}")
        source.seek(offset)
        header = source.read(26)
    sections = int.from_bytes(header[6:8], "little")
    optional_size = int.from_bytes(header[20:22], "little")
    flags = int.from_bytes(header[22:24], "little")
    if (
        len(header) != 26
        or header[:4] != b"PE\0\0"
        or int.from_bytes(header[4:6], "little") != machine
        or not sections
        or optional_size < 112
        or offset + 24 + optional_size + 40 * sections > path.stat().st_size
        or header[24:26] != b"\x0b\x02"
        or not flags & 0x0002  # IMAGE_FILE_EXECUTABLE_IMAGE
        or bool(flags & 0x2000) != (path.suffix.lower() == ".dll")
    ):
        raise ValueError(f"Windows architecture or image type mismatch: {path.name}")


def check_windows_data(entries):
    pattern = (ROOT / "updater/windows_browser_data.regex").read_text(encoding="utf-8").strip()
    browser_data = re.compile(pattern)
    if any(browser_data.fullmatch(path.name) for path in entries):
        raise ValueError("Remove browser data from the Windows installation before packaging")


def check_windows_runtime(root, arch, entries, *, nightly=False):
    if __package__:
        from . import windows_custos
    else:
        import windows_custos

    entries = list(entries)
    for path in entries:
        if path.is_symlink():
            raise ValueError(f"Unsupported release symlink: {path.relative_to(root)}")
        if "widevine" in path.name.lower() and (path.is_dir() or path.suffix.lower() == ".dll"):
            raise ValueError(f"Widevine must be excluded from the release: {path.relative_to(root)}")

    def required(path):
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f"Missing or empty Windows release file: {path.relative_to(root)}")
        return path

    sdk_arch = "x64" if arch == "amd64" else arch
    _, machine = windows_custos.TARGETS[sdk_arch]
    executable, helper, config = paths(root, "windows")
    for path in (executable, *(root / name for name in WINDOWS_LIBRARIES)):
        check_windows_image(required(path), machine)
    if nightly:
        check_aven_notices(root, "windows")
        check_windows_data(entries)
        if any(
            path.name.casefold() in {helper.name, config.name.casefold(), "register_browser.ps1"} for path in entries
        ):
            raise ValueError("Unsigned Windows Nightly must not include the updater or stable registration helper")
        check_windows_image(required(root / "AvenDownloadRepositoryBridge.dll"), machine)
    else:
        check_windows_image(required(helper), machine)
        if required(config).stat().st_size > 8192:  # updater/feed.go readConfig
            raise ValueError("AvenUpdate.json exceeds the updater's configuration limit")
        settings = json.loads(config.read_text(encoding="utf-8"))
        if not isinstance(settings, dict):
            raise ValueError("Expected an object in AvenUpdate.json")
        update_settings(settings.get("version"), settings.get("feed"), settings.get("publicKey"))
    required(root / "icudtl.dat")
    required(root / "resources.pak")
    required(root / "AvenIcons.ttf")
    if not any(path.is_file() and path.stat().st_size for path in (root / "locales").glob("*.pak")):
        raise ValueError("Missing Windows Chromium locale packs")
    for name in WINDOWS_NOTICES:
        if not required(root / name).read_bytes().strip():
            raise ValueError(f"Empty Windows notice: {name}")

    for name, expected in WINDOWS_SDK_NOTICES.items():
        if windows_custos.digest(required(root / name)) != expected:
            raise ValueError(f"Windows App SDK notice differs from the reviewed package: {name}")
    if (root / "ContentBlockingNotices.txt").read_bytes() != (
        ROOT / "chromium/adblock/THIRD_PARTY_NOTICES.txt"
    ).read_bytes():
        raise ValueError("Stale ContentBlockingNotices.txt")
    if __package__:
        from . import windows_vault
    else:
        import windows_vault
    windows_vault.check_distribution(root, sdk_arch)

    sdk = root / "Custos"
    receipt = json.loads(required(sdk / "receipt.json").read_text(encoding="utf-8"))
    windows_custos.validate_qualification(receipt, sdk_arch)
    files = receipt["files"]
    if windows_custos.digest(root / "custos.dll") != files.get("bin/custos.dll"):
        raise ValueError("Windows custos.dll differs from its qualified SDK receipt")
    # Match by package-relative name. Never open a path supplied by the receipt.
    notices = {name for name in files if name.startswith("licenses/")}
    notices.update(name for name in windows_custos.SOURCES if name.startswith("licenses/"))
    for path in (sdk / "licenses").rglob("*"):
        if not path.is_file():
            continue
        name = path.relative_to(sdk).as_posix()
        if windows_custos.digest(required(path)) != files.get(name):
            raise ValueError(f"Windows Custos notice differs from its receipt: {name}")
        notices.remove(name)
    if notices:
        raise ValueError(f"Missing Windows Custos notice: {min(notices)}")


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
        "Aven Windows updater\n\nGo runtime and standard library, golang.org/x/sys v0.51.0\n\n"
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
    settings = update_settings(args.version, args.feed, args.public_key)
    if args.os == "darwin":
        with (root / "Contents/Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
            if info.get("CFBundleShortVersionString") != args.version:
                raise ValueError("The macOS bundle version must match the update version")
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


def check_aven_notices(root, platform):
    terms = root / "Contents/Resources/Libraries" if platform == "darwin" else root
    for name in ("LICENSE", "NOTICE"):
        document = terms / f"Aven-{name}.txt"
        if document.is_symlink() or not document.is_file() or document.read_bytes() != (ROOT / name).read_bytes():
            raise ValueError(f"Missing or changed {document.name}")


def pack(args):
    root = args.root.resolve(strict=True)
    output = args.output.resolve()
    address = https(args.url)
    if output.is_relative_to(root):
        raise ValueError("Keep the update archive outside the installation")
    executable, helper, config = paths(root, args.os)
    if not all(path.is_file() for path in (executable, helper, config)):
        raise ValueError("Configure the release installation before packaging")
    check_aven_notices(root, args.os)
    entries = sorted(root.rglob("*"))
    if args.os == "windows":
        check_windows_data(entries)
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
    if args.os == "windows":
        check_windows_runtime(root, args.arch, entries)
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
            checksum = hashlib.sha256()
            with temporary.open("rb") as source:
                while chunk := source.read(1024 * 1024):
                    checksum.update(chunk)
            digest = checksum.hexdigest()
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
