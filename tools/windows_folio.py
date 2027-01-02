#!/usr/bin/env python3
"""Cross-build the local Windows ARM64 Folio desktop bridge and its disposable host test on macOS."""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import build_sessions
from folio_build import ROOT, SDK, pins, verify
from package_update import check_windows_image
from windows_custos import TARGETS, digest

TARGET, MACHINE = TARGETS["arm64"]
BRIDGE = "AvenCoreDesktopBridge"
PRODUCTS = (f"{BRIDGE}.dll", f"{BRIDGE}.lib", "folio_host.exe")


def raster_patch(path, changes):
    """Require each reviewed Canvas integration point exactly once."""
    text = path.read_text(encoding="utf-8")
    for old, new in changes.items():
        if text.count(old) != 1:
            raise ValueError(f"Unexpected native Canvas {path.name}, review the Windows raster adapter")
        text = text.replace(old, new)
    return text


def raster_sources(source, work):
    """Adapt only the image binding of the pinned native renderer in the temporary slot."""
    # Vello CPU takes a Pixmap in the scene instead of a GPU texture handle.
    # Keep Canvas's own geometry and sampling code, including for offscreen use.
    media = raster_patch(
        source / "media.rs",
        {
            "Image, ImageSource, Scene, TextureId, TextureRegion,": "Image, ImageSource, Scene,",
            "use canvas_engine::{Id, Point};": "use canvas_engine::Point;",
            "scene: &mut Scene, id: Id, bounds: Rect, texture: [u32; 2]": (
                "scene: &mut Scene, image: ImageSource, bounds: Rect, texture: [u32; 2]"
            ),
            "image: ImageSource::external_texture(TextureId(id.into()), TextureRegion::Full, true),": "image,",
        },
    )
    native = raster_patch(
        source / "native.rs",
        {
            "if let Some(size) = gpu.image_size(id) {": "if let Some((size, image)) = gpu.image_paint(id) {",
            "media.paint(scene, id, bounds, size);": "media.paint(scene, image, bounds, size);",
            "gpu.submit(scene).is_ok()": "gpu.present(scene).is_ok()",
            '"page_compatibility.rs"': json.dumps(str(source / "page_compatibility.rs"), ensure_ascii=False),
        },
    )
    # Compile each other module once from the verified SDK, leaving its
    # relative submodules and include paths intact.
    entry = (source / "native_lib.rs").read_text(encoding="utf-8")
    declarations = re.compile(r"^(?:pub )?mod (\w+);$", re.MULTILINE)
    names = declarations.findall(entry)
    if names.count("native") != 1 or names.count("media") != 1:
        raise ValueError("Unexpected native Canvas modules, review the Windows raster adapter")

    def module(match):
        name = match[1]
        if name in {"media", "native"}:
            return match[0]
        path = source / f"{name}.rs"
        if not path.is_file():
            path = source / name / "mod.rs"
        if not path.is_file():
            raise ValueError(f"Missing native Canvas module {name}")
        return f"#[path = {json.dumps(str(path), ensure_ascii=False)}]\n{match[0]}"

    entry = declarations.sub(module, entry)
    for name, text in (("media.rs", media), ("native.rs", native), ("native_lib.rs", entry)):
        (work / name).write_text(text, encoding="utf-8")


def raster_manifest(sdk, work):
    """Stage a manifest against the same pinned native Canvas sources. Never modify the SDK."""
    source = sdk / "aven-canvas"
    adapter = ROOT / "tools/folio-eidos/windows-raster"
    replacements = {
        '"../render/src/native_lib.rs"': '"native_lib.rs"',
        '"../engine"': json.dumps(str(source / "engine"), ensure_ascii=False),
        'path = "../../eidos/crates/eidos-canvas"': (
            'package = "aven-win32-raster", path = ' + json.dumps(str(adapter), ensure_ascii=False)
        ),
    }
    manifest = raster_patch(source / "native/Cargo.toml", replacements)
    raster_sources(source / "render/src", work)
    staged = work / "Cargo.toml"
    staged.write_text(manifest, encoding="utf-8")
    (work / "Cargo.lock").write_bytes((adapter / "native.lock").read_bytes())
    return staged


