#!/usr/bin/env python3
"""Pinned Chromium checkout, build, verification, and local acceptance."""

import argparse
import datetime
import fcntl
import hashlib
import json
import os
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCAL = ROOT / ".local"
MAC_CHROMIUM = Path("platforms/macos/chromium")
SHARED_EMBEDDER_FILES = (
    Path("platforms/desktop/chromium/automatic_downloads.h"),
    Path("platforms/desktop/chromium/aven_essential_preview_script.inc"),
    Path("platforms/desktop/chromium/command_history.h"),
    Path("platforms/desktop/chromium/content_fullscreen.h"),
    Path("platforms/desktop/chromium/debugging_consent.h"),
    Path("platforms/desktop/chromium/extension_panel_url.h"),
    Path("platforms/desktop/chromium/full_page_capture.inc"),
    Path("platforms/desktop/chromium/import_history.h"),
    Path("platforms/desktop/chromium/local_form_policy.h"),
    Path("platforms/desktop/chromium/page_screenshot.h"),
    Path("platforms/desktop/chromium/pdf_commands.h"),
    Path("platforms/desktop/chromium/picture_in_picture.h"),
    Path("platforms/desktop/chromium/reader_article.h"),
    Path("platforms/desktop/chromium/site_script.h"),
    Path("platforms/desktop/chromium/sidebar_playback.h"),
    Path("platforms/desktop/chromium/web_file_input.h"),
    Path("platforms/desktop/chromium/web_prompt_text.h"),
)
PDF_VIEWER = Path("platforms/desktop/chromium/pdf_viewer.patch")
PLATFORM_CODECS = Path("platforms/desktop/chromium/platform_codecs.patch")
FFMPEG_ADTS = Path("platforms/desktop/chromium/ffmpeg-adts.patch")
UPSTREAM = "https://chromium.googlesource.com/chromium/src.git"
AVEN_VERSION = "1.0.0"
DOCK_PLUGIN = "AvenDockTile.docktileplugin"


def digest(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def stage_file(source, destination):
    if destination.is_file() and digest(source) == digest(destination):
        return False
    fd, temporary = tempfile.mkstemp(dir=destination.parent, prefix=".staging-")
    os.close(fd)
    try:
        shutil.copy2(source, temporary)
        os.replace(temporary, destination)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return True


def stage_swift_resources(bin_path, app):
    source = bin_path / "Aven_AvenKit.bundle"
    destination = app / "Contents/Resources/Aven_AvenKit.bundle"
    if not (source / "Resources/transparency.json").is_file():
        raise ValueError("Bundled transparency styles are missing from the Swift build")
    for resource in source.rglob("*"):
        if resource.is_file():
            target = destination / resource.relative_to(source)
            target.parent.mkdir(parents=True, exist_ok=True)
            stage_file(resource, target)
    stage_file(ROOT / "chromium/adblock/THIRD_PARTY_NOTICES.txt", app / "Contents/Resources/ContentBlockingNotices.txt")
    notices = app / "Contents/Resources/CustosNotices.txt"
    notices.parent.mkdir(parents=True, exist_ok=True)
    notices.write_text(
        "\n\n".join((CUSTOS_ROOT / name).read_text() for name in ("LICENSE-MIT", "LICENSE-APACHE", "THIRD_PARTY.md"))
    )


FOLIO_SDK = Path(os.environ["AVEN_FOLIO_SDK"]) if os.environ.get("AVEN_FOLIO_SDK") else None
CUSTOS_ROOT = (FOLIO_SDK or ROOT.parent) / "custos"


def custos_inputs():
    required = [CUSTOS_ROOT / name for name in ("Cargo.toml", "Cargo.lock", "Package.swift", "include/custos.h")]
    if not all(path.is_file() for path in required):
        raise ValueError("Clone the shared custos repository beside browser before building macOS")
    files = required[:]
    for directory in ("src", "include", "macos/Sources"):
        files.extend(path for path in (CUSTOS_ROOT / directory).rglob("*") if path.is_file())
    return {str(path.relative_to(CUSTOS_ROOT)): digest(path) for path in sorted(set(files))}


def canvas_root():
    if canvas := os.environ.get("AVEN_CANVAS_PATH"):
        root = Path(canvas)
        if not root.is_absolute():
            raise ValueError("AVEN_CANVAS_PATH must point to an absolute canvas workspace")
        return root
    sibling = (FOLIO_SDK or ROOT.parent) / "aven-canvas"
    return sibling if (sibling / "render/src/folio.rs").is_file() else None


def toolbar_inputs():
    eidos = (FOLIO_SDK or ROOT.parent) / "eidos"
    if not (eidos / "crates/eidos/Cargo.toml").is_file():
        return {}
    sources = {}
    for directory in (
        "crates/eidos",
        "crates/eidos-state",
        "crates/eidos-compiler",
        "backends/apple",
        "include",
    ):
        for path in (eidos / directory).rglob("*"):
            if path.is_file() and path.suffix in {".rs", ".swift", ".toml", ".h"}:
                sources[str(path.relative_to(eidos))] = digest(path)
    for name in ("Cargo.lock", "Cargo.toml", "scripts/build.py"):
        sources[name] = digest(eidos / name)
    for name in ("Cargo.lock", "Cargo.toml", "build.sh"):
        sources["toolbar/" + name] = digest(ROOT / "tools/folio-eidos" / name)
    for path in (ROOT / "tools/folio-eidos/src").rglob("*.rs"):
        sources["toolbar/" + str(path.relative_to(ROOT / "tools/folio-eidos"))] = digest(path)
    return sources


def canvas_inputs():
    if not (root := canvas_root()):
        return {"eidos/" + key: value for key, value in toolbar_inputs().items()}
    gpu = root.parent / "eidos/crates/eidos-canvas"
    if not (gpu / "apple/Package.swift").is_file() or not (gpu / "Cargo.toml").is_file():
        raise ValueError("Place Eidos with eidos-canvas beside the aven-canvas checkout before building Folios")
    if not (root / "native/Cargo.toml").is_file():
        raise ValueError("Update aven-canvas to a revision with the native Eidos renderer")
    paths = [
        root / name
        for name in (
            "Cargo.toml",
            "Cargo.lock",
            "rust-toolchain.toml",
            "native/Cargo.toml",
            "native/Cargo.lock",
        )
    ]
    for crate in ("engine", "render"):
        paths.append(root / crate / "Cargo.toml")
        paths.extend((root / crate / "src").rglob("*.rs"))
    sources = {str(path.relative_to(root)): digest(path) for path in sorted(paths)}
    if (root / "render/src/export/mod.rs").is_file():
        sources["folio-files"] = digest(ROOT / "core/folio-files/bridge.rs")
    canvas_files = [gpu / "Cargo.toml", gpu / "apple/Package.swift"]
    canvas_files.extend((gpu / "src").rglob("*.rs"))
    canvas_files.extend((gpu / "apple/Sources").rglob("*.swift"))
    sources.update({"gpu/" + str(path.relative_to(gpu)): digest(path) for path in canvas_files})
    sources.update({"eidos/" + key: value for key, value in toolbar_inputs().items()})
    return sources


def build_canvas():
    before = canvas_inputs()
    if not before:
        return
    if canvas_root():
        build_canvas_library(before)
    build_eidos(before)
    if canvas_inputs() != before:
        raise ValueError("Canvas or Eidos sources changed during compilation")


def build_canvas_library(before):
    subprocess.run(
        [
            "cargo",
            "build",
            "--locked",
            "--release",
            "--manifest-path",
            "native/Cargo.toml",
            "--target-dir",
            "target",
            "--features",
            "folio",
            "--lib",
        ],
        cwd=canvas_root(),
        env={**environment(), "MACOSX_DEPLOYMENT_TARGET": "14.0"},
        check=True,
    )
    if "folio-files" in before:
        # Link the host ABI and the exact Canvas rlib into one archive so
        # Swift still links only one copy of the renderer and Rust runtime.
        output = canvas_root() / "target/release"
        subprocess.run(
            [
                "rustc",
                "--edition=2024",
                "--crate-type=staticlib",
                "-O",
                "--extern",
                f"canvas_render_native={output}/libcanvas_render_native.rlib",
                "-L",
                f"dependency={output}/deps",
                ROOT / "core/folio-files/bridge.rs",
                "-o",
                output / "libaven_folio.a",
            ],
            cwd=canvas_root(),
            env={**environment(), "MACOSX_DEPLOYMENT_TARGET": "14.0"},
            check=True,
        )
        # SwiftPM doesn't track the contents of archives named by linker flags.
        os.environ["AVEN_FOLIO_ARCHIVE_DIGEST"] = digest(output / "libaven_folio.a")


def build_eidos(before):
    if any(key.startswith("eidos/") for key in before):
        folder = (FOLIO_SDK or LOCAL) / "folio-eidos"
        stamp = folder / "inputs.json"
        tools = {key: value for key, value in before.items() if key.startswith("eidos/")}
        tools["swift"] = subprocess.check_output(["swift", "--version"], text=True)
        tools["rust"] = subprocess.check_output(["rustc", "--version"], text=True)
        if FOLIO_SDK:
            tools["pins"] = digest(ROOT / "tools/folio-eidos/pins.json")
        data = json.dumps(tools, sort_keys=True)
        files = ("libEidosHost.a", "EidosHost.swiftmodule", "module.modulemap", "eidos_ui.h", "lorica-v1")
        if not (
            stamp.is_file() and stamp.read_text() == data and all((folder / "host" / file).is_file() for file in files)
        ):
            subprocess.run(["sh", "tools/folio-eidos/build.sh"], cwd=ROOT, check=True)
            stamp.write_text(data)
        # SwiftPM does not track the contents of the archive in linker flags.
        os.environ["AVEN_EIDOS_ARCHIVE_DIGEST"] = digest(folder / "host/libEidosHost.a")


def build_custos():
    before = custos_inputs()
    command = ["cargo", "build", "--release", "--locked", "--offline"]
    if FOLIO_SDK:
        command.extend(["--target-dir", "target"])
    print("+", " ".join(command), flush=True)
    env = environment()
    env["MACOSX_DEPLOYMENT_TARGET"] = "14.0"
    subprocess.run(command, cwd=CUSTOS_ROOT, env=env, check=True)
    if custos_inputs() != before:
        raise ValueError("Custos sources changed during compilation")


def stage_profile_storage_helper(bin_path, app):
    helper = app / "Contents/Helpers/CustosGuardian"
    helper.parent.mkdir(parents=True, exist_ok=True)
    stage_file(bin_path / "CustosGuardian", helper)
    helper.chmod(0o755)
    for name in ("AvenVaultGuardian", "AvenCryptoGuardian"):
        legacy = app / "Contents/Helpers" / name
        if legacy.is_symlink():
            raise ValueError("Refuse to retire an aliased legacy guardian")
        if legacy.exists():
            if legacy.stat().st_nlink != 1:
                raise ValueError("Refuse to retire an aliased legacy guardian")
            legacy.unlink()
    return helper


def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=path.parent, prefix=".writing-")
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(value, stream, indent=2)
            stream.write("\n")
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def read_lock(path):
    return validate_lock(json.loads(Path(path).read_text()))


