"""Stage the Aven desktop sources in a pinned Chromium checkout and build Chrome."""

import argparse
import contextlib
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DESKTOP = Path(__file__).resolve().parent
PLATFORMS = DESKTOP.parent
SWIFT_BRIDGE_LIBRARIES = {
    "linux": "libAvenCoreDesktopBridge.so",
    "windows": "AvenCoreDesktopBridge.dll",
}
RETIRED_WINDOWS_INPUTS = {
    "space_credentials.h": "34db2095b242db9420c7d173b54b26cce2e78ee88765c0638df71858d2c66f24",
    "space_storage_key.h": "d8e6d68e4d25f9a276e0f1409059c912e43cac9e58d3b79ec560c75997bdef7f",
    "space_authentication.h": "36736956d46198d80933532460f7b7446dd427d6873f802511653659047ba79f",
    "tests/BUILD.gn": "a61bb3c0a20a28a567469bd90bfd4c73fc9b8663711fdf661fd870a60f497eb0",
}


def run(*args: str | Path, cwd: Path) -> None:
    subprocess.run(args, cwd=cwd, env=dict(os.environ, DEPOT_TOOLS_UPDATE="0"), check=True)


def copy_if_changed(source: Path, destination: Path) -> None:
    try:
        if (
            source.is_file()
            and destination.is_file()
            and not source.samefile(destination)
            and source.read_bytes() == destination.read_bytes()
        ):
            return
    except OSError:
        # Comparison must not replace copyfile's existing errors or prevent
        # copying to a destination that permits writes but cannot be read.
        pass
    shutil.copyfile(source, destination)


def blocker_id(root: Path, arch: str, library: Path) -> str:
    """Bind an independently cross-built DLL to the same SDK as the Chromium headers."""
    digest = hashlib.sha256(arch.encode())
    digest.update((root / "chromium/adblock/Cargo.lock").read_bytes())
    digest.update(library.read_bytes())
    return digest.hexdigest()


def windows_blocker(root: Path, arch: str) -> Path:
    target = "aarch64-pc-windows-msvc" if arch == "arm64" else "x86_64-pc-windows-msvc"
    library = root / ".local/adblock-target" / target / "release/aven_adblock.dll"
    receipt = library.with_suffix(".sdk")
    if not library.is_file() or not receipt.is_file() or receipt.read_text() != blocker_id(root, arch, library):
        raise ValueError(
            "Rebuild the Windows content blocker with the pinned Lorica SDK. See platforms/windows/README.md"
        )
    return library


def stage_windows_channel(client: Path, overlay: Path, *, nightly: bool) -> None:
    source = client / "chromium"
    if nightly:
        source /= "nightly"
    copy_if_changed(source / "installed_channel.h", overlay / "installed_channel.h")


def retire_windows_sources(overlay: Path) -> None:
    """Remove only recognized v1 inputs from an idle, owned staging overlay."""
    if overlay.is_symlink() or (overlay / "tests").is_symlink():
        raise ValueError("Retired Windows source directory is a symbolic link")
    owned = []
    for name, expected in RETIRED_WINDOWS_INPUTS.items():
        path = overlay / name
        if path.is_symlink() or (
            path.exists() and (not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected)
        ):
            raise ValueError(f"Retired Windows input differs; preserve it for review: {path}")
        if path.exists():
            owned.append(path)
    for path in owned:
        path.unlink()


def apply_patch_series(chromium: Path, patches: list[Path], *, include: tuple[str, ...] = ()) -> None:
    """Compose dependent patches against the pin without touching the checkout's index."""
    # Later patches edit lines added by earlier ones. Checking each patch in
    # isolation cannot recognize either a fresh checkout or the finished series.
    with tempfile.TemporaryDirectory() as directory:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(directory) / "index"))
        subprocess.run(["git", "read-tree", "HEAD"], cwd=chromium, env=env, check=True)
        filters = [f"--include={path}" for path in include]
        subprocess.run(["git", "apply", "--cached", *filters, *patches], cwd=chromium, env=env, check=True)
        combined = subprocess.check_output(
            ["git", "diff", "--cached", "--binary", "--no-ext-diff", "--no-renames", "HEAD"],
            cwd=chromium,
            env=env,
        )
    if not combined:
        return
    applied = subprocess.run(
        ["git", "apply", "--reverse", "--check"], input=combined, cwd=chromium, capture_output=True, check=False
    )
    if applied.returncode:
        subprocess.run(["git", "apply", "--check"], input=combined, cwd=chromium, check=True)
        subprocess.run(["git", "apply"], input=combined, cwd=chromium, check=True)


