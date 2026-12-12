#!/usr/bin/env python3
"""Package the existing Aven Fold master for Windows using native sips resizing."""

import argparse
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)


def resize(source, size, destination):
    subprocess.run(
        ["sips", "-s", "format", "png", "-z", str(size), str(size), str(source), "--out", str(destination)],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    data = destination.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", data[16:24]) != (size, size):
        raise ValueError("The native icon resize did not produce the requested PNG size")
    return data


def write_ico(source, destination):
    if not shutil.which("sips"):
        raise ValueError("Regenerate Windows artwork on macOS with its native sips tool")
    if not source.is_file() or source.is_symlink():
        raise ValueError("The existing Aven Fold master must be a regular PNG")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="aven-windows-icon-") as directory:
        temporary = Path(directory)
        images = [resize(source, size, temporary / f"{size}.png") for size in SIZES]
        offset = 6 + 16 * len(images)
        entries = []
        for index, size in enumerate(SIZES):
            data = images[index]
            entries.append(struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), offset))
            offset += len(data)
        destination.write_bytes(struct.pack("<HHH", 0, 1, len(images)) + b"".join(entries + images))


def generate(source, destination):
    write_ico(source, destination / "Aven.ico")
    for name, size in (("Logo.png", 600), ("SmallLogo.png", 176)):
        resize(source, size, destination / name)


def generate_variants(destination):
    folder = destination / "AvenIcons"
    for name in ("ivory", "cobalt", "midnight", "ember"):
        source = ROOT / "assets/aven-icon/fold" / f"{name}.png"
        write_ico(source, folder / f"{name}.ico")
        shutil.copyfile(source, folder / f"{name}.png")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Package one custom master instead of Aven's four bundled variants")
    parser.add_argument("--output-directory", type=Path, default=ROOT / "platforms/windows/Assets")
    args = parser.parse_args()
    destination = args.output_directory.resolve()
    generate((args.source or ROOT / "assets/aven-icon/fold/ivory.png").absolute(), destination)
    if args.source is None:
        generate_variants(destination)


if __name__ == "__main__":
    main()
