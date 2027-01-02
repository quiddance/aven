"""Cross-build the hidden Windows ARM64 Find collector on macOS. Never launch it."""

import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[3]
EIDOS = ROOT.parent / "eidos"
REVISIONS = {
    "22": "7fc24b92ad237326e1a0b33d902c48df57fe4ee2",
    "25": "75139a99879b82c9dc2425cd019a1764b37e2025",
    "30": "d84dfb3d28c3e7cc82c2e0981520506b98865706",
    "38": "a05d7fe4ac248bbb7b75df258b34cb55c494c232",
    "39": "8c2ce745cb25b685e86217a3e2dfe5d936819929",
    "43": "7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac",
    "54": "3fb963d01a3226ce0b810bd7fc9478896ff8c691",
    "58": "b27be02597a8a21a4121d8069963acea2cf392b8",
    "61": "ce3c7a2b74a62684559bd1bfd017007b98723668",
}
PRODUCT = ("platforms/windows/WinUI", "platforms/desktop/icons", "platforms/desktop/prototype", "assets/icons")
SDK = ("EIDOS_LLVM_BIN", "EIDOS_MSVC_ROOT", "EIDOS_WINUI_PROVIDERS")
FLAGS = frozenset(
    "CL _CL_ LINK _LINK_ LIB LIBPATH INCLUDE CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CC CXX LD SDKROOT "
    "CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LIBRARY_PATH COMPILER_PATH CCC_OVERRIDE_OPTIONS "
    "CLANG_CONFIG_FILE_SYSTEM_DIR CLANG_CONFIG_FILE_USER_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE".split()
)


def environment():
    if sys.platform != "darwin":
        raise SystemExit("Requires a macOS host")
    if any(key.upper() in FLAGS for key in os.environ):
        raise SystemExit("Remove global compiler, linker, SDK and Git overrides")
    for key in SDK:
        path = Path(os.environ.get(key, ""))
        if not path.is_absolute() or not path.is_dir():
            raise SystemExit(f"Set {key} to an absolute directory")
    return {key: os.environ[key] for key in SDK}


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", root, *args], text=True).strip()


def verify_palette(args):
    nm = Path(os.environ["EIDOS_LLVM_BIN"]) / "llvm-nm"
    command = [nm, "--defined-only", "--extern-only", "--format=just-symbols", args.archive]
    factories = markers = 0
    with subprocess.Popen(command, stdout=subprocess.PIPE) as process:
        for line in process.stdout:
            name = line.rstrip(b"\r\n")
            if name == b"aven_find_presented_create":
                factories += 1
            elif name == b"aven_find_windows_palette_v1":
                markers += 1
        if process.wait():
            raise SystemExit("Could not inspect the Windows archive")
    # A failed or empty symbol listing must not qualify as a legacy archive.
    if factories != 1:
        raise SystemExit("Expected one presented Find factory")
    expected = 1 if args.eidos in ("25", "30", "38", "39", "43", "54", "58", "61") else 0
    if markers != expected:
        raise SystemExit(f"Windows palette ABI does not match Eidos #{args.eidos}")


def verify(args):
    if git(ROOT, "rev-parse", "origin/main") != args.main or git(ROOT, "rev-parse", "HEAD") != args.candidate:
        raise SystemExit("Expected full fetched main and candidate HEAD revisions")
    if args.main == args.candidate or git(ROOT, "merge-base", args.main, args.candidate) != args.main:
        raise SystemExit("Expected a distinct candidate containing fetched main")
    if git(EIDOS, "rev-parse", "HEAD") != REVISIONS[args.eidos]:
        raise SystemExit(f"Expected Eidos #{args.eidos}")
    for root, includes in ((ROOT, (*PRODUCT, SOURCE)), (EIDOS, ("backends/windows", "include", "scripts"))):
        # Include ignored files in the header search paths. They can shadow tracked headers.
        if git(root, "status", "--porcelain", "--untracked-files=all") or git(
            root, "ls-files", "--others", "--", *includes
        ):
            raise SystemExit(f"Dirty checkout or extra compiler inputs in {root.name}")
    if git(ROOT, "diff", "--name-only", args.main, args.candidate, "--", *PRODUCT):
        raise SystemExit("Windows reference inputs differ from main")
    if (
        args.archive.name != "aven_combined_probe.lib"
        or not args.archive.is_file()
        or digest(args.archive) != args.archive_sha256
    ):
        raise SystemExit("Expected the verified combined Windows archive")
    verify_palette(args)


def reserve(root):
    local = root / ".local"
    if local.is_symlink():
        raise SystemExit("Refusing a linked output directory")
    out = local / "visual-windows"
    out.mkdir(mode=0o700, parents=True)
    return out


def build(args):
    if args.attached != (args.eidos == "54"):
        raise SystemExit("The separate --attached fixture requires --eidos 54 and vice versa")
    sdk = environment()
    # This single-purpose process passes only the explicit SDK settings to the cross-builder.
    os.environ.clear()
    os.environ.update(sdk, PATH="/usr/bin:/bin")
    args.archive = args.archive.resolve(strict=True)
    verify(args)
    out = reserve(ROOT)
    os.chdir(out)
    os.environ["TMPDIR"] = str(out)
    sibling = EIDOS.resolve(strict=True)
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(sibling / "scripts"))
    from winui import Arm64

    tool = Arm64()
    backend = sibling / "backends/windows"
    includes = [ROOT / PRODUCT[0], backend, sibling / "include", sibling / "scripts"]
    defines = ["EIDOS_HOST_STATIC", "EIDOS_EXTERNAL_HOST"]
    client = SOURCE / "Capture.cpp"
    if args.attached:
        from attached import generate

        client = generate(out)
        includes.append(SOURCE)
    exe = out / "FindCapture.exe"
    tool.compile(backend / "main.cpp", out / "backend.obj", includes, defines)
    tool.compile(client, out / "client.obj", includes, defines)
    tool.link(exe, [out / "client.obj", out / "backend.obj", args.archive], console=True)
    verify(args)
    files = [client, SOURCE.parents[1] / "combined/Cargo.lock", out / "client.obj", out / "backend.obj", exe]
    if args.attached:
        files.extend(SOURCE / name for name in ("Capture.cpp", "Attached.h", "attached.py"))
    hashes = {path.name: digest(path) for path in files}
    hashes[args.archive.name] = args.archive_sha256
    print(
        json.dumps(dict(main=args.main, candidate=args.candidate, eidos=REVISIONS[args.eidos], sha256=hashes), indent=2)
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--attached", action="store_true", help="Build only the separate QUI-642 popup diagnostic")
    parser.add_argument("--eidos", choices=REVISIONS, default="22")
    parser.add_argument("--main", required=True)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--archive-sha256", required=True)
    try:
        build(parser.parse_args())
    except (OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Windows capture build failed: {error}") from error
