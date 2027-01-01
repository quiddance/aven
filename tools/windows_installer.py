"""Build an unsigned Windows WPF setup with a hash-bound ZIP overlay. No NuGet restore."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from datetime import date
from pathlib import Path
from zipfile import ZipFile

HERE = Path(__file__).resolve().parents[1] / "platforms/windows/Installer"
ASSETS = HERE.parent / "Assets"
TERMS = ("WindowsAppSDK-LICENSE.txt", "WebView2-LICENSE.txt", "Aven-LICENSE.txt")
# Exact public inventory of the reviewed win-x64 runtime. Distribution checks
# independently compare it to the hashes of the files staged by the SDK.
RUNTIME_SHA256 = "74378995b74053153bb75352f4b7e3374095c54487f760f7d612a66c474fe796"
ARM64_RUNTIME_SHA256 = "0fc2996985509ba9137bc6e8822d83d7c25ff7c49ae09f94b56b20347d5eac8e"
REQUIRED = (
    "Aven.exe",
    "chrome.dll",
    "AvenWinUI.dll",
    "Aven-NOTICE.txt",
    "WindowsAppSDK-NOTICE.txt",
    "WebView2-NOTICE.txt",
)


def compiler():
    dotnet = os.environ.get("DOTNET_HOST_PATH", "dotnet")
    sdks = subprocess.check_output([dotnet, "--list-sdks"], text=True).splitlines()
    version, root = sdks[-1].split(" [", 1)
    return [dotnet, Path(root.rstrip("]")) / version / "Roslyn/bincore/csc.dll"]


def identity(payload, channel, arch):
    if arch != "x64" and (arch != "arm64" or channel != "nightly"):
        raise ValueError("Unsupported Windows setup target")
    if channel not in ("stable", "nightly"):
        raise ValueError("Unknown channel")
    manifests = {n for n in payload.namelist() if n.casefold() in {"stable.json", "nightly.json"}}
    expected = channel.title() + ".json"
    if manifests != {expected}:
        raise ValueError("Expected one matching channel manifest")
    metadata = json.loads(payload.read(expected))
    if (metadata.get("channel"), metadata.get("os"), metadata.get("arch")) != (
        channel,
        "windows",
        arch,
    ) or metadata.get("signed") is not False:
        raise ValueError("Expected matching unsigned Windows payload")
    version = metadata["version"]
    if not isinstance(version, str) or not re.fullmatch(
        r"(?:0|[1-9][0-9]{0,8})(?:[.](?:0|[1-9][0-9]{0,8})){2}", version
    ):
        raise ValueError("Expected a three-part version")
    if channel == "nightly":
        day = date(*map(int, version.split(".")))
        if not 2000 <= day.year <= 2099:
            raise ValueError("Invalid Nightly version")
    return version


def sha256(stream):
    digest = hashlib.sha256()
    while chunk := stream.read(1024 * 1024):
        digest.update(chunk)
    return digest.hexdigest()


def verify_runtime(payload, arch):
    expected = ARM64_RUNTIME_SHA256 if arch == "arm64" else RUNTIME_SHA256
    inventory = payload.read("windows-runtime.json")
    if hashlib.sha256(inventory).hexdigest() != expected:
        raise ValueError("Unreviewed Windows runtime inventory")
    for package in json.loads(inventory):
        for name, (_, digest) in package["files"].items():
            with payload.open(name) as stream:
                if sha256(stream) != digest:
                    raise ValueError(f"Changed Windows component {name}")


def prepare(source, work, channel, arch="x64"):
    # Share file identity guards and Chromium's exact capability list with the
    # development finalizer. No script interpreter is required on the client.
    policy = (HERE.parent / "install_access.ps1").read_text()
    guards = policy.split("Add-Type -TypeDefinition @'\n", 1)[1].split("\n'@", 1)[0]
    capabilities = re.findall(r"'(S-1-15-3-1024-[0-9-]+)'", policy)
    if len(capabilities) != 2:
        raise ValueError("Review Chromium installation capabilities")
    (work / "Access.cs").write_text(guards)
    with ZipFile(source) as payload:
        names = [name.casefold() for name in payload.namelist()]
        if len(names) != len(set(names)) or any(
            name.endswith(".ps1")
            or name
            in {
                "uninstall.exe",
                "windowsml-license.txt",
                "installation-terms.txt",
                ".aven-stable-files",
                ".aven-nightly-files",
            }
            for name in names
        ):
            raise ValueError("Invalid or duplicate setup files")
        version = identity(payload, channel, arch)
        for item in REQUIRED:
            if not payload.getinfo(item).file_size:
                raise ValueError(f"Missing {item}")
        verify_runtime(payload, arch)
        agreement = (HERE / "Agreement.txt").read_text(encoding="utf-8")
        terms = [agreement, *(name + "\n\n" + payload.read(name).decode("utf-8-sig") for name in TERMS)]
    (work / "Terms").write_bytes("\n\n".join(terms).encode("utf-8"))
    manifest = (HERE / "app.manifest").read_text()
    if arch == "arm64":
        manifest = manifest.replace('processorArchitecture="amd64"', 'processorArchitecture="arm64"')
    if channel == "stable":
        manifest = manifest.replace("Quiddance.Aven.Nightly.Setup", "Quiddance.Aven.Setup")
    (work / "app.manifest").write_text(manifest)
    with source.open("rb") as file:
        digest = sha256(file)
    config = [version, str(source.stat().st_size), digest, channel, *capabilities]
    (work / "Config").write_text("\n".join(config), encoding="utf-8")


def build(source, output, channel, arch="x64"):
    refs = Path(
        os.environ.get(
            "AVEN_NET48", r"C:\Program Files (x86)\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8"
        )
    )
    libraries = (
        "mscorlib",
        "System",
        "System.Core",
        "System.Xml",
        "System.Xaml",
        "System.Runtime.Serialization",
        "System.IO.Compression",
        "WindowsBase",
        "PresentationCore",
        "PresentationFramework",
        "Microsoft.CSharp",
    )
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        prepare(source, work, channel, arch)
        subprocess.run(
            [
                *compiler(),
                "-nologo",
                "-nostdlib+",
                "-langversion:7.3",
                "-deterministic+",
                "-optimize+",
                "-target:winexe",
                f"-platform:{arch}",
                *(["-define:AVEN_ARM64"] if arch == "arm64" else []),
                "-warnaserror+",
                "-out:Setup.exe",
                "-win32manifest:app.manifest",
                f"-win32icon:{ASSETS / 'AvenIcons/cobalt.ico'}",
                f"-resource:{ASSETS / 'AvenIcons/cobalt.png'},Logo",
                f"-resource:{HERE / 'Setup.xaml'},View",
                "-resource:Config,Config",
                "-resource:Terms,Terms",
                *(f"-r:{refs / (lib + '.dll')}" for lib in libraries),
                "Access.cs",
                *sorted(HERE.glob("*.cs")),
            ],
            cwd=work,
            check=True,
        )
        with output.open("xb") as dest:
            for part in (work / "Setup.exe", source):
                with part.open("rb") as file:
                    shutil.copyfileobj(file, dest, 1024 * 1024)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--channel", choices=("nightly", "stable"), required=True)
    parser.add_argument("--arch", choices=("x64", "arm64"), default="x64")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.source, args.output, args.channel, args.arch)
