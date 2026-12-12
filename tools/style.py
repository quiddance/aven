#!/usr/bin/env python3
"""Run style tools on Aven-owned source files without touching engine checkouts."""

import argparse
import json
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCOPES = (
    "Package.swift",
    "core/Sources",
    "core/Tests",
    "platforms/macos/Sources",
    "platforms/macos/Tests",
    "platforms/ios/App.swift",
    "platforms/ios/Sources",
    "platforms/ios/Tests",
    "platforms/ios/UITests",
    "tools",
    "platforms/macos/chromium/bridge",
    "platforms/macos/chromium/embedder",
    "platforms/macos/chromium/args.gn",
    "platforms/desktop",
    "platforms/linux",
    "platforms/windows/chromium",
    "platforms/windows/prototype",
    "platforms/windows/WinUI/window.cpp",
    "platforms/windows/Tests",
    "platforms/windows/args.gn",
)
LANGUAGES = {
    ".swift": "swift",
    ".py": "python",
    ".h": "native",
    ".m": "native",
    ".mm": "native",
    ".c": "native",
    ".cc": "native",
    ".cpp": "native",
    ".gn": "gn",
    ".gni": "gn",
}


def collect_files(paths):
    selected = [Path(value).resolve(strict=True) for value in paths]
    groups = {language: [] for language in LANGUAGES.values()}
    for scope in SCOPES:
        source = ROOT / scope
        candidates = source.rglob("*") if source.is_dir() else [source]
        for candidate in sorted(candidates):
            if not candidate.is_file() or candidate.is_symlink() or candidate.suffix not in LANGUAGES:
                continue
            if any(part.startswith(".") or part == "__pycache__" for part in candidate.relative_to(ROOT).parts):
                continue
            if selected and not any(candidate == path or candidate.is_relative_to(path) for path in selected):
                continue
            groups[LANGUAGES[candidate.suffix]].append(str(candidate.relative_to(ROOT)))
    for path in selected:
        if not any(
            ROOT / name == path or (ROOT / name).is_relative_to(path) for names in groups.values() for name in names
        ):
            raise ValueError(f"No supported Aven source files selected by {path}")
    return groups


def commands(action, groups):
    result = []
    swift, python, native, gn = (groups[name] for name in ("swift", "python", "native", "gn"))
    lint = action in {"lint", "check", "fix"}
    formatting = action in {"format", "fix", "format-check", "check"}
    write = action in {"format", "fix"}
    if python and action == "fix":
        result.append(["ruff", "check", "--config", "ruff.toml", "--fix", "--no-unsafe-fixes", *python])
    if formatting:
        if swift:
            options = ["format", "--in-place"] if write else ["lint", "--strict"]
            result.append(["swift", "format", *options, "--configuration", ".swift-format", *swift])
        if python:
            result.append(["ruff", "format", "--config", "ruff.toml", *([] if write else ["--check"]), *python])
        if native:
            result.append(["clang-format", "--style=file", *(["-i"] if write else ["--dry-run", "--Werror"]), *native])
        if gn:
            commit = json.loads((ROOT / "platforms/macos/chromium/lock.json").read_text())["commit"]
            executable = ROOT / ".local/engines" / commit / "src/buildtools/mac/gn"
            for name in gn:
                result.append([str(executable), "format", *([] if write else ["--dry-run"]), name])
    if lint:
        if swift:
            result.append(
                ["swiftlint", "lint", "--config", ".swiftlint.yml", "--strict", "--quiet", "--no-cache", *swift]
            )
        if python:
            result.append(["ruff", "check", "--config", "ruff.toml", *python])
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["lint", "format-check", "check", "format", "fix"])
    parser.add_argument("paths", nargs="*", help="files or directories; checks default to all Aven source")
    parser.add_argument("--all", action="store_true", help="explicitly allow a whole-project format or fix")
    args = parser.parse_args(argv)
    if args.all and args.paths:
        parser.error("choose paths or --all, not both")
    if args.action in {"format", "fix"} and not args.paths and not args.all:
        parser.error("format/fix requires explicit paths, or --all for a coordinated cleanup")
    try:
        steps = commands(args.action, collect_files(args.paths))
    except (OSError, ValueError) as error:
        parser.error(str(error))
    for executable in sorted({step[0] for step in steps}):
        if not shutil.which(executable):
            hint = (
                "python3 tools/engine.py sync" if executable.endswith("/gn") else "make setup-style (and select Xcode)"
            )
            parser.error(f"Missing {executable}; run {hint}")
    results = []
    for step in steps:
        print(f"Running {Path(step[0]).name} {' '.join(step[1:3])}", flush=True)
        results.append(subprocess.run(step, cwd=ROOT, check=False).returncode)
    return int(any(results))


if __name__ == "__main__":
    raise SystemExit(main())