def canvas(args, work):
    versions = pins()
    for repo in ("aven-canvas", "eidos"):
        verify(args.sdk / repo, versions[repo])
    toolchain = args.rust or versions["rust"]
    if subprocess.check_output(["rustc", f"+{toolchain}", "--version"], text=True).split()[1] != versions["rust"]:
        raise ValueError(f"Expected Rust {versions['rust']}")
    result = subprocess.run(
        [
            "cargo",
            f"+{toolchain}",
            "rustc",
            "--locked",
            "--release",
            "--target",
            TARGET,
            "--manifest-path",
            raster_manifest(args.sdk, work) if args.raster else args.sdk / "aven-canvas/native/Cargo.toml",
            "--target-dir",
            work / "rust",
            "--",
            "--print",
            "native-static-libs",
        ],
        cwd=work,
        env={**os.environ, "PATH": build_sessions.managed_path(), "CARGO_INCREMENTAL": "0"},
        text=True,
        stderr=subprocess.STDOUT,
        stdout=subprocess.PIPE,
        check=False,
    )
    print(result.stdout, end="", flush=True)
    result.check_returncode()
    native = re.search(r"^note: native-static-libs: (.+)$", result.stdout, re.MULTILINE)
    if not native:
        raise ValueError("Rust did not report the Windows native linker inputs")
    libraries = native[1].split()
    if args.raster:
        libraries.extend(["user32.lib", "d3d11.lib", "dxgi.lib"])
    return [work / "rust" / TARGET / "release/canvas_render_native.lib", *libraries]


def library_paths(args):
    return [
        args.msvc / "lib/arm64",
        args.kit / "Lib" / args.kit_version / "um/arm64",
        args.kit / "Lib" / args.kit_version / "ucrt/arm64",
    ]


def swift(args, work, linker_inputs):
    tools = args.swift / "bin"
    resource = subprocess.check_output([tools / "clang", "--print-resource-dir"], text=True).strip()
    sdk = args.swift_sdk / "usr/lib/swift"
    common = [
        tools / "swiftc",
        "-target",
        "aarch64-unknown-windows-msvc",
        "-sdk",
        args.swift_sdk,
        "-resource-dir",
        sdk,
        "-tools-directory",
        tools,
        "-use-ld=lld",
        "-module-cache-path",
        work / "modules",
        "-windows-sdk-root",
        args.kit,
        "-windows-sdk-version",
        args.kit_version,
        "-visualc-tools-root",
        args.msvc,
        "-visualc-tools-version",
        args.msvc.name,
        "-Xcc",
        "-resource-dir",
        "-Xcc",
        resource,
        "-parse-as-library",
        "-swift-version",
        "5",
        "-O",
        "-whole-module-optimization",
        "-DSWIFT_PACKAGE",
        "-package-name",
        "Aven",
        "-emit-module",
    ]
    for directory in [*library_paths(args), sdk / "windows/aarch64"]:
        common.extend(["-Xlinker", f"/libpath:{directory}"])
    adapters = subprocess.check_output([sys.executable, ROOT / "chromium/adblock/sdk.py"], text=True).strip()
    preferences = Path(adapters).parent / "swift"
    for module in ("LoricaPreferences", "AvenCore", BRIDGE):
        directory = preferences if module == "LoricaPreferences" else ROOT / "core/Sources" / module
        sources = sorted(directory.glob("*.swift"))
        command = [*common, "-module-name", module, "-emit-module-path", work / f"{module}.swiftmodule"]
        if module == BRIDGE:
            command.extend(
                [
                    "-D",
                    "AVEN_DESKTOP_FOLIO",
                    *(["-D", "AVEN_FOLIO_RASTER"] if args.raster else []),
                    "-I",
                    ROOT / "platforms/macos/Sources/CAvenFolio",
                    "-emit-library",
                    "-I",
                    work,
                    work / "AvenCore.o",
                    work / "LoricaPreferences.o",
                    "-o",
                    work / f"{BRIDGE}.dll",
                ]
            )
            for item in ["advapi32.lib", *linker_inputs]:
                command.extend(["-Xlinker", item])
        else:
            command.extend(["-I", work, "-emit-object", "-static", "-o", work / f"{module}.o"])
        subprocess.run([*command, *sources], cwd=work, check=True)


def fixture(args, work):
    include = args.kit / "Include" / args.kit_version
    flags = [
        f"/imsvc{folder}" for folder in (args.msvc / "include", include / "ucrt", include / "um", include / "shared")
    ]
    subprocess.run(
        [
            args.llvm / "clang-cl",
            f"--target={TARGET}",
            "/nologo",
            "/std:c++20",
            "/MD",
            "/EHsc",
            "/DNOMINMAX",
            "/D_UNICODE",
            "/DUNICODE",
            "/D_WIN32_WINNT=0x0A00",
            "/c",
            *flags,
            "/Fofolio_host.obj",
            "--",
            ROOT / "platforms/windows/Tests/folio_host.cpp",
        ],
        cwd=work,
        check=True,
    )
    subprocess.run(
        [
            args.llvm / "lld-link",
            "/nologo",
            "/machine:arm64",
            "/subsystem:console",
            *(f"/libpath:{path}" for path in library_paths(args)),
            "/out:folio_host.exe",
            "folio_host.obj",
            f"{BRIDGE}.lib",
            "user32.lib",
            "kernel32.lib",
        ],
        cwd=work,
        check=True,
    )