def build_lease(chromium, platform, arch, *, compile_desktop=False):
    root = PLATFORMS.parent
    # Source-only kits and hosted workers have separate isolated storage.
    if not (root / ".git").exists() or sys.platform == "win32":
        return contextlib.nullcontext()
    sys.path.insert(0, str(root / "tools"))
    import chromium_host

    return chromium_host.cross(root, platform, arch, chromium, compile_desktop=compile_desktop)


def stage(chromium: Path, platform: str, arch: str, **options) -> Path:
    with build_lease(chromium, platform, arch) as pin:
        return _stage(chromium, platform, arch, pin=pin, **options)


def _stage(
    chromium: Path,
    platform: str,
    arch: str,
    *,
    pin=None,
    preserve_gn_args: bool = False,
    extra_args: str = "",
    windows_nightly: bool = False,
) -> Path:
    os_name = "win" if platform == "windows" else platform
    output = Path("out") / f"aven-{os_name}-{arch}"
    args_file = chromium / output / "args.gn"
    if (preserve_gn_args or os.path.lexists(args_file)) and (
        args_file.is_symlink() or not args_file.is_file() or args_file.stat().st_nlink != 1
    ):
        msg = f"Staging requires an existing regular file with no links at {args_file}"
        raise ValueError(msg)

    lock = pin or json.loads((PLATFORMS / "macos/chromium/lock.json").read_text(encoding="utf-8"))
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=chromium, text=True).strip()
    if head != lock["commit"]:
        msg = f"Expected Chromium {lock['commit']}, found {head}"
        raise ValueError(msg)

    overlay = chromium / "aven_desktop"
    marker = overlay / ".aven-platform"
    if overlay.exists() and (not marker.is_file() or marker.read_text(encoding="utf-8").strip() != platform):
        msg = "Use a separate Chromium checkout for each desktop platform"
        raise ValueError(msg)

    client = PLATFORMS / platform
    if preserve_gn_args:
        args = args_file.read_text(encoding="utf-8")
        if platform == "linux":
            for key, value in (("target_os", "linux"), ("target_cpu", arch)):
                assignments = re.findall(rf"^\s*{key}\s*=\s*(.*?)\s*(?:#.*)?$", args, flags=re.M)
                if assignments != [f'"{value}"']:
                    raise ValueError(f"Expected {key} = {value} in {args_file}")
    else:
        args = (client / "args.gn").read_text(encoding="utf-8")
        args, matches = re.subn(r'^target_cpu = "[^"]+"$', f'target_cpu = "{arch}"', args, flags=re.M)
        if matches != 1:
            msg = f"Expected one target_cpu in {client / 'args.gn'}"
            raise ValueError(msg)
        if extra_args:
            args += f"\n{extra_args}\n"

    if platform == "windows":
        sys.path.insert(0, str(PLATFORMS.parent / "tools"))
        import platform_codecs

        platform_codecs.check_windows_args(args, arch)
        blocker = windows_blocker(PLATFORMS.parent, arch)
        platform_codecs.stage_windows_ffmpeg(chromium / "third_party/ffmpeg", DESKTOP / "chromium/ffmpeg-adts.patch")

    patches = [DESKTOP / "chromium" / name for name in ("desktop.patch", "navigation.patch", "download_index.patch")]
    if platform == "linux":
        patches.append(client / "chromium/dialog_parent.patch")
        patches.append(client / "chromium/background_blur.patch")
        patches.append(client / "chromium/window_drag.patch")
        patches.append(client / "chromium/protected_profiles.patch")
        patches.append(client / "chromium/profile_cache.patch")
    else:
        patches.append(client / "chromium/pinned_winui_startup.patch")
        patches.append(client / "chromium/external_activation.patch")
        patches.append(client / "chromium/site_styles.patch")
        patches.append(client / "chromium/content_blocking.patch")
        patches.append(client / "chromium/site_permissions.patch")
        patches.append(client / "chromium/debugging_approval.patch")
        patches.append(client / "chromium/password_prompts.patch")
        patches.append(client / "chromium/pinned_winui_input.patch")
        patches.append(client / "chromium/pinned_beforeunload_dialog.patch")
        patches.append(client / "chromium/pinned_private_window.patch")
        patches.append(client / "chromium/pinned_private_downloads.patch")
        patches.append(client / "chromium/pinned_file_input.patch")
        patches.append(client / "chromium/protected_profiles.patch")
        patches.append(client / "chromium/private_profile_storage_queues.patch")
        patches.append(client / "chromium/private_profile_protodb_close.patch")
        patches.append(client / "chromium/private_profile_gcm_close.patch")
        patches.append(client / "chromium/custos_sdk.patch")
        patches.append(client / "chromium/custos_hardware.patch")
        patches.append(client / "chromium/installed_browser.patch")
        if sys.platform == "darwin":
            patches.append(client / "chromium/mac_host_gperf.patch")
    apply_patch_series(chromium, patches)
    if platform == "windows":
        apply_patch_series(chromium, [DESKTOP / "chromium/site_tint.patch"])
        # Independent permissions component files can upgrade an existing
        # desktop overlay without reapplying the browser patch series.
        apply_patch_series(chromium, [DESKTOP / "chromium/site_permission_documents.patch"])
        # Prompt handlers can be added to an already staged desktop checkout.
        apply_patch_series(chromium, [client / "chromium/pinned_save_page.patch"])
        apply_patch_series(chromium, [client / "chromium/devtools_dock.patch"])
        apply_patch_series(chromium, [client / "chromium/web_prompts.patch"])
        apply_patch_series(chromium, [client / "chromium/passkey_chooser.patch"])
        apply_patch_series(chromium, [client / "chromium/extension_routes.patch"])
        apply_patch_series(chromium, [client / "chromium/playback.patch"])
        apply_patch_series(chromium, [DESKTOP / "chromium/pdf_viewer.patch"])
        # Share the trusted web anchor target and forward the actual PiP
        # source. The host's floating-widget changes are gated by IS_MAC.
        apply_patch_series(
            chromium,
            [PLATFORMS / "macos/chromium/patches/native-ui.patch", client / "chromium/meeting_link.patch"],
            include=(
                "chrome/browser/ui/views/picture_in_picture/document_pip_host.cc",
                "chrome/browser/ui/views/picture_in_picture/document_pip_host.h",
                "third_party/blink/renderer/core/html/html_anchor_element.cc",
            ),
        )
        # Independently stage the renderer hook on existing desktop checkouts.
        apply_patch_series(chromium, [client / "chromium/network_error_page.patch"])
        # This integration also upgrades trees with password_prompts already applied.
        apply_patch_series(chromium, [client / "chromium/local_form_offers.patch"])
        # Keep shared component patches independently upgradable on an
        # existing Windows checkout with the media hook already applied.
        apply_patch_series(
            chromium,
            [PLATFORMS / "macos/chromium/patches/native-ui.patch"],
            include=("components/content_settings/core/browser/content_settings_default_provider.cc",),
        )
        apply_patch_series(
            chromium,
            [PLATFORMS / "macos/chromium/patches/native-ui.patch"],
            include=(
                "chrome/browser/resources/settings/site_settings/automatic_downloads_page.html",
                "chrome/browser/resources/settings/site_settings/site_settings_page.ts",
            ),
        )
        # An approved child frame may reuse an already presented fullscreen
        # surface without another Chromium visual-properties change.
        apply_patch_series(
            chromium,
            [PLATFORMS / "macos/chromium/patches/native-ui.patch"],
            include=(
                "chrome/app/chrome_main_delegate.cc",
                "third_party/blink/renderer/core/frame/fullscreen_controller.cc",
                "third_party/blink/renderer/core/frame/fullscreen_controller.h",
                "third_party/blink/renderer/core/fullscreen/fullscreen.cc",
            ),
        )
        # Reuse the same per-player content type hook as macOS. The exact
        # allowlists above and below exclude Mac-specific implementation.
        apply_patch_series(
            chromium,
            [PLATFORMS / "macos/chromium/patches/native-ui.patch"],
            include=(
                "content/browser/media/media_web_contents_observer.cc",
                "content/browser/media/media_web_contents_observer.h",
            ),
        )
        # Stage independently so an already prepared pre-codec checkout can advance.
        apply_patch_series(
            chromium, [DESKTOP / "chromium/platform_codecs.patch", client / "chromium/platform_codecs.patch"]
        )

    overlay.mkdir(exist_ok=True)
    if not marker.exists():
        marker.write_text(f"{platform}\n", encoding="utf-8")
    if platform == "windows":
        retire_windows_sources(overlay)
        stage_windows_channel(client, overlay, nightly=windows_nightly)
        copy_if_changed(DESKTOP / "chromium/full_page_capture.inc", overlay / "full_page_capture.inc")
    for source in [*(DESKTOP / "chromium").glob("*"), *(client / "chromium").glob("*")]:
        if platform == "windows" and source.name in RETIRED_WINDOWS_INPUTS:
            continue
        if source.suffix in {".cc", ".h"} or source.name == "aven_essential_preview_script.inc":
            if platform == "windows" and source.name == "installed_channel.h":
                continue
            copy_if_changed(source, overlay / source.name)
    copy_if_changed(DESKTOP / "prototype/aven_core_bridge.h", overlay / "aven_core_bridge.h")
    copy_if_changed(DESKTOP / "prototype/traffic_control_core_bridge.h", overlay / "traffic_control_core_bridge.h")
    for name in ("application_quit_core_bridge.h", "settings_shortcut_icon_core_bridge.h"):
        copy_if_changed(DESKTOP / "prototype" / name, overlay / name)
    copy_if_changed(
        PLATFORMS.parent / "core/Sources/AvenDownloadRepositoryABI/aven_download_repository_bridge.h",
        overlay / "aven_download_repository_bridge.h",
    )
    copy_if_changed(DESKTOP / "prototype/appearance.h", overlay / "appearance.h")
    copy_if_changed(PLATFORMS.parent / "core/Sources/AvenMediaScan/media_scan.h", overlay / "media_scan.h")
    for source in (DESKTOP / "icons").glob("*.h"):
        copy_if_changed(source, overlay / source.name)
    (chromium / output).mkdir(parents=True, exist_ok=True)
    for name in ("LICENSE", "NOTICE"):
        copy_if_changed(PLATFORMS.parent / name, chromium / output / f"Aven-{name}.txt")
    copy_if_changed(PLATFORMS.parent / "assets/icons/LICENSE", chromium / output / "AvenIcons-LICENSE.txt")
    copy_if_changed(
        PLATFORMS.parent / "assets/licenses/Arc-Import-LICENSE.txt", chromium / output / "Arc-Import-LICENSE.txt"
    )
    if platform == "windows":
        copy_if_changed(client / "prototype/download_file.h", overlay / "download_file.h")
        copy_if_changed(DESKTOP / "prototype/site_style_core_bridge.h", overlay / "site_style_core_bridge.h")
        copy_if_changed(
            DESKTOP / "prototype/content_blocking_core_bridge.h", overlay / "content_blocking_core_bridge.h"
        )
        copy_if_changed(PLATFORMS / "macos/chromium/embedder/aven_error_page.h", overlay / "aven_error_page.h")
        sdk = Path(
            subprocess.check_output(
                [sys.executable, PLATFORMS.parent / "chromium/adblock/sdk.py"],
                env=dict(os.environ, CARGO_HOME=str(PLATFORMS.parent / ".local/cargo-home")),
                text=True,
            ).strip()
        )
        for name in (
            "lorica_sdk.h",
            "lorica_request.h",
            "lorica_loader.inc",
            "lorica_youtube_player.h",
            "lorica_youtube_player_script.inc",
            "cosmetic_page.h",
            "cosmetic_renderer.h",
        ):
            copy_if_changed(sdk / name, overlay / name)
        copy_if_changed(blocker, chromium / output / "aven_adblock.dll")
        for source, name in (
            ("THIRD_PARTY_NOTICES.txt", "ContentBlockingNotices.txt"),
            ("LICENSE-MPL-2.0", "ContentBlockingEngine-LICENSE.txt"),
        ):
            copy_if_changed(PLATFORMS.parent / "chromium/adblock" / source, chromium / output / name)
        copy_if_changed(
            DESKTOP / "prototype/profile_settings_core_bridge.h", overlay / "profile_settings_core_bridge.h"
        )
        for name in (
            "history_import_core_bridge.h",
            "favicon_import_core_bridge.h",
            "gecko_bookmark_core_bridge.h",
            "settings_links_core_bridge.h",
        ):
            copy_if_changed(DESKTOP / "prototype" / name, overlay / name)
        for name in ("BUILD.gn", "site_style.mojom"):
            copy_if_changed(client / "chromium" / name, overlay / name)
        styles = PLATFORMS / "macos/Sources/AvenKit/Resources"
        for source, name in (
            ("transparency.json", "AvenSiteTransparency.json"),
            ("cleanup.json", "AvenSiteCleanup.json"),
            ("Zen-Internet-LICENSE.txt", "ZenInternetStyles-LICENSE.txt"),
        ):
            copy_if_changed(styles / source, chromium / output / name)
        artwork = client / "Assets"
        theme = chromium / "chrome/app/theme/chromium/win"
        copy_if_changed(artwork / "Aven.ico", theme / "chromium.ico")
        for name in ("Logo.png", "SmallLogo.png"):
            copy_if_changed(artwork / name, theme / "tiles" / name)
        (chromium / output).mkdir(parents=True, exist_ok=True)
        copy_if_changed(artwork / "Aven.ico", chromium / output / "Aven.ico")
        if not windows_nightly:
            copy_if_changed(client / "register_browser.ps1", chromium / output / "register_browser.ps1")
    if platform == "linux":
        copy_if_changed(PLATFORMS / "windows/chromium/page_favicon.h", overlay / "page_favicon.h")
        copy_if_changed(PLATFORMS / "windows/chromium/protected_profile_ui.h", overlay / "protected_profile_ui.h")
        copy_if_changed(DESKTOP / "prototype/aven_store.h", overlay / "aven_store.h")
        copy_if_changed(DESKTOP / "prototype/aven_menu_mark.h", overlay / "aven_menu_mark.h")
        copy_if_changed(client / "space_icon_paths.h", overlay / "space_icon_paths.h")

    if preserve_gn_args:
        return output

    args_file.parent.mkdir(parents=True, exist_ok=True)
    args_file.write_text(args, encoding="utf-8")
    return output


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("chromium", type=Path, help="Path to the pinned Chromium src checkout")
    parser.add_argument("platform", choices=("linux", "windows"))
    parser.add_argument("--arch", choices=("arm64", "x64"), default="arm64")
    parser.add_argument("--stage-only", action="store_true")
    parser.add_argument("--windows-nightly", action="store_true", help="Stage the separate Windows Nightly identity")
    parser.add_argument(
        "--preserve-gn-args", action="store_true", help="Keep the qualified args.gn through staging and compilation"
    )
    parser.add_argument("--gn-args", help="Additional GN settings for the local toolchain")
    parser.add_argument("--swift-bridge", type=Path, help="Target-architecture AvenCoreDesktopBridge library")
    parser.add_argument(
        "--custos-sdk",
        type=Path,
        help="Architecture-matched custos package (Windows tools/windows_custos.py; Linux SDK linux/build.py)",
    )
    args = parser.parse_args()
    if args.windows_nightly and args.platform != "windows":
        parser.error("--windows-nightly requires Windows")
    if args.preserve_gn_args and args.gn_args is not None:
        parser.error("--preserve-gn-args cannot be used with --gn-args")
    bridge = args.swift_bridge.resolve() if args.swift_bridge else None
    if bridge and (not bridge.is_file() or bridge.name != SWIFT_BRIDGE_LIBRARIES[args.platform]):
        parser.error(f"Expected an existing {SWIFT_BRIDGE_LIBRARIES[args.platform]} for {args.platform}")
    if args.platform == "windows":
        if not args.custos_sdk:
            parser.error("Windows staging requires --custos-sdk with an ABI1/SQLite-qualified package")
        sys.path.insert(0, str(PLATFORMS.parent / "tools"))
        import windows_custos

        windows_custos.validate(args.custos_sdk, args.arch)
    elif not args.custos_sdk:
        parser.error("Linux staging requires --custos-sdk from custos/linux/build.py")
    chromium = args.chromium.resolve()
    with build_lease(chromium, args.platform, args.arch, compile_desktop=not args.stage_only) as pin:
        produce(args, chromium, bridge, pin)