def validate_lock(lock):
    if (
        not isinstance(lock, dict)
        or lock.get("schema") != 1
        or lock.get("upstream") != UPSTREAM
        or lock.get("target") != "arm64-mac"
        or not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", lock.get("version", ""))
        or any(not re.fullmatch(r"[0-9a-f]{40}", lock.get(key, "")) for key in ("commit", "depot_tools_commit"))
    ):
        raise ValueError("Invalid Chromium lock: an exact official upstream commit and tool pin are required")
    return lock


def signing_identity():
    path = LOCAL / "signing.json"
    if not path.exists():
        raise ValueError(
            "Configure .local/signing.json with your code-signing certificate's SHA-1 identity before building"
        )
    identity = json.loads(path.read_text()).get("identity")
    if not isinstance(identity, str) or not re.fullmatch(r"[0-9a-fA-F]{40}", identity):
        raise ValueError("Signing identity must be a certificate SHA-1 fingerprint; ad hoc signing is not allowed")
    return identity.upper()


def inputs(lock):
    files = [ROOT / "Package.swift"] + sorted((ROOT / "tools").glob("*.py"))
    files += [ROOT / "tools/macos_application.swift", ROOT / "tools/macos_branding.swift"]
    for directory in (
        "core/Sources",
        "core/Tests",
        "platforms/ios/Sources/AvenWebKit",
        "platforms/macos/Sources",
        "platforms/macos/Tests",
        MAC_CHROMIUM / "bridge",
        MAC_CHROMIUM / "embedder",
        "chromium/adblock",
        "network/vpn",
        "assets/icons",
        MAC_CHROMIUM / "patches",
        "tools/tests",
        "tools/fixtures",
    ):
        files += sorted(p for p in (ROOT / directory).rglob("*") if p.is_file() and "__pycache__" not in p.parts)
    files.extend(ROOT / path for path in (*SHARED_EMBEDDER_FILES, PDF_VIEWER, PLATFORM_CODECS, FFMPEG_ADTS))
    files += [ROOT / MAC_CHROMIUM / "args.gn", ROOT / "assets/aven-icon/fold/ivory.icns"]
    files += sorted((ROOT / "assets/aven-icon/fold").glob("*.png"))
    manifest = {str(p.relative_to(ROOT)): digest(p) for p in files}
    manifest["custos"] = custos_inputs()
    if canvas := canvas_inputs():
        manifest["canvas"] = canvas
    manifest["lock"] = lock
    manifest["signing_identity"] = signing_identity()
    profile = json.loads((LOCAL / "signing.json").read_text()).get("provisioning_profile")
    manifest["signing_profile"] = digest(Path(profile)) if profile else None
    manifest["toolchain"] = {
        "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True),
        "sdk": subprocess.check_output(["xcrun", "--show-sdk-build-version"], text=True),
        "swift": subprocess.check_output(["swift", "--version"], text=True),
        "rust": subprocess.check_output(["rustc", "--version"], text=True),
    }
    return hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()