def check_exports(exports, *, raster=False):
    # Require every existing desktop entry point, including functions outside
    # the local editor. The FUSE descriptor is the only Linux-only declaration.
    swift_sources = ROOT / "core/Sources" / BRIDGE
    expected = set()
    for source in swift_sources.glob("*.swift"):
        expected.update(re.findall(r"@c\((aven_core_\w+)\)", source.read_text(encoding="utf-8")))
    expected.discard("aven_core_workspace_admit_encrypted_mount")
    header = ROOT / "platforms/desktop/prototype/folio_core_bridge.h"
    folio = set(re.findall(r"\b(aven_core_folio_\w+)\s*\(", header.read_text(encoding="utf-8")))
    if not expected or not folio:
        raise ValueError("Expected desktop and Folio bridge declarations")
    # The draft controls are linked by the raster adapter only. Both
    # configurations must still validate the whole original Canvas ABI.
    required = expected | folio
    if not raster:
        required.discard("aven_core_folio_image_step")
    missing = required - set(re.findall(r"\bName: (aven_core_\w+)", exports))
    if missing:
        raise ValueError("Missing bridge exports: " + ", ".join(sorted(missing)))


def build(args, output):
    import fcntl

    if output.parent.is_symlink():
        raise ValueError(f"Expected an isolated worktree output: {output.parent}")
    output.parent.mkdir(parents=True, exist_ok=True)
    with (output.parent / "windows-folio-arm64.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        build_locked(args, output)


def build_locked(args, output):
    if output.is_symlink() or output.exists():
        raise ValueError(f"Output already occupied: {output}")
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        work = Path(temp)
        swift(args, work, canvas(args, work))
        fixture(args, work)
        dll = work / f"{BRIDGE}.dll"
        check_windows_image(dll, MACHINE)
        check_windows_image(work / "folio_host.exe", MACHINE)
        exports = subprocess.check_output([args.llvm / "llvm-readobj", "--coff-exports", dll], text=True)
        check_exports(exports, raster=args.raster)
        products = work / "verified"
        products.mkdir()
        for name in PRODUCTS:
            path = work / name
            print(name, path.stat().st_size, digest(path))
            path.rename(products / name)
        if output.exists() or output.is_symlink():
            raise ValueError(f"Output already occupied: {output}")
        products.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", type=Path, default=SDK, help="Clean sibling aven-canvas and eidos repositories")
    parser.add_argument("--rust", help="Rustup toolchain with the pinned compiler and ARM64 Windows target")
    parser.add_argument("--swift", type=Path, required=True, help="Host toolchain usr directory")
    parser.add_argument("--swift-sdk", type=Path, required=True, help="Matching Windows Swift SDK")
    parser.add_argument(
        "--llvm", type=Path, required=True, help="LLVM bin containing clang-cl, lld-link and llvm-readobj"
    )
    parser.add_argument("--kit", type=Path, required=True, help="Windows Kits/10 directory")
    parser.add_argument("--kit-version", required=True, help="Windows kit version, e.g. 10.0.28000.0")
    parser.add_argument("--msvc", type=Path, required=True, help="Versioned VC/Tools/MSVC directory")
    parser.add_argument(
        "--raster", action="store_true", help="Use Vello CPU drawing with Direct3D 11 presentation for VM testing"
    )
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Use the macOS build host for this Windows cross-build")
    for directory in (args.sdk, args.swift, args.swift_sdk, args.llvm, args.kit, args.msvc):
        if not directory.is_absolute() or not directory.is_dir() or directory.is_symlink():
            parser.error(f"Expected an absolute directory: {directory}")
    if not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", args.kit_version):
        parser.error("Expected a numeric Windows kit version")
    for path in library_paths(args):
        if not path.is_dir():
            parser.error(f"Missing ARM64 library directory: {path}")
    build(args, ROOT / (".local/windows-folio-arm64-raster" if args.raster else ".local/windows-folio-arm64"))


if __name__ == "__main__":
    main()
