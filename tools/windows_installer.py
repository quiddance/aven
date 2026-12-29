"""Build an unsigned x64 WPF setup with a hash-bound ZIP overlay. No NuGet restore."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZipFile

HERE = Path(__file__).resolve().parents[1] / "platforms/windows/Installer"
ASSETS = HERE.parent / "Assets"
TERMS = ("WindowsAppSDK-LICENSE.txt", "WindowsML-LICENSE.txt", "WebView2-LICENSE.txt")


def compiler():
    dotnet = os.environ.get("DOTNET_HOST_PATH", "dotnet")
    sdks = subprocess.check_output([dotnet, "--list-sdks"], text=True).splitlines()
    version, root = sdks[-1].split(" [", 1)
    return [dotnet, Path(root.rstrip("]")) / version / "Roslyn/bincore/csc.dll"]


def prepare(source, work):
    # Share file identity guards and Chromium's exact capability list with the
    # development finalizer. No script interpreter is required on the client.
    policy = (HERE.parent / "install_access.ps1").read_text()
    guards = policy.split("Add-Type -TypeDefinition @'\n", 1)[1].split("\n'@", 1)[0]
    capabilities = re.findall(r"'(S-1-15-3-1024-[0-9-]+)'", policy)
    if len(capabilities) != 2:
        raise ValueError("Review Chromium installation capabilities")
    (work / "Access.cs").write_text(guards)
    with ZipFile(source) as payload:
        if {"Setup.ps1", "install_access.ps1"} & set(payload.namelist()):
            raise ValueError("Do not embed standalone setup scripts")
        runtime = payload.read("windows-runtime.json")
        version = json.loads(payload.read("Nightly.json"))["version"]
        if not re.fullmatch(r"20[0-9]{2}\.[0-9]{1,2}\.[0-9]{1,2}", version):
            raise ValueError("Invalid Nightly version")
        terms = "\n\n".join(name + "\n\n" + payload.read(name).decode("utf-8-sig") for name in TERMS)
    (work / "Terms").write_text(terms, encoding="utf-8")
    inventory = []
    for package in json.loads(runtime):
        inventory.append("\t".join(("package", package["package"], package["version"], package["sha256"])))
        inventory.extend("\t".join(("file", path, entry, digest)) for path, (entry, digest) in package["files"].items())
    (work / "Inventory").write_text("\n".join(inventory), encoding="utf-8")
    sha = hashlib.sha256()
    with source.open("rb") as file:
        while chunk := file.read(1024 * 1024):
            sha.update(chunk)
    digest = sha.hexdigest()
    config = [
        version,
        str(source.stat().st_size),
        digest,
        hashlib.sha256(runtime).hexdigest(),
        hashlib.sha256(runtime + terms.encode()).hexdigest(),
        *capabilities,
    ]
    (work / "Config").write_text("\n".join(config), encoding="utf-8")


def build(source, output):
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
        prepare(source, work)
        subprocess.run(
            [
                *compiler(),
                "-nologo",
                "-nostdlib+",
                "-langversion:7.3",
                "-deterministic+",
                "-optimize+",
                "-target:winexe",
                "-platform:x64",
                "-warnaserror+",
                "-out:Setup.exe",
                f"-win32manifest:{HERE / 'app.manifest'}",
                f"-win32icon:{ASSETS / 'AvenIcons/cobalt.ico'}",
                f"-resource:{ASSETS / 'AvenIcons/cobalt.png'},Logo",
                f"-resource:{HERE / 'Setup.xaml'},View",
                "-resource:Config,Config",
                "-resource:Terms,Terms",
                "-resource:Inventory,Inventory",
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
    build(*map(Path, sys.argv[1:]))