def native_inputs(lock):
    files = [ROOT / path for path in (*SHARED_EMBEDDER_FILES, PDF_VIEWER, PLATFORM_CODECS, FFMPEG_ADTS)]
    files.append(ROOT / MAC_CHROMIUM / "args.gn")
    for directory in (MAC_CHROMIUM / "bridge", MAC_CHROMIUM / "embedder", "chromium/adblock", MAC_CHROMIUM / "patches"):
        files += sorted(path for path in (ROOT / directory).rglob("*") if path.is_file())
    # Keep native receipt keys stable when the same Chromium inputs move within the repository.
    manifest = {str(path.relative_to(ROOT)).removeprefix("platforms/macos/"): digest(path) for path in files}
    manifest.update(
        lock=lock,
        signing_identity=signing_identity(),
        toolchain={
            "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True),
            "sdk": subprocess.check_output(["xcrun", "--show-sdk-build-version"], text=True),
            "rust": subprocess.check_output(["rustc", "--version"], text=True),
        },
    )
    return hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()


def managed_path():
    """Resolve real tools only inside an admitted session or product adapter."""
    shims = Path.home() / ".local/share/aven-build-guard/bin"
    return os.pathsep.join(p for p in os.environ["PATH"].split(os.pathsep) if Path(p) != shims)


def environment(use_depot_tools=False):
    env = dict(os.environ, PATH=managed_path())
    if use_depot_tools:
        env["PATH"] += os.pathsep + str(LOCAL / "depot_tools")
    env.update(DEPOT_TOOLS_UPDATE="0", DEPOT_TOOLS_METRICS="0")
    return env


def run(*args, cwd=ROOT, capture=False):
    command = list(map(str, args))
    tool_index = 1 if command[0] == "caffeinate" else 0
    depot_tools = LOCAL / "depot_tools"
    if command[tool_index] in {"autoninja", "gclient", "gn"}:
        command[tool_index] = str(depot_tools / command[tool_index])
    use_depot_tools = Path(command[tool_index]).parent == depot_tools
    print("+", " ".join(command), flush=True)
    return subprocess.run(
        command,
        cwd=cwd,
        env=environment(use_depot_tools),
        check=True,
        text=True,
        stdout=subprocess.PIPE if capture else None,
    ).stdout


def workspace(lock):
    return LOCAL / "engines" / lock["commit"]


def require_head(path, commit):
    actual = run("git", "rev-parse", "HEAD", cwd=path, capture=True).strip()
    if actual != commit:
        raise ValueError(f"Revision mismatch at {path}: expected {commit}, found {actual}")


def ensure_tools(lock):
    tools = LOCAL / "depot_tools"
    if not tools.exists():
        run("git", "clone", "https://chromium.googlesource.com/chromium/tools/depot_tools.git", tools)
        run("git", "checkout", "--detach", lock["depot_tools_commit"], cwd=tools)
    require_head(tools, lock["depot_tools_commit"])
    run("git", "diff", "HEAD", "--quiet", cwd=tools)
    if run("git", "ls-files", "--others", "--exclude-standard", cwd=tools, capture=True).strip():
        raise ValueError("The depot_tools checkout contains untracked source files")
    if not (tools / "python3_bin_reldir.txt").exists():
        run(tools / "ensure_bootstrap")


def sync(lock):
    if sys.platform != "darwin" or os.uname().machine != "arm64":
        raise ValueError("This build currently targets Apple Silicon macOS")
    ensure_tools(lock)
    work = workspace(lock)
    work.mkdir(parents=True, exist_ok=True)
    if (work / "prepared.json").exists():
        require_head(work / "src", lock["commit"])
        print("Already prepared; dependencies will not be rewritten underneath a patched build.")
        return
    if shutil.disk_usage(work).free < 100 * 1024**3:
        raise ValueError("Less than 100 GiB free: make room before continuing Chromium sync")
    config = (
        "solutions = "
        + repr(
            [
                dict(
                    name="src",
                    url=UPSTREAM,
                    managed=False,
                    custom_deps={},
                    custom_vars={"checkout_pgo_profiles": False},
                )
            ]
        )
        + "\n"
    )
    (work / ".gclient").write_text(config)
    run("caffeinate", "gclient", "sync", "--no-history", "--revision", "src@" + lock["commit"], "--jobs=12", cwd=work)
    require_head(work / "src", lock["commit"])


def verify_ffmpeg_patch(work, state):
    """Allow only the reviewed ADTS demuxer edits in this nested checkout."""
    repo = work / "src/third_party/ffmpeg"
    if not state or "ffmpeg_patch" not in state:
        if run("git", "diff", "--no-renames", "HEAD", "--name-only", "-z", cwd=repo, capture=True):
            raise ValueError("FFmpeg checkout has unrecognized edits")
        return None
    saved = work / "applied-ffmpeg.patch"
    if digest(saved) != state["ffmpeg_patch"]:
        raise ValueError("Modified FFmpeg patch receipt")
    if __package__:
        from . import platform_codecs
    else:
        import platform_codecs

    platform_codecs.verify_ffmpeg_edits(repo, saved)
    return saved


def unpatch_ffmpeg(work):
    """Remove our exact changes before gclient advances a dependency."""
    state = json.loads((work / "prepared.json").read_text())
    if "ffmpeg_patch" in state:
        saved = verify_ffmpeg_patch(work, state)
        run("git", "apply", "--reverse", saved, cwd=work / "src/third_party/ffmpeg")


def prepare_ffmpeg(work, state):
    repo = work / "src/third_party/ffmpeg"
    patch = ROOT / FFMPEG_ADTS
    saved = verify_ffmpeg_patch(work, state)
    if saved and saved.read_bytes() == patch.read_bytes():
        return digest(saved)
    if saved:
        run("git", "apply", "--reverse", saved, cwd=repo)
    try:
        run("git", "apply", patch, cwd=repo)
    except subprocess.CalledProcessError:
        if saved:
            run("git", "apply", saved, cwd=repo)
        raise
    shutil.copyfile(patch, work / "applied-ffmpeg.patch")
    receipt = digest(patch)
    verify_ffmpeg_patch(work, {"ffmpeg_patch": receipt})
    return receipt


