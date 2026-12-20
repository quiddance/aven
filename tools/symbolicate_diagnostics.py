#!/usr/bin/env python3
"""Resolve AvenUI offsets against an exact private dSYM, without uploading it."""

import argparse
import json
import re
import subprocess
import sys
import uuid
from pathlib import Path


def read_stack(report):
    if not isinstance(report, dict):
        raise ValueError("Expected one JSON object")
    properties = report.get("properties", report)
    if not isinstance(properties, dict):
        raise ValueError("Invalid properties")
    if "stack" in properties:
        stack = properties["stack"]
        if not isinstance(stack, dict) or set(stack) != {"build", "offsets"}:
            raise ValueError("Invalid stack")
        build, offsets = stack["build"], stack["offsets"]
    else:
        build, offsets = properties.get("aven_build"), properties.get("aven_offsets")
    if not isinstance(build, str) or not isinstance(offsets, list) or not 1 <= len(offsets) <= 6:
        raise ValueError("Missing or invalid AvenUI stack")
    if not all(type(offset) is int and 0 < offset < 64 * 1024 * 1024 for offset in offsets):
        raise ValueError("Invalid relative offsets")
    return str(uuid.UUID(build)).upper(), offsets


def images(path):
    result = subprocess.run(
        ["xcrun", "dwarfdump", "--uuid", str(path.resolve())], check=True, text=True, capture_output=True
    )
    return dict(re.findall(r"^UUID: ([A-F0-9-]{36}) \((arm64|x86_64)\)", result.stdout, re.MULTILINE))


def resolve(symbols, report):
    build, offsets = read_stack(report)
    arch = images(symbols).get(build)
    if not arch:
        raise ValueError("The AvenUI dSYM does not match this report")
    subprocess.run(
        ["xcrun", "atos", "-arch", arch, "-o", str(symbols.resolve()), "-offset", *map(hex, offsets)], check=True
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dsym", type=Path)
    parser.add_argument(
        "--register", choices=["dev", "production"], help="Print relay allowlist entries for a matching binary"
    )
    parser.add_argument("--binary", type=Path, help="Staged AvenUI.dylib to check before registration")
    args = parser.parse_args()
    directory = args.dsym / "Contents/Resources/DWARF"
    matches = [directory / name for name in ("libAvenUI.dylib", "AvenUI.dylib") if (directory / name).is_file()]
    if len(matches) != 1:
        parser.error("Expected a private AvenUI.dylib dSYM bundle")
    try:
        if args.register:
            if not args.binary or args.binary.name not in ("AvenUI.dylib", "libAvenUI.dylib"):
                parser.error("Registration requires --binary pointing to the matching AvenUI library")
            builds = images(matches[0])
            if not builds or builds != images(args.binary):
                parser.error("Binary and dSYM do not match")
            print(",".join(f"{args.register}={build}" for build in sorted(builds)))
        else:
            resolve(matches[0], json.load(sys.stdin))
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
