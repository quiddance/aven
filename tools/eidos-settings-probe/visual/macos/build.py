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
PRESET_OUT = ROOT / ".local/visual-preset-mac"
PRESET_MAIN = "4c7d4e1cc79047bea07133dc43fdff39b64df176"
LORICA = "6b96591b814217bcd0b93de9e72f4045b421d398"
PRESET_SDK = "cf2ad929ad016834256471b22ede14ff7eb12e3f"
PRESET_TREE = "d7e6817d8aa1f0fe409053808d8bb22627aad5ea"
PICKER = Path("platforms/macos/Sources/AvenUI/SpaceIconPicker.swift")
PICKER_SHA = "c0a02e98f0c56dc71115d515f854ad8c37676a14cac4693fc174523193943f2e"
GRID_SHA = "9d18b814517d0f34205db5dde077bcfa59a042111f61ecfe2e0e67b32cf3dfd5"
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


def preset_view(path):
    """Keep the caption and grid through onAppear. Exclude just Divider and EmojiField."""
    raw = path.read_bytes()
    lines = raw.splitlines(keepends=True)
    grid = b"".join(lines[15:51])
    if hashlib.sha256(raw).hexdigest() != PICKER_SHA or hashlib.sha256(grid).hexdigest() != GRID_SHA:
        raise SystemExit("Unexpected SpaceIconPicker.swift or preset grid")
    view = b"".join([*lines[:51], *lines[53:]]).replace(b"struct SpaceIconPicker:", b"struct ReferencePresets:")
    return b"@testable import AvenUI\n" + view


def verify_preset_sources(root, backend):
    sources = [
        "Package.swift",
        "Package.resolved",
        "core/Sources",
        "platforms/macos/Sources",
        "platforms/macos/chromium/bridge",
        "platforms/ios/Sources",
    ]
    if git(root, "diff", "--name-only", PRESET_MAIN, "--", *sources):
        raise SystemExit("Reference object sources differ from preset main")
    artwork = [
        "platforms/macos/Sources/AvenUI/AvenIcon.swift",
        "platforms/macos/Sources/AvenKit/AvenIconCatalog.swift",
        "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json",
        "core/Sources/AvenCore/SpaceIconPresets.swift",
        "core/Sources/AvenCore/SpaceSymbols.swift",
    ]
    if git(ROOT, "diff", "--name-only", PRESET_MAIN, "HEAD", "--", *artwork):
        raise SystemExit("Candidate preset catalog or artwork changed")
    revision = git(backend, "rev-parse", "HEAD")
    if (
        git(backend, "rev-parse", "HEAD^{tree}") != PRESET_TREE
        or (revision != PRESET_SDK and revision != git(backend, "rev-parse", "origin/main"))
        or git(backend, "status", "--porcelain", "--untracked-files=all")
    ):
        raise SystemExit("Expected clean preset Eidos revision or identical merged main")
    print("preset source and object build", PRESET_MAIN, "Eidos", revision, "tree", PRESET_TREE)


def lorica_objects(root, ref, debug, commands):
    pins = json.loads((root / "Package.resolved").read_text())["pins"]
    if len(pins) != 1 or pins[0]["identity"] != "lorica" or pins[0]["state"]["revision"] != LORICA:
        raise SystemExit("Unexpected reference Lorica resolution")
    checkout = ref / "swift/checkouts/lorica"
    if FIND["reference_sources"](checkout, LORICA) != checkout:
        raise SystemExit("Aliased Lorica checkout")
    matches = [c for c in commands.values() if c["moduleName"] == "LoricaPreferences"]
    if len(matches) != 1:
        raise SystemExit("Expected one LoricaPreferences build")
    command = matches[0]
    tracked = git(checkout, "ls-files", "--", "sdk/swift").splitlines()
    sources = {checkout / name for name in tracked if name.endswith(".swift")}
    if not debug.is_relative_to(ref / "swift"):
        raise SystemExit("Unexpected reference scratch directory")
    module = debug / "LoricaPreferences.build"
    objects = {module / (source.name + ".o") for source in sources}
    if (
        not sources
        or len(objects) != len(sources)
        or sorted(map(Path, command["sources"])) != sorted(sources)
        or sorted(map(Path, command["objects"])) != sorted(objects)
        or set(module.glob("*.o")) != objects
        or any(not path.is_file() or path.resolve(strict=True) != path for path in sources | objects)
    ):
        raise SystemExit("Unexpected LoricaPreferences sources or objects")
    print("LoricaPreferences", LORICA, {path.name: digest(path) for path in sorted(objects)})
    return sorted(objects)


def link(args, out):
    baseline = PRESET_MAIN if args.presets else MAIN
    reference_root = FIND["reference_sources"](args.reference_root, baseline)
    candidate = git(ROOT, "rev-parse", "HEAD")
    if git(ROOT, "status", "--porcelain", "--untracked-files=all"):
        raise SystemExit("Expected a clean candidate checkout")
    backend = ROOT.parent / "eidos"
    if args.presets:
        if candidate == baseline:
            raise SystemExit("Expected a distinct preset candidate")
        verify_preset_sources(reference_root, backend)
    elif git(backend, "rev-parse", "HEAD") != FIND["EIDOS"]["58"] or git(backend, "status", "--porcelain"):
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
    if args.presets:
        objects.extend(lorica_objects(reference_root, ref, debug, commands))
    with tempfile.TemporaryDirectory(dir=out) as directory:
        work = Path(directory)
        if args.presets:
            extracted = work / "ReferencePresets.swift"
            extracted.write_bytes(preset_view(reference_root / PICKER))
            print("preset grid", GRID_SHA, "generated", digest(extracted))
        else:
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
        if args.presets:
            # Share the verified Aven catalog without linking the browser UI into the candidate.
            catalog = debug / "Aven_AvenKit.bundle/Resources/AvenIcons.json"
            if digest(catalog) != digest(ROOT / "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json"):
                raise SystemExit("Unexpected reference icon bundle")
            mounted.extend(
                [
                    "-I",
                    debug / "Modules",
                    *maps,
                    ROOT / "platforms/macos/Sources/AvenUI/AvenIcon.swift",
                    debug / "AvenCore.build/SpaceSymbols.swift.o",
                    debug / "AvenCore.build/SpaceIconPresets.swift.o",
                    debug / "AvenKit.build/AvenIconCatalog.swift.o",
                    debug / "AvenKit.build/resource_bundle_accessor.swift.o",
                ]
            )
        targets = [
            ("ProfileReference", baseline, reference),
            ("ProfileMounted", candidate, mounted),
        ]
        if any((out / name).exists() or (out / name).is_symlink() for name, _, _ in targets):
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
                    out / "cache",
                    *(["-D", "PRESETS"] if args.presets else []),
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
            (work / name).rename(out / name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("reference-root", "reference", "host", "archive"):
        parser.add_argument("--" + key, type=Path, required=True)
    for key in ("host-sha256", "archive-sha256", "module-sha256"):
        parser.add_argument("--" + key, required=True)
    parser.add_argument("--presets", action="store_true", help="Capture the standalone Space preset grid")
    args = parser.parse_args()
    out = PRESET_OUT if args.presets else OUT
    out.mkdir(parents=True, exist_ok=True)
    shared = Path(git(ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir")).parent
    with ExitStack() as stack:
        for root in dict.fromkeys([shared, ROOT]):
            lock = stack.enter_context((root / ".local/engine-operation.lock").open("a"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        link(args, out)


if __name__ == "__main__":
    main()