def prepare(lock):
    work = workspace(lock)
    src = work / "src"
    require_head(src, lock["commit"])
    build_adblock()
    sdk = Path(
        subprocess.check_output(
            [sys.executable, ROOT / "chromium/adblock/sdk.py"],
            env=dict(os.environ, CARGO_HOME=str(LOCAL / "cargo-home")),
            text=True,
        ).strip()
    )
    state_path = work / "prepared.json"
    state = json.loads(state_path.read_text()) if state_path.exists() else None
    difference = run("git", "diff", "HEAD", "--binary", cwd=src, capture=True)
    difference_hash = hashlib.sha256(difference.encode()).hexdigest()
    if difference and (state is None or difference_hash != state["diff"]):
        raise ValueError("Chromium has unrecognized source edits; preserve them before preparing this checkout")
    patches = [ROOT / MAC_CHROMIUM / "patches/native-ui.patch", ROOT / PDF_VIEWER, ROOT / PLATFORM_CODECS]
    patch = b"".join(path.read_bytes() for path in patches)
    saved_patch = work / "applied.patch"
    if state is None or state["patch"] != hashlib.sha256(patch).hexdigest():
        if state:
            run("git", "apply", "--reverse", "--check", saved_patch, cwd=src)
            run("git", "apply", "--reverse", saved_patch, cwd=src)
        try:
            run("git", "apply", "--check", *patches, cwd=src)
            run("git", "apply", *patches, cwd=src)
        except subprocess.CalledProcessError:
            if state:
                run("git", "apply", saved_patch, cwd=src)
            raise
        saved_patch.write_bytes(patch)
    ffmpeg_patch = prepare_ffmpeg(work, state)
    overlay = src / "aven_embedder"
    if overlay.exists():
        current = {str(p.relative_to(overlay)): digest(p) for p in overlay.rglob("*") if p.is_file()}
        if state is None or current != state["overlay"]:
            raise ValueError("Engine overlay has local edits; refusing to replace it")
        shutil.rmtree(overlay)
    shutil.copytree(ROOT / MAC_CHROMIUM / "embedder", overlay)
    for name in (
        "lorica_sdk.h",
        "lorica_signals.h",
        "lorica_request.h",
        "lorica_loader.inc",
        "lorica_fingerprint.inc",
        "lorica_workers.h",
        "lorica_canvas.mojom",
        "lorica_canvas_broker.h",
        "lorica_canvas_broker.inc",
        "lorica_blink.h",
        "lorica_gl_transfer.h",
        "lorica_webgpu.h",
        "lorica_blink.inc",
        "lorica_youtube_player.h",
        "lorica_youtube_player_script.inc",
        "cosmetic_matches.h",
        "cosmetic_page.h",
        "cosmetic_renderer.h",
        "navigation_privacy.cc",
        "navigation_privacy.h",
        "site_privacy.cc",
        "site_privacy.h",
    ):
        shutil.copy2(sdk / name, overlay / name)
    for path in SHARED_EMBEDDER_FILES:
        shutil.copy2(ROOT / path, overlay / path.name)
    shutil.copy2(ROOT / MAC_CHROMIUM / "bridge/include/AvenBridge.h", overlay / "AvenBridge.h")
    shutil.copy2(
        LOCAL / "adblock-target/aarch64-apple-darwin/release/libaven_adblock.dylib", overlay / "libaven_adblock.dylib"
    )
    difference = run("git", "diff", "HEAD", "--binary", cwd=src, capture=True)
    build_dir = state.get("build_dir", "out/Aven") if state else "out/Aven"
    atomic_json(
        state_path,
        {
            "diff": hashlib.sha256(difference.encode()).hexdigest(),
            "build_dir": build_dir,
            "patch": hashlib.sha256(patch).hexdigest(),
            "ffmpeg_patch": ffmpeg_patch,
            "overlay": {str(p.relative_to(overlay)): digest(p) for p in overlay.rglob("*") if p.is_file()},
        },
    )
    out = src / build_dir
    out.mkdir(parents=True, exist_ok=True)
    stage_file(overlay / "libaven_adblock.dylib", out / "libaven_adblock.dylib")
    (out / "args.gn").write_bytes((ROOT / MAC_CHROMIUM / "args.gn").read_bytes())
    return src, out


def build_adblock():
    # Test intermediates expire before the release build. Keep the staged
    # native library at its established path for the Chromium overlay.
    # Unpacked public relinking kits have no Git metadata or shared lease.
    managed = (ROOT / ".git").exists() and os.environ.get("GITHUB_ACTIONS") != "true"
    runner = (sys.executable, ROOT / "tools/build_sessions.py", "run") if managed else ()
    for command in [
        (*runner, "cargo", "test"),
        ("cargo", "build", "--release", "--target", "aarch64-apple-darwin"),
    ]:
        run(
            "env",
            "CARGO_HOME=" + str(LOCAL / "cargo-home"),
            "CARGO_TARGET_DIR=" + str(LOCAL / "adblock-target"),
            "MACOSX_DEPLOYMENT_TARGET=13.0",
            *command,
            "--locked",
            "--manifest-path",
            ROOT / "chromium/adblock/Cargo.toml",
        )


def compile_browser_icon_catalog(icon, directory):
    """Build the named macOS app icon from the same Fold artwork as the file fallback."""
    assets = directory / "Aven.xcassets"
    assets.mkdir()
    unpacked = directory / "AppIcon.iconset"
    run("iconutil", "--convert", "iconset", "--output", unpacked, icon)
    images = assets / "AppIcon.appiconset"
    unpacked.rename(images)
    entries = []
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            points = f"{size}x{size}"
            suffix = "@2x" if scale == 2 else ""
            name = f"icon_{points}{suffix}.png"
            if not (images / name).is_file():
                raise ValueError(f"Missing Aven icon rendition: {name}")
            entries.append({"idiom": "mac", "size": points, "scale": f"{scale}x", "filename": name})
    (images / "Contents.json").write_text(json.dumps({"images": entries, "info": {"version": 1, "author": "Aven"}}))
    # The Finder document declarations use a separate badge, not the primary AppIcon.
    badge = assets / "Icon.iconset"
    badge.mkdir()
    for filename in ("icon_256x256.png", "icon_256x256@2x.png"):
        shutil.copyfile(images / filename, badge / filename)
    run(
        "xcrun",
        "actool",
        assets,
        "--compile",
        directory,
        "--platform",
        "macosx",
        "--minimum-deployment-target",
        "14.0",
        "--app-icon",
        "AppIcon",
        "--output-partial-info-plist",
        directory / "Info.plist",
        capture=True,
    )
    catalog = directory / "Assets.car"
    metadata = json.loads(run("xcrun", "assetutil", "--info", catalog, capture=True))
    for name, sizes in (("AppIcon", [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024]), ("Icon", [256, 512])):
        found = [
            item["PixelWidth"] for item in metadata if item.get("AssetType") == "Icon Image" and item["Name"] == name
        ]
        if sorted(found) != sizes:
            raise ValueError(f"Missing macOS {name} renditions: {found}")
    return catalog


def stage_engine_artwork(app, lock, directory):
    import macos_branding

    run("xcrun", "swift", ROOT / "tools/macos_branding.swift", ROOT / "assets/aven-icon/fold", directory)
    return macos_branding.stage_resources(app, workspace(lock), directory, stage_file)


