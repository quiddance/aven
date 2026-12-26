"""Build, verify and stage the SQLite-enabled Windows custos package."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

TARGETS = {"arm64": ("aarch64-pc-windows-msvc", 0xAA64), "x64": ("x86_64-pc-windows-msvc", 0x8664)}
SOURCES = {
    "include/custos.h": "include/custos.h",
    "include/custos_windows_client.h": "windows/include/custos_windows_client.h",
    "include/custos_windows_native.h": "windows/include/custos_windows_native.h",
    "include/custos_windows_names.h": "windows/include/custos_windows_names.h",
    "include/custos_windows_provider.h": "windows/include/custos_windows_provider.h",
    "include/custos_windows_files.h": "windows/include/custos_windows_files.h",
    "include/custos_windows_storage.h": "windows/include/custos_windows_storage.h",
    "include/custos_windows_hardware.h": "windows/include/custos_windows_hardware.h",
    "src/custos_windows_client.cc": "windows/src/custos_windows_client.cc",
    "src/custos_windows_storage.cc": "windows/src/custos_windows_storage.cc",
    "src/custos_windows_hardware.cc": "windows/src/custos_windows_hardware.cc",
    "licenses/LICENSE-MIT": "LICENSE-MIT",
    "licenses/LICENSE-APACHE": "LICENSE-APACHE",
    "licenses/THIRD_PARTY.md": "THIRD_PARTY.md",
    "metadata/Cargo.toml": "Cargo.toml",
    "metadata/Cargo.lock": "Cargo.lock",
}
SQLITE_SMOKE = r"""
#include "custos.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#if defined(NDEBUG)
#error SQLite qualification requires active assertions.
#endif
int main(int argc, char** argv) {
  assert(argc == 2);
  assert(custos_abi_version() == 1);
  assert(custos_has_sqlite() == 1);
  CustosJournal* journal = NULL;
  CustosBuffer out = {0};
  assert(custos_journal_open((const uint8_t*)argv[1], strlen(argv[1]),
                                  &journal) == CUSTOS_OK);
  assert(custos_journal_read(journal, 0, &out) == CUSTOS_NOT_FOUND);
  custos_journal_free(journal);
  journal = NULL;
  assert(custos_journal_open((const uint8_t*)argv[1], strlen(argv[1]),
                                  &journal) == CUSTOS_OK);
  assert(custos_journal_read(journal, 1, &out) == CUSTOS_NOT_FOUND);
  custos_journal_free(journal);
  puts("abi=1 sqlite=1 journal_create_reopen=passed");
  return 0;
}
"""


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fingerprint(sdk: Path) -> dict[str, str]:
    paths = [
        sdk / name
        for name in (
            "Cargo.toml",
            "Cargo.lock",
            "README.md",
            "examples/c_smoke.c",
            "examples/hardware_smoke.c",
            *SOURCES.values(),
        )
    ]
    paths.extend((sdk / "src").rglob("*.rs"))
    if (sdk / "build.rs").exists():
        paths.append(sdk / "build.rs")
    if any(path.is_symlink() or not path.is_file() for path in paths):
        raise ValueError("SDK sources must be regular files")
    return {path.relative_to(sdk).as_posix(): digest(path) for path in sorted(set(paths))}


def pe_metadata(path: Path) -> dict:
    """Read public PE imports/exports, without loading the library."""
    data = path.read_bytes()
    try:
        pe = struct.unpack_from("<I", data, 0x3C)[0]
        if data[:2] != b"MZ" or data[pe : pe + 4] != b"PE\0\0":
            raise ValueError("Invalid PE signature")
        machine, count = struct.unpack_from("<HH", data, pe + 4)
        if not struct.unpack_from("<H", data, pe + 22)[0] & 0x2000:
            raise ValueError("Expected a PE DLL")
        optional_size = struct.unpack_from("<H", data, pe + 20)[0]
        optional = pe + 24
        if struct.unpack_from("<H", data, optional)[0] != 0x20B:
            raise ValueError("Expected a 64-bit PE library")
        sections = optional + optional_size

        def offset(rva: int) -> int:
            for index in range(count):
                size, address, raw_size, raw = struct.unpack_from("<IIII", data, sections + index * 40 + 8)
                if address <= rva < address + max(size, raw_size):
                    result = raw + rva - address
                    if result < len(data) and rva - address < raw_size:
                        return result
            raise ValueError("PE export address is outside file-backed sections")

        export_rva, _ = struct.unpack_from("<II", data, optional + 112)
        export = offset(export_rva)
        name_count = struct.unpack_from("<I", data, export + 24)[0]
        names_rva = struct.unpack_from("<I", data, export + 32)[0]
        if name_count > 4096:
            raise ValueError("Unexpected PE export count")
        names = offset(names_rva)
        exported = set()
        for index in range(name_count):
            start = offset(struct.unpack_from("<I", data, names + index * 4)[0])
            exported.add(data[start : data.index(b"\0", start)].decode("ascii"))
        imports = set()
        import_rva, _ = struct.unpack_from("<II", data, optional + 120)
        if import_rva:
            descriptor = offset(import_rva)
            for index in range(256):
                fields = struct.unpack_from("<IIIII", data, descriptor + index * 20)
                if not any(fields):
                    break
                start = offset(fields[3])
                imports.add(data[start : data.index(b"\0", start)].decode("ascii"))
            else:
                raise ValueError("Unexpected PE import count")
        return {"machine": machine, "exports": sorted(exported), "imports": sorted(imports)}
    except (IndexError, struct.error, UnicodeError) as error:
        raise ValueError("Malformed PE export table") from error


def independent_copy(source: Path, destination: Path) -> None:
    if destination.exists() and source.samefile(destination):
        raise ValueError(f"Source and destination alias: {destination}")
    if destination.is_symlink():
        raise ValueError(f"Refusing symbolic-link destination: {destination}")
    if destination.is_file() and destination.stat().st_nlink == 1 and digest(source) == digest(destination):
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=destination.parent, delete=False) as stream:
        temporary = Path(stream.name)
    try:
        shutil.copyfile(source, temporary)
        os.replace(temporary, destination)
    finally:
        temporary.unlink(missing_ok=True)


def detach_cargo_outputs(release: Path) -> None:
    for name in (
        "custos.dll",
        "custos.dll.lib",
        "custos.dll.exp",
        "custos.pdb",
        "custos.lib",
        "libcustos.rlib",
    ):
        path = release / name
        if path.is_symlink():
            raise ValueError(f"Mutable build output is a symbolic link: {path}")
        if not path.exists():
            continue
        peer = release / "deps" / name
        if path.stat().st_nlink != 1:
            # Cargo publishes its own top-level artifacts as links to deps/.
            if path.stat().st_nlink != 2 or peer.is_symlink() or not peer.exists() or not path.samefile(peer):
                raise ValueError(f"Mutable build output has unknown links: {path}")
            with tempfile.NamedTemporaryFile(dir=release, delete=False) as stream:
                temporary = Path(stream.name)
            try:
                shutil.copyfile(path, temporary)
                os.replace(temporary, path)
            finally:
                temporary.unlink(missing_ok=True)
        if path.stat().st_nlink != 1 or (peer.exists() and peer.stat().st_nlink != 1):
            raise ValueError(f"Mutable build output is not independent: {path}")


def verified_files(package: Path) -> dict:
    receipt = json.loads((package / "receipt.json").read_text(encoding="utf-8"))
    entries = list(package.rglob("*"))
    if any(path.is_symlink() for path in entries):
        raise ValueError("Package contains symbolic links")
    actual = {path.relative_to(package).as_posix() for path in entries if path.is_file()}
    if actual != set(receipt["files"]) | {"receipt.json"}:
        raise ValueError("Package file membership changed")
    for name, expected in receipt["files"].items():
        if digest(package / name) != expected:
            raise ValueError(f"Package file hash changed: {name}")
    return receipt


def validate_qualification(receipt: dict, arch: str) -> None:
    """Check the build evidence shared by the SDK package and staged runtime."""
    results = {"schema": 1, "abi": 1, "sqlite": 1, "c_abi_exit": 0, "hardware_c_abi_exit": 0, "sqlite_exit": 0}
    if (
        not isinstance(receipt, dict)
        or receipt.get("target") != TARGETS[arch][0]
        or any(type(receipt.get(key)) is not int or receipt[key] != expected for key, expected in results.items())
        or not isinstance(receipt.get("files"), dict)
        or not isinstance(receipt.get("source_before"), dict)
        or not receipt["source_before"]
        or receipt["source_before"] != receipt.get("source_after")
        or receipt.get("package_source_before") != receipt.get("package_source_after")
    ):
        raise ValueError("Custos receipt lacks matching ABI1/SQLite/runtime/source qualification")


def validate(package: Path, arch: str, *, native_sources: bool = True) -> dict:
    receipt = verified_files(package)
    validate_qualification(receipt, arch)
    sources = {name: path for name, path in SOURCES.items() if native_sources or not path.startswith("windows/")}
    if not ({"bin/custos.dll", *sources} <= receipt["files"].keys()):
        raise ValueError("Package is missing its SDK headers, adapter or notices")
    pe = pe_metadata(package / "bin/custos.dll")
    expected = set(re.findall(r"\b(custos_\w+)\s*\(", (package / "include/custos.h").read_text()))
    if pe["machine"] != TARGETS[arch][1] or not expected or not expected <= set(pe["exports"]):
        raise ValueError("DLL architecture or public ABI exports do not match the header")
    if pe != receipt["pe"]:
        raise ValueError("DLL public PE metadata changed")
    manifest = (package / "metadata/Cargo.toml").read_text(encoding="utf-8")
    if receipt["version"] != re.search(r'^version = "([^"]+)"', manifest, re.M)[1]:
        raise ValueError("Package version differs from the SDK manifest")
    snapshot = receipt.get("package_source_after", receipt["source_after"])
    for name, source in sources.items():
        if receipt["files"][name] != snapshot[source]:
            raise ValueError(f"Packaged SDK source differs from its build input: {source}")
    rust_sources = {name: value for name, value in receipt["source_after"].items() if not name.startswith("windows/")}
    if {name: value for name, value in snapshot.items() if not name.startswith("windows/")} != rust_sources:
        raise ValueError("Packaged Rust inputs differ from their compiled cohort")
    return receipt


def publish(pending: Path, package: Path, arch: str) -> None:
    validate(pending, arch)
    previous = package.with_name("package.previous")
    if previous.exists():
        raise ValueError("Previous package transaction needs review before publication")
    if package.exists():
        verified_files(package)  # Previous package may predate newly added adapter inputs.
        package.rename(previous)
    try:
        pending.rename(package)
    except OSError:
        if previous.exists():
            previous.rename(package)
        raise
    # Keep one prior cohort until the successor's integration is qualified.


def write_pending(package: Path, files: dict[str, bytes]) -> None:
    existing = list(package.rglob("*"))
    if any(path.is_symlink() for path in existing):
        raise ValueError("Pending package contains a symbolic link")
    for path in existing:
        if path.is_file():
            name = path.relative_to(package).as_posix()
            if name not in files or path.read_bytes() != files[name]:
                raise ValueError("Pending package differs from this exact build; preserve it for review")
    for name, contents in files.items():
        path = package / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(contents)


def stage(package: Path, arch: str, overlay: Path, output: Path) -> None:
    receipt = validate(package, arch)
    for name in SOURCES:
        if name.startswith(("include/", "src/")):
            independent_copy(package / name, overlay / Path(name).name)
    independent_copy(package / "bin/custos.dll", output / "custos.dll")
    for name in receipt["files"]:
        if name.startswith("licenses/"):
            independent_copy(package / name, output / "Custos" / name)
    independent_copy(package / "receipt.json", output / "Custos/receipt.json")


def repackage(sdk: Path, arch: str, target_dir: Path) -> Path:
    """Refresh native sources without rerunning unchanged Rust qualification."""
    package = target_dir / TARGETS[arch][0] / "package"
    receipt = validate(package, arch, native_sources=False)
    before = fingerprint(sdk)
    rust_sources = {name: value for name, value in receipt["source_after"].items() if not name.startswith("windows/")}
    if {name: value for name, value in before.items() if not name.startswith("windows/")} != rust_sources:
        raise ValueError("Rust inputs changed; rebuild the DLL before packaging")
    files = {name: (package / name).read_bytes() for name in receipt["files"]}
    files.update({name: (sdk / source).read_bytes() for name, source in SOURCES.items()})
    after = fingerprint(sdk)
    if before != after:
        raise ValueError("SDK sources changed during native package refresh")
    receipt.update(
        {
            "rust_qualification_receipt_sha256": digest(package / "receipt.json"),
            "package_source_before": before,
            "package_source_after": after,
            "packaging_tool_sha256": digest(Path(__file__)),
            "files": {name: hashlib.sha256(contents).hexdigest() for name, contents in sorted(files.items())},
        }
    )
    files["receipt.json"] = (json.dumps(receipt, indent=2) + "\n").encode()
    pending = package.with_name("package.pending")
    write_pending(pending, files)
    publish(pending, package, arch)
    return package


def build(sdk: Path, arch: str, target_dir: Path, cargo: Path) -> Path:
    if os.name != "nt" or os.environ.get("VSCMD_ARG_TGT_ARCH") != arch:
        raise ValueError("Build from the matching existing Visual Studio developer environment on Windows")
    target, _ = TARGETS[arch]
    before = fingerprint(sdk)
    tool_before = digest(Path(__file__))
    env = os.environ.copy()
    env["PATH"] = str(cargo.parent) + os.pathsep + env["PATH"]
    rustc = cargo.with_name("rustc.exe")
    env["RUSTC"] = str(rustc)
    release = target_dir / target / "release"
    detach_cargo_outputs(release)
    command = [
        str(cargo),
        "build",
        "--locked",
        "--release",
        "--features",
        "sqlite",
        "--target",
        target,
        "--target-dir",
        str(target_dir),
        "--manifest-path",
        str(sdk / "Cargo.toml"),
    ]
    subprocess.run(command, cwd=sdk, env=env, check=True)
    detach_cargo_outputs(release)
    checks = target_dir / target / "checks"
    checks.mkdir(parents=True, exist_ok=True)
    sqlite_source = checks / "sqlite-smoke.c"
    sqlite_source.write_text(SQLITE_SMOKE, encoding="utf-8")
    for source, name in (
        (sdk / "examples/c_smoke.c", "c-smoke"),
        (sdk / "examples/hardware_smoke.c", "hardware-smoke"),
        (sqlite_source, "sqlite-smoke"),
    ):
        subprocess.run(
            [
                "cl.exe",
                "/nologo",
                "/W4",
                "/WX",
                "/UNDEBUG",
                "/TC",
                f"/I{sdk / 'include'}",
                str(source),
                f"/Fo{checks / (name + '.obj')}",
                f"/Fe{release / (name + '.exe')}",
                "/link",
                f"/LIBPATH:{release}",
                "custos.dll.lib",
            ],
            env=env,
            cwd=checks,
            check=True,
        )
    subprocess.run([release / "c-smoke.exe"], cwd=checks, check=True)
    subprocess.run([release / "hardware-smoke.exe"], cwd=checks, check=True)
    with tempfile.TemporaryDirectory(prefix="custos-", dir=checks) as temporary:
        subprocess.run([release / "sqlite-smoke.exe", str(Path(temporary) / "journal.sqlite")], check=True)
    if before != fingerprint(sdk):
        raise ValueError("SDK sources changed during the build; artifact is not current")
    current_package = target_dir / target / "package"
    package = current_package.with_name("package.pending")
    files = {name: (sdk / source).read_bytes() for name, source in SOURCES.items()}
    files["bin/custos.dll"] = (release / "custos.dll").read_bytes()
    # Cargo metadata supplies the pinned dependency source locations for notices.
    metadata = json.loads(
        subprocess.check_output(
            [
                cargo,
                "metadata",
                "--locked",
                "--format-version=1",
                "--filter-platform",
                target,
                "--manifest-path",
                sdk / "Cargo.toml",
            ],
            env=env,
        )
    )
    for dependency in metadata["packages"]:
        directory = Path(dependency["manifest_path"]).parent
        if directory == sdk:
            continue
        for notice in directory.iterdir():
            if notice.is_file() and notice.name.upper().startswith(("LICENSE", "COPYING", "NOTICE", "COPYRIGHT")):
                name = f"licenses/dependencies/{dependency['name']}-{dependency['version']}/{notice.name}"
                files[name] = notice.read_bytes()
        if dependency["name"] == "libsqlite3-sys":
            # Retain SQLite's public-domain notice, not its implementation.
            sqlite = directory / "sqlite3/sqlite3.c"
            prefix = sqlite.read_text(encoding="utf-8")[:4096]
            notice = re.search(r"/\*\n\*\* 2001 September 15\n.*?\*/", prefix, re.S)
            if not notice or "The author disclaims copyright" not in notice[0]:
                raise ValueError("Bundled SQLite copyright-disclaimer notice was not found")
            files["licenses/SQLite.txt"] = (notice[0] + "\n").encode()
    after = fingerprint(sdk)
    if before != after or digest(Path(__file__)) != tool_before:
        raise ValueError("SDK sources or build recipe changed; artifact is not current")
    manifest = (sdk / "Cargo.toml").read_text(encoding="utf-8")
    receipt = {
        "schema": 1,
        "version": re.search(r'^version = "([^"]+)"', manifest, re.M)[1],
        "target": target,
        "abi": 1,
        "sqlite": 1,
        "c_abi_exit": 0,
        "hardware_c_abi_exit": 0,
        "sqlite_exit": 0,
        "pe": pe_metadata(release / "custos.dll"),
        "source_before": before,
        "source_after": after,
        "command": command,
        "rustc": subprocess.check_output([rustc, "-vV"], env=env, text=True),
        "cargo": subprocess.check_output([cargo, "-V"], env=env, text=True).strip(),
        "compiler": os.environ.get("VCToolsVersion"),
        "windows_sdk": os.environ.get("WindowsSDKVersion"),
        "tool_sha256": tool_before,
        "rustc_sha256": digest(rustc),
        "cargo_sha256": digest(cargo),
        "files": {name: hashlib.sha256(contents).hexdigest() for name, contents in sorted(files.items())},
    }
    files["receipt.json"] = (json.dumps(receipt, indent=2) + "\n").encode()
    write_pending(package, files)
    publish(package, current_package, arch)
    return current_package


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("build", "repackage", "validate", "stage"):
        command = commands.add_parser(name)
        command.add_argument("source", type=Path, help="SDK source for build; qualified package otherwise")
        command.add_argument("--arch", choices=TARGETS, required=True)
        if name in {"build", "repackage"}:
            command.add_argument("--target-dir", type=Path, required=True)
        if name == "build":
            command.add_argument("--cargo", type=Path, required=True)
        if name == "stage":
            command.add_argument("--overlay", type=Path, required=True)
            command.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "build":
        print(build(args.source.resolve(), args.arch, args.target_dir.resolve(), args.cargo.resolve()))
    elif args.command == "repackage":
        print(repackage(args.source.resolve(), args.arch, args.target_dir.resolve()))
    elif args.command == "validate":
        print(json.dumps(validate(args.source, args.arch), indent=2))
    else:
        stage(args.source, args.arch, args.overlay, args.output)


if __name__ == "__main__":
    main()
