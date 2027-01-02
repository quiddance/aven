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
COMPOSITION = "mac-composition"
PROJECTED = {"61", "61-merged"}
EIDOS = {
    "61-merged": "ce3c7a2b74a62684559bd1bfd017007b98723668",
    "61": "f5a4bf3bf48de78ecbab3ba01a651f9bea5aad5f",
    COMPOSITION: "1480c27978bf5123f335c45a55200d7fb4dd0450",
    "16": "51130b8ad168589a6e1099be2fe72863c9c02ab7",
    "17": "b25384ab0e3d75af01814d74b1f19e0de76962c7",
    "19": "8a215e3765edc891d9aa940d61c5ac086b488829",
    "20": "1db4784a8feb49b4a06c4e00b42d91aaba71ae8a",
    "22": "7fc24b92ad237326e1a0b33d902c48df57fe4ee2",
    "23": "71ee9d56a4edcd00efeef97f460e1d7d46510f74",
    "30": "d84dfb3d28c3e7cc82c2e0981520506b98865706",
    "38": "a05d7fe4ac248bbb7b75df258b34cb55c494c232",
    "39": "8c2ce745cb25b685e86217a3e2dfe5d936819929",
    "40": "a05b906196130580cda02382a66ad4b467626508",
    "42": "b0e549f39335dc87349f3d82fa170fb2559cf5ce",
    "44": "0bca364248431ded15f368d778b409b3dcbd6e8e",
    "45": "ecb3a1c90be0658161e18c5787e31fa78f794570",
    "46": "ceb7f58ee5122bb400901ec3f8e30b71be22b748",
    "49": "9fa663ccb6de04ea0e7721f664c6a8294d2a5bda",
    "52": "dc2bf2e6f597f4e6baba2b611804eeb566628351",
    "58": "b27be02597a8a21a4121d8069963acea2cf392b8",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git(directory, *args):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", directory, *args], text=True).strip()


def reference_sources(root, main):
    if root is None:
        return ROOT
    root = root.resolve(strict=True)
    if (
        Path(git(root, "rev-parse", "--show-toplevel")).resolve() != root
        or git(root, "rev-parse", "HEAD") != main
        or git(root, "status", "--porcelain", "--untracked-files=all")
    ):
        raise SystemExit("Expected a clean reference checkout at fetched main")
    return root


def check_reference_objects(root, debug, commands):
    # A stale scratch directory can still describe a build from the candidate.
    for name, folder in (
        ("AvenCore", "core"),
        ("AvenUI", "platforms/macos"),
        ("AvenKit", "platforms/macos"),
        ("AvenWebKit", "platforms/ios"),
    ):
        matches = [c for c in commands.values() if c["moduleName"] == name]
        if len(matches) != 1 or not matches[0]["sources"]:
            raise SystemExit(f"Missing or ambiguous reference module {name}")
        module = debug / f"{name}.build"
        command = matches[0]
        expected = root / folder / "Sources" / name
        for source in command["sources"]:
            path = Path(source).resolve(strict=True)
            if name == "AvenKit" and path == module / "DerivedSources/resource_bundle_accessor.swift":
                continue
            if not path.is_relative_to(expected):
                raise SystemExit(f"Unexpected reference source for {name}")
        objects = set(module.glob("*.o"))
        if not objects or objects != {Path(obj) for obj in command["objects"]} or any(o.is_symlink() for o in objects):
            raise SystemExit(f"Unexpected reference objects for {name}")


def capture_flags(eidos):
    """Both collectors use the same count and overflow fixtures."""
    if eidos == "22":
        return ["-D", "AVEN_FIND_STRUCTURED_COUNT"]
    if eidos in {COMPOSITION, "23", "30", "38", "39", "40", "42", "44", "45", "46", "49", "52", "58", *PROJECTED}:
        return ["-D", "AVEN_FIND_STRUCTURED_COUNT", "-D", "AVEN_FIND_HORIZONTAL_OVERFLOW"]
    return []


def composition_flags(eidos, template_probe):
    if eidos in {COMPOSITION, "58", *PROJECTED} and template_probe:
        raise ValueError("The supported API requires an ordinary host")
    if eidos in {COMPOSITION, *PROJECTED}:
        return ["-D", "AVEN_FIND_PROJECTED", "-D", "AVEN_FIND_COMPOSITION", "-D", "AVEN_FIND_RETAINED_INPUT"]
    if not template_probe:
        return []
    return [
        "-D",
        "EIDOS_COMPOSITION_PROBE",
        *(["-D", "AVEN_FIND_COMPOSITION"] if eidos in {"42", "44", "45", "46", "49", "52"} else []),
        *(["-D", "AVEN_FIND_INITIAL_FOCUS"] if eidos == "52" else []),
        *(["-D", "AVEN_FIND_ORDER"] if eidos in {"49", "52"} else []),
        *(["-D", "AVEN_FIND_RETAINED_INPUT"] if eidos in {"44", "45", "46", "49", "52"} else []),
    ]


def link(args):
    main = git(ROOT, "rev-parse", "origin/main")
    candidate = git(ROOT, "rev-parse", "HEAD")
    if args.main != main:
        raise SystemExit("Expected fetched origin/main")
    # The harness is allowed to change. Never stamp modified product inputs with a clean revision.
    inputs = ["Package.swift", "core", "platforms/macos", "assets/icons"]
    reference_root = reference_sources(args.reference_root, main)
    shared = inputs if reference_root == ROOT else [item for item in inputs if item != "core"]
    git(ROOT, "diff", "--exit-code", main, "--", *shared)
    if git(
        ROOT,
        "status",
        "--porcelain",
        "--",
        *inputs,
        "platforms/desktop/find-ui",
        "platforms/desktop/find-wire",
        "tools/eidos-find-probe/visual/macos",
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
    if args.reference_root is not None:
        check_reference_objects(reference_root, debug, commands)
    flags = next(c for c in commands.values() if c["moduleName"] == "AvenUI")["otherArguments"]
    maps = [x for i, flag in enumerate(flags) if flag == "-Xcc" for x in flags[i : i + 2]]
    modules = ["AvenCore", "AvenWebKit", "AvenBridge", "CustosMac", "AvenKit", "AvenUI"]
    objects = [p for name in modules for p in sorted((debug / (name + ".build")).glob("*.o"))]
    reference = [
        "-D",
        "REFERENCE",
        reference_root / "platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift",
        *objects,
        ref / "cargo/release/libcustos.a",
        "-liconv",
        "-lsqlite3",
    ]
    mounted = [
        SOURCE / "PressCheck.swift",
        SOURCE / "GapCheck.swift",
        *composition_flags(args.eidos, args.template_probe),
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
                    *capture_flags(args.eidos),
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
    parser.add_argument("--reference-root", type=Path, help="Clean main checkout used for the Swift reference build")
    parser.add_argument("--eidos", choices=EIDOS, default="16", help="Backend generation (historical default: 16)")
    parser.add_argument("--module-sha256", help="Reviewed EidosHost.swiftmodule digest for #17 and later")
    parser.add_argument(
        "--template-probe", action="store_true", help="Use a probe-enabled #40, #42, #44, #45, #46, #49 or #52 host"
    )
    args = parser.parse_args()
    if args.template_probe and args.eidos not in {"40", "42", "44", "45", "46", "49", "52"}:
        parser.error("--template-probe requires --eidos 40, 42, 44, 45, 46, 49 or 52")
    OUT.mkdir(exist_ok=True, parents=True)
    shared = Path(git(ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir")).parent
    with ExitStack() as stack:
        for root in dict.fromkeys([shared, ROOT]):
            lock = stack.enter_context((root / ".local/engine-operation.lock").open("a"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        link(args)


if __name__ == "__main__":
    main()