def stage_dock_tile(app, *, nightly=False):
    """Build the standalone AppKit plug-in loaded by the Dock after Aven quits."""
    contents = app / "Contents/PlugIns" / DOCK_PLUGIN / "Contents"
    executable = contents / "MacOS/AvenDockTile"
    info_path = contents / "Info.plist"
    if contents.resolve() != app.resolve() / "Contents/PlugIns" / DOCK_PLUGIN / "Contents" or any(
        path.is_symlink() for path in (executable.parent, executable, info_path)
    ):
        raise ValueError("Refuse an aliased Dock tile destination")
    executable.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as directory:
        binary = Path(directory) / "AvenDockTile"
        # Both bundles can be loaded into the same Dock process.
        principal = "AvenNightlyDockTile" if nightly else "AvenDockTile"
        identifier = "dev.aven.browser.nightly" if nightly else "dev.aven.browser"
        run(
            "xcrun",
            "clang",
            "-bundle",
            "-fobjc-arc",
            "-Os",
            "-mmacosx-version-min=14.0",
            "-framework",
            "AppKit",
            *([f"-DAvenDockTile={principal}"] if nightly else []),
            ROOT / "platforms/macos/Sources/AvenDockTile/AvenDockTile.m",
            "-o",
            binary,
        )
        changed = stage_file(binary, executable)
        info = Path(directory) / "Info.plist"
        info.write_bytes(
            plistlib.dumps(
                {
                    "CFBundleIdentifier": identifier + ".docktile",
                    "CFBundlePackageType": "BNDL",
                    "CFBundleExecutable": "AvenDockTile",
                    "CFBundleVersion": AVEN_VERSION,
                    "NSPrincipalClass": principal,
                }
            )
        )
        changed |= stage_file(info, info_path)
    return changed


def configure_folio_documents(info, enabled):
    identifier = "dev.aven.folio"
    for key, field, value in (
        ("UTExportedTypeDeclarations", "UTTypeIdentifier", identifier),
        ("CFBundleDocumentTypes", "LSItemContentTypes", [identifier]),
    ):
        if key in info:
            info[key] = [item for item in info[key] if item.get(field) != value]
            if not info[key]:
                del info[key]
    if enabled:
        info.setdefault("UTExportedTypeDeclarations", []).append(
            {
                "UTTypeIdentifier": identifier,
                "UTTypeDescription": "Aven Folio",
                "UTTypeConformsTo": ["public.data", "public.content"],
                "UTTypeTagSpecification": {"public.filename-extension": ["folio"]},
            }
        )
        info.setdefault("CFBundleDocumentTypes", []).append(
            {
                "CFBundleTypeName": "Aven Folio",
                "CFBundleTypeRole": "Viewer",
                "LSHandlerRank": "Owner",
                "LSItemContentTypes": [identifier],
            }
        )


def stage_browser_branding(app, lock, *, development=False, nightly=False):
    bundles = [app]
    for helper in sorted(app.rglob("*.app")):
        info = plistlib.loads((helper / "Contents/Info.plist").read_bytes())
        if info.get("CFBundleIdentifier", "").endswith(".AlertNotificationService"):
            bundles.append(helper)
    if len(bundles) == 1:
        raise ValueError("Notification helper bundles are missing; browser branding is incomplete")
    changed = stage_dock_tile(app, nightly=nightly)
    icons = app / "Contents/Resources/AvenIcons"
    icons.mkdir(exist_ok=True)
    for name in ("ivory", "cobalt", "midnight", "ember"):
        changed |= stage_file(ROOT / f"assets/aven-icon/fold/{name}.png", icons / f"{name}.png")
    icon = ROOT / "assets/aven-icon/fold/ivory.icns"
    # Chromium ships an icon-only catalog alongside app.icns. System surfaces can use
    # either resource independently of the Dock's runtime image and CFBundleIconFile.
    with tempfile.TemporaryDirectory() as directory:
        catalog = compile_browser_icon_catalog(icon, Path(directory))
        changed |= stage_engine_artwork(app, lock, Path(directory))
        for bundle in bundles:
            resources = bundle / "Contents/Resources"
            for source, name in ((catalog, "Assets.car"), (icon, "Aven.icns"), (icon, "app.icns")):
                target = resources / name
                changed |= stage_file(source, target)
                if target.is_symlink() or digest(target) != digest(source):
                    raise ValueError(f"Incorrect macOS branding at {target}")
    for bundle in bundles:
        info_path = bundle / "Contents/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        previous = info.copy()
        info["CFBundleIconName"] = "AppIcon"
        info["CFBundleIconFile"] = "Aven.icns"
        if bundle == app:
            canvas = canvas_root()
            configure_folio_documents(info, bool(canvas and (canvas / "render/src/export/mod.rs").is_file()))
            for key in ("UTExportedTypeDeclarations", "UTImportedTypeDeclarations"):
                for declaration in info.get(key, []):
                    badge = declaration.get("UTTypeIcons", {}).get("UTTypeIconBadgeName")
                    if badge and badge != "Icon":
                        raise ValueError(f"Unsupported macOS document icon badge: {badge}")
            info["NSDockTilePlugIn"] = DOCK_PLUGIN
            info["LSMinimumSystemVersion"] = "14.0"
            info["CFBundleShortVersionString"] = AVEN_VERSION
            info["CFBundleVersion"] = AVEN_VERSION
            info["NSHumanReadableCopyright"] = "Copyright © 2026 Quiddance, LLC. All rights reserved."
            info["AvenDevelopmentBuild"] = development
        if info != previous:
            info_path.write_bytes(plistlib.dumps(info))
            changed = True
    return changed


def signing_targets(app):
    app = app.resolve()
    runtime = app.parent
    bundles = sorted(
        [*app.rglob("*.app"), *app.rglob("*.framework"), *app.rglob("*.docktileplugin")],
        key=lambda path: len(path.parts),
        reverse=True,
    ) + [app]
    executables = set()
    for bundle in bundles:
        if not bundle.resolve().is_relative_to(runtime):
            raise ValueError("Signing target escapes the runtime directory")
        is_app = bundle.suffix in (".app", ".docktileplugin")
        info = plistlib.loads((bundle / ("Contents/Info.plist" if is_app else "Resources/Info.plist")).read_bytes())
        executable = (bundle / ("Contents/MacOS" if is_app else "") / info["CFBundleExecutable"]).resolve()
        if not executable.is_relative_to(runtime) or not executable.is_file():
            raise ValueError("Bundle executable is missing or escapes the runtime directory")
        executables.add(executable)
    leaves = set()
    paths = [*app.rglob("*"), *runtime.glob("*.dylib"), *runtime.glob("*.so")]
    for path in paths:
        resolved = path.resolve()
        if not resolved.is_relative_to(runtime) or (path.is_symlink() and not path.exists()):
            raise ValueError("Signing target escapes the runtime directory or is a broken link")
        if not path.is_file() or resolved in executables or resolved in leaves:
            continue
        with resolved.open("rb") as stream:
            magic = stream.read(4)
        if magic in (
            b"\xcf\xfa\xed\xfe",
            b"\xfe\xed\xfa\xcf",
            b"\xca\xfe\xba\xbe",
            b"\xbe\xba\xfe\xca",
            b"\xca\xfe\xba\xbf",
            b"\xbf\xba\xfe\xca",
        ):
            leaves.add(resolved)
    return sorted(leaves) + bundles


def verify_signatures(app, identity):
    run(
        "codesign",
        "--verify",
        "--deep",
        "--strict",
        "--test-requirement",
        '=certificate leaf = H"' + identity + '"',
        *signing_targets(app),
    )


BROWSER_PASSKEYS = "com.apple.developer.web-browser.public-key-credential"


