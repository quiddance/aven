"""Link the two synthetic Profiles collectors on the Mac host. Never launch them."""

import argparse
import fcntl
import hashlib
import json
import runpy
import subprocess
import tempfile
from contextlib import ExitStack
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[3]
OUT = ROOT / ".local/visual-profile-mac"
MAIN = "430a586276f1b90307ed8b6689ffbeac2e9a637b"
PROFILE = Path("platforms/macos/Sources/AvenUI/ProfileSettings.swift")
FILE_SHA = "2511e8218419ad7570f865567bca3c187ebca4bc005b87ad4c49fc95fced1c90"
CONTROLS_SHA = "b3af939bc71d05eb25068f3286b450541d2040d46504b4f71686616558fd9f2f"
FIND = runpy.run_path(str(ROOT / "tools/eidos-find-probe/visual/macos/build.py"))
git = FIND["git"]
digest = FIND["digest"]


def reference_view(path):
    """Keep the main picker subtree verbatim. Never invoke its menu actions."""
    raw = path.read_bytes()
    lines = raw.splitlines(keepends=True)
    controls = b"".join(lines[144:176])
    if hashlib.sha256(raw).hexdigest() != FILE_SHA or hashlib.sha256(controls).hexdigest() != CONTROLS_SHA:
        raise SystemExit("Unexpected ProfileSettings.swift or profileControls source")
    return b"".join(
        [
            b"@testable import AvenUI\nimport AvenCore\n",
            *lines[:9],
            b"struct ReferenceProfiles: View {\n",
            *lines[10:14],
            b"    init(store: AvenStore, selected: UUID) {\n",
            b"        self.store = store\n",
            b"        _selected = State(initialValue: selected)\n",
            b"    }\n",
            *lines[30:34],
            b"        }\n    }\n",
            controls,
            b'    private func confirmRemoval() { fatalError("Capture only") }\n}\n',
        ]
    )


def link(args):
    reference_root = FIND["reference_sources"](args.reference_root, MAIN)
    candidate = git(ROOT, "rev-parse", "HEAD")
    if git(ROOT, "status", "--porcelain", "--untracked-files=all"):
        raise SystemExit("Expected a clean candidate checkout")
    backend = ROOT.parent / "eidos"
    if git(backend, "rev-parse", "HEAD") != FIND["EIDOS"]["58"] or git(backend, "status", "--porcelain"):
        raise SystemExit("Expected clean Eidos #58")
    host = args.host.resolve(strict=True)
    archive = args.archive.resolve(strict=True)
    frontend = host / "libEidosHost.a"
    if (
        archive.name != "libaven_settings_probe.a"
        or digest(archive) != args.archive_sha256
        or digest(host / "eidos_ui.h") != digest(backend / "include/eidos_ui.h")
        or digest(host / "EidosHost.swiftmodule") != args.module_sha256
        or digest(frontend) != args.host_sha256
    ):
        raise SystemExit("Unverified capture inputs")
    ref = args.reference.resolve(strict=True)
    debug = (ref / "swift/debug").resolve(strict=True)
    commands = json.loads((debug / "description.json").read_text())["swiftCommands"]
    FIND["check_reference_objects"](reference_root, debug, commands)
    flags = next(c for c in commands.values() if c["moduleName"] == "AvenUI")["otherArguments"]
    package = flags[flags.index("-package-name") + 1]
    if not package.isidentifier():
        raise SystemExit("Invalid reference package name")
    maps = [x for i, flag in enumerate(flags) if flag == "-Xcc" for x in flags[i : i + 2]]
    modules = ["AvenCore", "AvenWebKit", "AvenBridge", "CustosMac", "AvenKit", "AvenUI"]
    objects = [p for name in modules for p in sorted((debug / (name + ".build")).glob("*.o"))]
    with tempfile.TemporaryDirectory(dir=OUT) as directory:
        work = Path(directory)
        extracted = work / "ReferenceProfiles.swift"
        extracted.write_bytes(reference_view(reference_root / PROFILE))
        print("profileControls", CONTROLS_SHA, "generated", digest(extracted))
        reference = [
            "-D",
            "REFERENCE",
            "-I",
            debug / "Modules",
            *maps,
            extracted,
            *objects,
            ref / "cargo/release/libcustos.a",
            "-liconv",
            "-lsqlite3",
        ]
        mounted = [
            "-I",
            host,
            "-import-objc-header",
            SOURCE.parent / "ProfileCapture.h",
            frontend,
            archive,
            "-framework",
            "AppKit",
            "-framework",
            "CoreText",
        ]
        targets = [("ProfileReference", MAIN, reference), ("ProfileMounted", candidate, mounted)]
        if any((OUT / name).exists() or (OUT / name).is_symlink() for name, _, _ in targets):
            raise SystemExit("Occupied output slot")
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
                    package,
                    "-parse-as-library",
                    "-module-cache-path",
                    OUT / "cache",
                    SOURCE / "ProfileCapture.swift",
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
    for key in ("reference-root", "reference", "host", "archive"):
        parser.add_argument("--" + key, type=Path, required=True)
    for key in ("host-sha256", "archive-sha256", "module-sha256"):
        parser.add_argument("--" + key, required=True)
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    shared = Path(git(ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir")).parent
    with ExitStack() as stack:
        for root in dict.fromkeys([shared, ROOT]):
            lock = stack.enter_context((root / ".local/engine-operation.lock").open("a"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        link(args)


if __name__ == "__main__":
    main()
