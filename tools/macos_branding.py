"""Replace only browser identity resources in the staged macOS Chromium packs."""

import base64
import gzip
import json
import re
import sys
from pathlib import Path

SCALED = {
    "IDR_PRODUCT_LOGO_16": "icon-16",
    "IDR_PRODUCT_LOGO_32": "icon-32",
    "IDR_PRODUCT_FAVICON": "icon-16",
    "IDR_PRODUCT_LOGO_NAME_22": "name-22-1-light",
    "IDR_PRODUCT_LOGO_NAME_22_WHITE": "name-22-1-dark",
    "IDR_PRODUCT_LOGO": "name-32-1-light",
    "IDR_PRODUCT_LOGO_WHITE": "name-32-1-dark",
}
UNSCALED = {
    **{f"IDR_PRODUCT_LOGO_{n}": f"icon-{n}" for n in (64, 128, 256)},
    **{f"IDR_PRODUCT_LOGO_{n}_SHORTCUTS": f"icon-{n}" for n in (16, 24, 64, 128)},
    "IDR_STATUS_TRAY_ICON": "tray",
    "IDR_PRODUCT_LOGO_SVG": "svg-256",
    "IDR_PRODUCT_LOGO_ANIMATION_SVG": "svg-160",
    "IDR_WEBUI_IMAGES_CHROME_LOGO_DARK_SVG": "svg-24",
    "IDR_INTRO_IMAGES_REFRESH_SHOWCASE_ILLUSTRATION_CHROMIUM_PNG": "icon-800",
    "IDR_APPS_FOLDER_16": "folder-16",
    "IDR_APPS_FOLDER_32": "folder-32",
    "IDR_APPS_FOLDER_OVERLAY_128": "folder-128",
    "IDR_APPS_FOLDER_OVERLAY_512": "folder-512",
}


def retina(name):
    if name.startswith("icon-"):
        return f"icon-{int(name[5:]) * 2}"
    return name.replace("-1-", "-2-")


PACKS = {
    "resources": UNSCALED,
    "chrome_100_percent": SCALED,
    "chrome_200_percent": {key: retina(name) for key, name in SCALED.items()},
}


def artwork(directory, name):
    if not name.startswith("svg-"):
        return (directory / f"{name}.png").read_bytes()
    # Self-contained SVGs keep the existing WebUI image endpoints and do not fetch external assets.
    side = int(name[4:])
    icon = (directory / ("icon-64.png" if side == 24 else "icon-256.png")).read_bytes()
    data = base64.b64encode(icon).decode("ascii")
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{side}" height="{side}" viewBox="0 0 {side} {side}">'
        f'<image width="{side}" height="{side}" href="data:image/png;base64,{data}"/></svg>'
    )
    return gzip.compress(svg.encode(), mtime=0)


def resource_ids(index, slots):
    # Resolve IDs from this exact GN output. They change across Chromium revisions.
    names = {}
    for line in index.read_text().splitlines():
        name, number, _ = line.split(",", 2)
        if name in slots or re.search(
            r"PRODUCT_(LOGO|FAVICON)|CHROM(?:E|IUM)_(LOGO|ICON)|^IDR_(STATUS_TRAY_ICON|APPS_FOLDER)", name
        ):
            if name in names or int(number) in names.values():
                raise ValueError(f"Ambiguous browser branding resource in {index}: {name}")
            names[name] = int(number)
    if names.keys() != slots.keys():
        raise ValueError(f"Review changed browser branding slots in {index}: {sorted(names.keys() ^ slots.keys())}")
    return names


def branded_pack(original, names, slots, directory):
    resources = original.copy()
    for name, number in names.items():
        old = original[number]
        new = artwork(directory, slots[name])
        if slots[name].startswith("svg-"):
            if b"<svg" not in gzip.decompress(old):
                raise ValueError(f"Unexpected SVG resource for {name}")
        elif not (old.startswith(b"\x89PNG\r\n\x1a\n") and old[:24] == new[:24]):
            raise ValueError(f"Expected matching PNG dimensions for {name}")
        if old == new:
            raise ValueError(f"Unchanged upstream branding in {name}")
        resources[number] = new
    # GRIT expands aliases on read and re-deduplicates on write. Catch new aliases of known logos too.
    upstream = {original[number] for number in names.values()}
    if upstream.intersection(resources.values()):
        raise ValueError("Upstream browser artwork remains in the resource pack")
    return resources


def stage_resources(app, workspace, directory, stage_file):
    src = workspace / "src"
    build_dir = json.loads((workspace / "prepared.json").read_text())["build_dir"]
    repack = src / build_dir / "gen/repack"
    # Use the pinned checkout's own pack reader/writer, not a second implementation of its format.
    grit = src / "tools/grit"
    sys.path.insert(0, str(grit))
    try:
        from grit.format import data_pack
    finally:
        sys.path.pop(0)
    if not Path(data_pack.__file__).resolve().is_relative_to(grit.resolve()):
        raise ValueError("GRIT module does not match the selected Chromium checkout")

    framework = app / "Contents/Frameworks/Aven Framework.framework"
    resources = (framework / "Resources").resolve(strict=True)
    if not resources.is_relative_to(framework.resolve()) or not resources.is_relative_to(app.resolve()):
        raise ValueError("Unexpected framework resource location")
    changed = False
    for stem, slots in PACKS.items():
        filename = f"{stem}.pak"
        bundled = resources / filename
        original = data_pack.ReadDataPack(str(repack / filename))
        current = data_pack.ReadDataPack(str(bundled))
        names = resource_ids(repack / f"{filename}.info", slots)
        expected = branded_pack(original.resources, names, slots, directory)
        # Never silently rebase a signed runtime on a different engine's resources.
        if (
            current.encoding != original.encoding
            or current.resources.keys() != expected.keys()
            or any(current.resources[i] != expected[i] for i in expected.keys() - set(names.values()))
        ):
            raise ValueError(f"Unrelated Chromium resources changed in {filename}")
        if current.resources != expected:
            candidate = directory / filename
            candidate.write_bytes(data_pack.WriteDataPackToString(expected, original.encoding))
            changed |= stage_file(candidate, bundled)
        if data_pack.ReadDataPack(str(bundled)).resources != expected:
            raise ValueError(f"Browser branding verification failed for {filename}")
    logo = resources / "product_logo_32.png"
    changed |= stage_file(directory / "icon-32.png", logo)
    if logo.read_bytes() != artwork(directory, "icon-32"):
        raise ValueError("Incorrect macOS authorization badge")
    return changed