def signing_certificate_sha256(identity):
    """Resolve the codesign selector to one certificate fingerprint, without exporting keys."""
    inventory = subprocess.check_output(["/usr/bin/security", "find-certificate", "-a", "-Z"])
    # macOS prints both fingerprints together for each public certificate.
    pairs = re.findall(rb"^SHA-256 hash: ([0-9A-Fa-f]{64})\nSHA-1 hash: ([0-9A-Fa-f]{40})$", inventory, re.MULTILINE)
    selected = identity.upper().encode("ascii")
    matches = {digest.upper() for digest, selector in pairs if selector.upper() == selected}
    if len(matches) != 1:
        raise ValueError("The signing identity must select exactly one certificate")
    return bytes.fromhex(matches.pop().decode("ascii"))


def security_entitlements(app, identity):
    """Allow only Aven's Keychain group and explicitly provisioned browser capabilities."""
    configuration = LOCAL / "signing.json"
    profile = json.loads(configuration.read_text()).get("provisioning_profile") if configuration.exists() else None
    if not profile:
        return None
    profile = Path(profile)
    if not profile.is_absolute() or not profile.is_file() or profile.stat().st_size > 1024 * 1024:
        raise ValueError("Invalid Mac provisioning profile")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    decoded = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", str(profile)]))
    allowed = decoded.get("Entitlements", {})
    team = allowed.get("com.apple.developer.team-identifier", "")
    identifier = team + "." + info["CFBundleIdentifier"]

    def matches(pattern):
        return isinstance(pattern, str) and (
            pattern == identifier or (pattern.endswith(".*") and identifier.startswith(pattern[:-1]))
        )

    expires = decoded.get("ExpirationDate")
    if (
        "OSX" not in decoded.get("Platform", [])
        or not re.fullmatch(r"[A-Z0-9]{10}", team)
        or not matches(allowed.get("com.apple.application-identifier"))
        or not any(matches(group) for group in allowed.get("keychain-access-groups", []))
        or not isinstance(expires, datetime.datetime)
        or expires.replace(tzinfo=datetime.timezone.utc) <= datetime.datetime.now(datetime.timezone.utc)
        or signing_certificate_sha256(identity)
        not in {hashlib.sha256(cert).digest() for cert in decoded.get("DeveloperCertificates", [])}
    ):
        raise ValueError("Mac profile must authorize this app, signing certificate and Keychain group")
    entitlements = {
        "com.apple.application-identifier": identifier,
        "com.apple.developer.team-identifier": team,
        "keychain-access-groups": [identifier],
    }
    # Only an explicit Boolean grant belongs in the signed browser.
    if allowed.get(BROWSER_PASSKEYS) is True:
        schemes = {
            scheme for handler in info.get("CFBundleURLTypes", []) for scheme in handler.get("CFBundleURLSchemes", [])
        }
        if (
            info["CFBundleIdentifier"] != "dev.aven.browser"
            or allowed["com.apple.application-identifier"] != identifier
            or not {"http", "https"}.issubset(schemes)
        ):
            raise ValueError("Browser passkeys require an explicit Aven Mac profile and HTTP and HTTPS handlers")
        entitlements[BROWSER_PASSKEYS] = True
    stage_file(profile, app / "Contents/embedded.provisionprofile")
    destination = LOCAL / "security-signing.entitlements"
    destination.write_bytes(plistlib.dumps(entitlements))
    return destination


def verify_browser_passkeys(app, entitlements):
    """A reused runtime must neither retain an old grant nor lose a configured one."""
    expected = entitlements is not None and plistlib.loads(entitlements.read_bytes()).get(BROWSER_PASSKEYS) is True
    data = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", str(app)])
    signed = plistlib.loads(data) if data else {}
    if (expected and signed.get(BROWSER_PASSKEYS) is not True) or (not expected and BROWSER_PASSKEYS in signed):
        raise ValueError("Signed browser passkey capability differs from the configured Mac profile")


def sign_code(targets, identity):
    for target in targets:
        # Regenerate the designated requirement: preserving an ad hoc requirement would retain its build hash.
        entitlements = security_entitlements(target, identity) if target.name == "Aven.app" else None
        run(
            "codesign",
            "--force",
            "--sign",
            identity,
            "--timestamp=none",
            "--preserve-metadata=flags" if entitlements else "--preserve-metadata=entitlements,flags",
            "--generate-entitlement-der",
            *(["--entitlements", entitlements] if entitlements else []),
            *(
                ["--options", "runtime"]
                if target.name == "CustosGuardian" or target.suffix == ".docktileplugin"
                else []
            ),
            target,
        )
        if target.name == "Aven.app":
            verify_browser_passkeys(target, entitlements)


def sign_browser(app, identity):
    sign_code(signing_targets(app), identity)
    verify_signatures(app, identity)


def designated_requirement(app):
    output = run("codesign", "-d", "-r-", app, capture=True)
    for line in output.splitlines():
        if line.startswith("designated => ") and "cdhash" not in line:
            return line.removeprefix("designated => ")
    raise ValueError("Aven is missing a stable certificate-based designated requirement")


def build(lock):
    identity = signing_identity()
    ensure_tools(lock)
    src, out = prepare(lock)
    relative_out = out.relative_to(src)
    run("gn", "gen", relative_out, "--fail-on-unused-args", cwd=src)
    run("caffeinate", "autoninja", "-C", relative_out, "-j", "16", "chrome", cwd=src)
    build_custos()
    build_canvas()
    run("swift", "build", "--scratch-path", str(LOCAL / "swift-build"), "--product", "AvenUI")
    run("swift", "build", "--scratch-path", str(LOCAL / "swift-build"), "--product", "CustosGuardian")
    bin_path = Path(
        run("swift", "build", "--scratch-path", str(LOCAL / "swift-build"), "--show-bin-path", capture=True).strip()
    )
    app = out / "Aven.app"
    stage_file(bin_path / "libAvenUI.dylib", app / "Contents/Frameworks/AvenUI.dylib")
    stage_swift_resources(bin_path, app)
    stage_profile_storage_helper(bin_path, app)
    import vpn

    vpn.stage(app)
    # Brand and sign a copy to keep the engine's generated icon resources intact.
    app = snapshot(app)
    stage_browser_branding(app, lock)
    sign_browser(app, identity)
    return app


def artifacts(app):
    required = [app / "Contents/MacOS/Aven", app / "Contents/Frameworks/AvenUI.dylib"]
    if not all(path.is_file() for path in required):
        raise ValueError("The browser executable or native UI is missing")
    paths = list(app.rglob("*"))
    for suffix in ("*.dylib", "*.so", "*.pak", "*.bin", "*.dat"):
        paths += list(app.parent.glob(suffix))
    result = {}
    for path in paths:
        if path.is_symlink():
            if not path.exists() or not path.resolve().is_relative_to(app.parent.resolve()):
                raise ValueError(f"Broken or external runtime link: {path}")
            result[str(path.absolute())] = hashlib.sha256(("link:" + os.readlink(path)).encode()).hexdigest()
        if path.is_file():
            resolved = path.resolve()
            if not resolved.is_relative_to(app.parent.resolve()):
                raise ValueError(f"Runtime file points outside the build snapshot: {path}")
            result[str(resolved)] = digest(resolved)
    return result


