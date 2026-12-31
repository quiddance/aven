"""Link only the two synthetic macOS Find collectors. Never launch them."""

import argparse
import fcntl
import hashlib
import json
import subprocess
import tempfile
from contextlib import ExitStack
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[3]
OUT = ROOT / ".local/visual-mac"
EIDOS = {
    "16": "51130b8ad168589a6e1099be2fe72863c9c02ab7",
    "17": "b25384ab0e3d75af01814d74b1f19e0de76962c7",
    "19": "8a215e3765edc891d9aa940d61c5ac086b488829",
    "20": "1db4784a8feb49b4a06c4e00b42d91aaba71ae8a",
    "22": "7fc24b92ad237326e1a0b33d902c48df57fe4ee2",
    "23": "71ee9d56a4edcd00efeef97f460e1d7d46510f74",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git(directory, *args):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", directory, *args], text=True).strip()


def link(args):
    main = git(ROOT, "rev-parse", "origin/main")
    candidate = git(ROOT, "rev-parse", "HEAD")
    if args.main != main:
        raise SystemExit("Expected fetched origin/main")
    # The harness is allowed to change. Never stamp modified product inputs with a clean revision.
    inputs = ["Package.swift", "core", "platforms/macos", "assets/icons"]
    git(ROOT, "diff", "--exit-code", main, "--", *inputs)
    if git(
        ROOT,
        "status",
        "--porcelain",
        "--",
        *inputs,
        "tools/eidos-find-probe/src",
        "tools/eidos-find-probe/geometry",
        "tools/eidos-find-probe/combined",
        "tools/eidos-find-probe/Cargo.toml",
        "tools/eidos-find-probe/Cargo.lock",
    ):
        raise SystemExit("Dirty product or probe inputs")
    backend = ROOT.parent / "eidos"
    if git(backend, "rev-parse", "HEAD") != EIDOS[args.eidos] or git(backend, "status", "--porcelain"):
        raise SystemExit(f"Expected clean Eidos #{args.eidos}")
    host = args.host.resolve()
    archive = args.archive.resolve()
    if digest(host / "eidos_ui.h") != digest(backend / "include/eidos_ui.h"):
        raise SystemExit("Host header mismatch")
    if args.eidos != "16":
        if archive.name != "libaven_combined_probe.a":
            raise SystemExit("Expected the combined Find, Folio and Lorica archive")
        if digest(host / "EidosHost.swiftmodule") != args.module_sha256:
            raise SystemExit("Expected the verified Swift module digest")
    frontend = host / "libEidosHost.a"
    if digest(archive) != args.archive_sha256 or digest(frontend) != args.host_sha256:
        raise SystemExit("Archive mismatch")
    ref = args.reference.resolve()
    debug = (ref / "swift/debug").resolve()
    commands = json.loads((debug / "description.json").read_text())["swiftCommands"]
    flags = next(c for c in commands.values() if c["moduleName"] == "AvenUI")["otherArguments"]
    maps = [x for i, flag in enumerate(flags) if flag == "-Xcc" for x in flags[i : i + 2]]
    modules = ["AvenCore", "AvenWebKit", "AvenBridge", "CustosMac", "AvenKit", "AvenUI"]
    objects = [p for name in modules for p in sorted((debug / (name + ".build")).glob("*.o"))]
    reference = [
        "-D",
        "REFERENCE",
        ROOT / "platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift",
        *objects,
        ref / "cargo/release/libcustos.a",
        "-liconv",
        "-lsqlite3",
    ]
    mounted = [
        SOURCE / "PressCheck.swift",
        "-D",
        "AVEN_FIND_APPLE_TEMPLATES",
        "-I",
        host,
        SOURCE.parents[1] / "geometry/FindTemplates.swift",
        ROOT / "platforms/macos/Sources/AvenUI/AvenIcon.swift",
        debug / "AvenKit.build/AvenIconCatalog.swift.o",
        debug / "AvenKit.build/resource_bundle_accessor.swift.o",
        frontend,
        archive,
        "-framework",
        "AppKit",
        "-framework",
        "CoreText",
    ]
    targets = [("FindReference", main, reference), ("FindMounted", candidate, mounted)]
    if any((OUT / exe).exists() for exe, _, _ in targets):
        raise SystemExit("Retire verified previous outputs before replacing this slot")
    with tempfile.TemporaryDirectory(dir=OUT) as directory:
        work = Path(directory)
        for name, revision, extra in targets:
            stamp = work / "Revision.swift"
            stamp.write_text(f'let sourceRevision = "{revision}"\n')
            subprocess.run(
                [
                    "xcrun",
                    "swiftc",
                    "-target",
                    "arm64-apple-macosx14.0",
                    "-Onone",
                    "-swift-version",
                    "5",
                    "-package-name",
                    "aven",
                    "-parse-as-library",
                    "-I",
                    debug / "Modules",
                    *(["-D", "AVEN_FIND_STRUCTURED_COUNT"] if args.eidos in {"22", "23"} else []),
                    *(["-D", "AVEN_FIND_HORIZONTAL_OVERFLOW"] if args.eidos == "23" else []),
                    *maps,
                    "-module-cache-path",
                    OUT / "cache",
                    SOURCE / "FindCapture.swift",
                    SOURCE / "Frames.swift",
                    stamp,
                    *extra,
                    "-o",
                    work / name,
                ],
                check=True,
            )
            subprocess.run(["codesign", "--verify", "--strict", work / name], check=True)
            print(name, revision, digest(work / name))
        for name, _, _ in targets:
            (work / name).rename(OUT / name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ["reference", "host", "archive"]:
        parser.add_argument("--" + name, type=Path, required=True)
    for name in ["main", "host-sha256", "archive-sha256"]:
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--eidos", choices=EIDOS, default="16", help="Backend generation (historical default: 16)")
    parser.add_argument("--module-sha256", help="Reviewed EidosHost.swiftmodule digest for #17 and later")
    args = parser.parse_args()
    OUT.mkdir(exist_ok=True, parents=True)
    shared = Path(git(ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir")).parent
    with ExitStack() as stack:
        for root in dict.fromkeys([shared, ROOT]):
            lock = stack.enter_context((root / ".local/engine-operation.lock").open("a"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        link(args)


if __name__ == "__main__":
    main()