def produce(args, chromium, bridge, pin):
    output = _stage(
        chromium,
        args.platform,
        args.arch,
        pin=pin,
        preserve_gn_args=args.preserve_gn_args,
        extra_args=args.gn_args or "",
        windows_nightly=args.windows_nightly,
    )
    if args.platform == "windows":
        import windows_custos

        windows_custos.stage(args.custos_sdk, args.arch, chromium / "aven_desktop", chromium / output)
    if bridge:
        destination = chromium / output / bridge.name
        if bridge != destination.resolve():
            if args.platform == "windows":
                windows_custos.independent_copy(bridge, destination)
            else:
                shutil.copy2(bridge, destination)
    print(chromium / output, flush=True)
    if args.stage_only:
        return

    gn = shutil.which("gn")
    autoninja = shutil.which("autoninja")
    if not gn or not autoninja:
        raise ValueError("Put the pinned depot_tools on your PATH before building")
    run(gn, "gen", output, cwd=chromium)
    run(autoninja, "-C", output, "chrome", cwd=chromium)
    if args.platform == "linux":
        run(
            sys.executable,
            PLATFORMS / "linux/vault/build.py",
            chromium / output,
            "--arch",
            args.arch,
            "--cache",
            chromium / ".aven-vault-cache",
            "--custos-sdk",
            args.custos_sdk,
            cwd=chromium,
        )


if __name__ == "__main__":
    main()