def snapshot(app):
    directory = LOCAL / "verified"
    directory.mkdir(exist_ok=True)
    destination = Path(tempfile.mkdtemp(prefix="build-", dir=directory))
    try:
        # APFS copy-on-write preserves the complete component-build layout without hard links.
        run("cp", "-cR", app.parent, destination / "out")
        return destination / "out" / app.name
    except Exception:
        shutil.rmtree(destination)
        raise


def require_stopped(pattern, message):
    result = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True)
    if result.returncode == 0:
        raise ValueError(message)
    if result.returncode != 1:
        raise subprocess.CalledProcessError(result.returncode, result.args, stderr=result.stderr)


def develop(lock, smoke=False):
    before = inputs(lock)
    baseline = json.loads((LOCAL / "accepted.json").read_text())
    validate_receipt(baseline, lock, baseline.get("inputs"))
    identity = signing_identity()
    native = native_inputs(lock)
    if baseline.get("signing_identity") != identity or baseline.get("native_inputs") != native:
        raise ValueError(
            "Native engine, bridge, toolchain, or signing identity changed; run full verify and accept first"
        )
    build_custos()
    build_canvas()
    run("swift", "build", "--scratch-path", str(LOCAL / "swift-build"), "--product", "AvenUI")
    run("swift", "build", "--scratch-path", str(LOCAL / "swift-build"), "--product", "CustosGuardian")
    run("swift", "test", "--scratch-path", str(LOCAL / "swift-build"))
    bin_path = Path(
        run("swift", "build", "--scratch-path", str(LOCAL / "swift-build"), "--show-bin-path", capture=True).strip()
    )
    directory = LOCAL / "development"
    app = (directory / "out/Aven.app").resolve()
    require_stopped(
        "^" + re.escape(str(app / "Contents/MacOS/Aven")) + "( |$)",
        "Quit the development Aven instance before updating its signed bundle",
    )
    state_path = directory / "receipt.json"
    state = json.loads(state_path.read_text()) if state_path.exists() else {}
    reuse = (
        state.get("passed") is True
        and state.get("base_app") == baseline["app"]
        and app.exists()
        and artifacts(app) == state.get("artifacts")
    )
    atomic_json(state_path, {"passed": False, "profile": "development"})
    if not reuse:
        print("Preparing development runtime from the verified engine baseline", flush=True)
        if (directory / "out").exists():
            shutil.rmtree(directory / "out")
        run("cp", "-cR", Path(baseline["app"]).parent, directory / "out")
    ui = app / "Contents/Frameworks/AvenUI.dylib"
    stage_file(bin_path / "libAvenUI.dylib", ui)
    stage_swift_resources(bin_path, app)
    helper = stage_profile_storage_helper(bin_path, app)
    import vpn

    vpn_helper = vpn.stage(app)
    stage_browser_branding(app, lock, development=True)
    # Keep engine libraries at stable paths and leave their signatures untouched for fast macOS startup.
    targets = [
        target
        for target in signing_targets(app)
        if target in (ui, helper, vpn_helper)
        or target.is_relative_to(app / "Contents/Frameworks/VPN")
        or target.suffix in (".app", ".framework", ".docktileplugin")
    ]
    sign_code(targets, identity)
    run(
        "codesign",
        "--verify",
        "--deep",
        "--strict",
        "--test-requirement",
        '=certificate leaf = H"' + identity + '"',
        app,
    )
    if designated_requirement(app) != baseline.get("designated_requirement"):
        raise ValueError("Development build changed the verified browser's signing identity")
    checks = ["native-baseline", "swift-build", "swift-tests", "signed-bundle"]
    if smoke:
        run("python3", "tools/smoke.py", app, lock["version"])
        checks.append("renderer-smoke")
    if before != inputs(lock):
        raise ValueError("Sources changed during development build; rerun dev")
    atomic_json(
        state_path,
        {
            "passed": True,
            "profile": "development",
            "app": str(app),
            "base_app": baseline["app"],
            "inputs": before,
            "native_inputs": native,
            "lock": lock,
            "signing_identity": identity,
            "artifacts": artifacts(app),
            "checks": checks,
        },
    )
    print("Development build ready:", app, flush=True)
    return app


def check_dependency_clean(path, work, revisions):
    try:
        run("git", "diff", "HEAD", "--quiet", "--ignore-submodules=all", cwd=path)
    except subprocess.CalledProcessError as error:
        raise ValueError(f"Dependency contains edited tracked files: {path}") from error
    # DEPS can override a parent's gitlink; its nested checkout is verified separately.
    changed = run("git", "diff", "HEAD", "--name-only", "-z", "--ignore-submodules=none", cwd=path, capture=True)
    for child in filter(None, changed.split("\0")):
        name = str((path / child).relative_to(work))
        if name not in revisions:
            raise ValueError(f"Changed nested dependency has no verified DEPS entry: {name}")


def check_source(lock):
    work = workspace(lock)
    src = work / "src"
    require_head(src, lock["commit"])
    state = json.loads((work / "prepared.json").read_text())
    difference = run("git", "diff", "HEAD", "--binary", cwd=src, capture=True)
    overlay = src / "aven_embedder"
    if (
        hashlib.sha256(difference.encode()).hexdigest() != state["diff"]
        or {str(p.relative_to(overlay)): digest(p) for p in overlay.rglob("*") if p.is_file()} != state["overlay"]
    ):
        raise ValueError("Prepared Chromium sources changed outside the patch and overlay inputs")
    maps = []
    for actual in (False, True):
        output = work / ("actual-dependencies.json" if actual else "expected-dependencies.json")
        args = ["gclient", "revinfo", "--ignore-dep-type=cipd", "--ignore-dep-type=gcs", "--output-json", output]
        if actual:
            args.append("--actual")
        run(*args, cwd=work)
        maps.append(json.loads(output.read_text()))
    expected, actual = maps
    for name, entry in actual.items():
        path = (work / name).resolve()
        if not path.is_relative_to(work.resolve()):
            raise ValueError("Dependency path escapes the checkout")
        pinned = expected.get(name, {}).get("rev")
        if path != src and (not re.fullmatch(r"[0-9a-f]{40}", pinned or "") or pinned != entry.get("rev")):
            raise ValueError(f"Dependency revision differs from DEPS: {name}")
        if path != src and (path / ".git").exists():
            if path == (src / "third_party/ffmpeg").resolve() and "ffmpeg_patch" in state:
                verify_ffmpeg_patch(work, state)
            else:
                check_dependency_clean(path, work, actual)
    return actual


def verify(lock):
    before = inputs(lock)
    report_path = workspace(lock) / "verification.json"
    atomic_json(report_path, {"passed": False, "inputs": before, "lock": lock})
    app = build(lock)
    identity = signing_identity()
    requirement = designated_requirement(app)
    accepted = LOCAL / "accepted.json"
    if accepted.exists():
        previous = json.loads(accepted.read_text())
        if previous.get("signing_identity") == identity and previous.get("designated_requirement") != requirement:
            raise ValueError("Aven's signing requirement changed; Keychain identity continuity is broken")
    dependencies = check_source(lock)
    run("python3", "-m", "unittest", "discover", "-s", "tools/tests")
    run("swift", "test", "--scratch-path", str(LOCAL / "swift-build"))
    run("python3", "tools/smoke.py", app, lock["version"])
    if before != inputs(lock):
        raise ValueError("Sources or verification inputs changed during the run; verify again")
    if dependencies != check_source(lock):
        raise ValueError("Dependency revisions changed during verification")
    tested_artifacts = {str(Path(path).relative_to(app.parent)): value for path, value in artifacts(app).items()}
    frozen = snapshot(app)
    frozen_artifacts = artifacts(frozen)
    if tested_artifacts != {
        str(Path(path).relative_to(frozen.parent)): value for path, value in frozen_artifacts.items()
    }:
        raise ValueError("Runtime artifacts changed while taking the verified build snapshot")
    run("python3", "tools/smoke.py", frozen, lock["version"])
    run("python3", "tools/smoke.py", frozen, lock["version"], "--website-profiles-only")
    verify_signatures(frozen, identity)
    if designated_requirement(frozen) != requirement:
        raise ValueError("Saved build's signing requirement differs from the tested build")
    if artifacts(frozen) != frozen_artifacts or inputs(lock) != before:
        raise ValueError("Verified snapshot or source inputs changed during its runtime check")
    receipt = {
        "passed": True,
        "inputs": before,
        "lock": lock,
        "artifacts": frozen_artifacts,
        "app": str(frozen),
        "signing_identity": identity,
        "designated_requirement": requirement,
        "native_inputs": native_inputs(lock),
        "dependencies": dependencies,
        "custos_inputs": custos_inputs(),
        "checks": [
            "patch-application",
            "dependency-revisions",
            "native-build",
            "swift-tests",
            "update-tool-tests",
            "renderer-smoke",
            "snapshot-smoke",
        ],
    }
    atomic_json(report_path, receipt)
    print("Verification passed:", report_path)
    return receipt


def validate_receipt(receipt, lock, input_hash):
    if receipt.get("profile") == "development":
        raise ValueError("Development receipts cannot replace full Chromium-update verification")
    if receipt.get("passed") is not True or receipt.get("lock") != lock or receipt.get("inputs") != input_hash:
        raise ValueError("Missing, failed, or stale verification; acceptance is blocked")
    if set(receipt.get("checks", [])) != {
        "patch-application",
        "dependency-revisions",
        "native-build",
        "swift-tests",
        "update-tool-tests",
        "renderer-smoke",
        "snapshot-smoke",
    }:
        raise ValueError("Required verification checks are missing")
    if artifacts(Path(receipt["app"])) != receipt.get("artifacts"):
        raise ValueError("Build artifacts changed after verification; acceptance is blocked")


def accept(lock, *, record_pin=True):
    receipt = json.loads((workspace(lock) / "verification.json").read_text())
    validate_receipt(receipt, lock, inputs(lock))
    if not record_pin and default_lock() != lock:
        raise ValueError("Chromium pin changed before acceptance")
    accepted = LOCAL / "accepted.json"
    if accepted.exists():
        atomic_json(LOCAL / "previous-accepted.json", json.loads(accepted.read_text()))
    atomic_json(accepted, receipt)
    if record_pin:
        atomic_json(ROOT / MAC_CHROMIUM / "lock.json", lock)
    print("Accepted verified build. Previous checkout and acceptance receipt are retained.")


def rollback():
    previous = json.loads((LOCAL / "previous-accepted.json").read_text())
    validate_receipt(previous, previous["lock"], previous["inputs"])
    current = json.loads((LOCAL / "accepted.json").read_text())
    atomic_json(LOCAL / "accepted.json", previous)
    atomic_json(LOCAL / "previous-accepted.json", current)
    atomic_json(ROOT / MAC_CHROMIUM / "lock.json", previous["lock"])


def default_lock():
    # Source kits have their own frozen distribution inputs.
    if not (ROOT / ".git").exists():
        return read_lock(ROOT / MAC_CHROMIUM / "lock.json")
    if __package__:
        from . import chromium_host
    else:
        import chromium_host

    return chromium_host.active(ROOT)[1]


def candidate(version, destination):
    if __package__:
        from . import chromium_metadata
    else:
        import chromium_metadata

    if version is None:
        version = chromium_metadata.latest_mac_version()
    lock = default_lock()
    lock.update(version=version, commit=chromium_metadata.release_commit(version))
    if destination.resolve() == (ROOT / MAC_CHROMIUM / "lock.json").resolve():
        raise ValueError("Candidates cannot overwrite the accepted lock; use accept after verification")
    atomic_json(destination, lock)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["sync", "build", "verify", "dev", "accept", "candidate", "run", "rollback"])
    parser.add_argument("--lock", type=Path)
    parser.add_argument("--version")
    parser.add_argument("--latest", action="store_true", help="Resolve the official macOS arm64 stable release")
    parser.add_argument(
        "--smoke", action="store_true", help="Include the optional renderer suite in a development build"
    )
    parser.add_argument("--run", action="store_true", help="Launch the development build after its mandatory checks")
    args = parser.parse_args()
    if (args.smoke or args.run) and args.action != "dev":
        parser.error("--smoke and --run apply only to dev")
    LOCAL.mkdir(exist_ok=True)
    local = LOCAL.lstat()
    if not stat.S_ISDIR(local.st_mode) or local.st_uid != os.getuid():
        raise ValueError("Unsafe local engine directory")
    flags = os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK
    with os.fdopen(os.open(LOCAL / "engine-operation.lock", flags, 0o600), "r+") as guard:
        info = os.fstat(guard.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid():
            raise ValueError("Unsafe engine operation lock")
        try:
            fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ValueError("Another engine operation is in progress") from error
        if args.action == "candidate":
            version = args.version
            if args.latest:
                if version:
                    raise ValueError("Choose --latest or --version")
            elif not version:
                parser.error("Choose --latest or --version")
            candidate(version, args.lock or LOCAL / "candidate.lock.json")
        elif args.action == "rollback":
            rollback()
        elif args.action == "run":
            receipt = json.loads((LOCAL / "accepted.json").read_text())
            validate_receipt(receipt, receipt["lock"], receipt["inputs"])
            fcntl.flock(guard, fcntl.LOCK_UN)
            run("python3", "tools/run.py", receipt["app"])
        elif args.action == "dev":
            lock = read_lock(args.lock) if args.lock else default_lock()
            app = develop(lock, smoke=args.smoke)
            if not args.lock and default_lock() != lock:
                raise ValueError("Chromium pin changed during development build")
            if args.run:
                require_stopped("/Aven[.]app/Contents/MacOS/Aven( |$)", "Quit other Aven instances before dev --run")
                fcntl.flock(guard, fcntl.LOCK_UN)
                run("python3", "tools/run.py", app)
        else:
            lock = read_lock(args.lock) if args.lock else default_lock()
            if __package__:
                from . import chromium_host
            else:
                import chromium_host

            with chromium_host.operation(ROOT, lock, explicit=args.lock is not None, action=args.action):
                if args.action == "accept":
                    accept(lock, record_pin=args.lock is not None)
                else:
                    {"sync": sync, "build": build, "verify": verify}[args.action](lock)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
