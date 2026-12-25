"""Validation for Aven's platform-only H.264 and AAC paths."""

import re
import subprocess
from pathlib import Path

FFMPEG_REVISION = "69fcec9338cdd9f1c48ee80851c2edbb337328b7"


def verify_ffmpeg_edits(repo: Path, patch: Path) -> None:
    """Only accept the exact file set, modes and blobs in the applied patch."""

    def git(*args: str) -> str:
        return subprocess.check_output(["git", *args], cwd=repo, text=True)

    changed = git("diff", "--no-renames", "HEAD", "--name-only", "-z")
    expected = {
        name: blob
        for blob, name in re.findall(
            r"^index [0-9a-f]{40}\.\.([0-9a-f]{40}) 100644\n--- a/[^\n]+\n\+\+\+ b/([^\n]+)$",
            patch.read_text(),
            re.MULTILINE,
        )
    }
    if not expected or set(changed.split("\0")[:-1]) != set(expected):
        raise ValueError("Unexpected FFmpeg file set")
    for name, blob in expected.items():
        path = repo / name
        if (
            path.is_symlink()
            or path.stat().st_mode & 0o111
            or git("hash-object", "--no-filters", "--", name).strip() != blob
        ):
            raise ValueError(f"Unexpected FFmpeg edit at {name}")


def stage_windows_ffmpeg(repo: Path, patch: Path) -> None:
    if repo.is_symlink() or not (repo / ".git").exists():
        raise ValueError("Expected a separate pinned FFmpeg checkout")
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
    if revision != FFMPEG_REVISION:
        raise ValueError(f"Expected FFmpeg {FFMPEG_REVISION}, found {revision}")
    if subprocess.check_output(["git", "diff", "--cached", "--name-only", "HEAD"], cwd=repo):
        raise ValueError("Preserve staged FFmpeg changes before preparing the Windows checkout")
    if not subprocess.check_output(["git", "diff", "--name-only", "HEAD"], cwd=repo):
        subprocess.run(["git", "apply", "--check", patch], cwd=repo, check=True)
        subprocess.run(["git", "apply", patch], cwd=repo, check=True)
    verify_ffmpeg_edits(repo, patch)


def check_windows_args(args: str, arch: str) -> None:
    """Fail before staging when reusing stale or conflicting local GN settings."""
    required = {
        "target_os": '"win"',
        "target_cpu": f'"{arch}"',
        "is_chrome_branded": "false",
        "enable_widevine": "false",
        "bundle_widevine_cdm": "false",
        "proprietary_codecs": "true",
        "ffmpeg_branding": '"Chromium"',
        "enable_ffmpeg_video_decoders": "false",
        "media_use_openh264": "false",
        "rtc_use_h264": "false",
    }
    # Validate the complete assignment. GN expressions can continue onto a
    # following line, and a second assignment can occur inside a scope.
    # A # inside a string is data, not the start of a comment.
    uncommented = re.sub(r'"(?:[^"\\\n]|\\.)*"|#[^\n]*', lambda m: "" if m[0].startswith("#") else m[0], args)
    # The supported templates and local SDK additions use top-level settings.
    # A nested scope or an import can skip or override a required assignment.
    syntax = re.sub(r'"(?:[^"\\\n]|\\.)*"', '""', uncommented)
    if re.search(r"[{}]|\bimport\s*\(", syntax):
        raise ValueError("Expected top-level literal Windows GN settings without imports or scopes")
    assignments = [line.strip() for line in uncommented.splitlines() if line.strip()]
    for key, expected in required.items():
        matches = [i for i, line in enumerate(assignments) if re.search(rf"\b{key}\b", line)]
        if len(matches) == 1:
            index = matches[0]
            literal = re.fullmatch(rf"{key}\s*=\s*{re.escape(expected)}", assignments[index])
            following = assignments[index + 1] if index + 1 < len(assignments) else ""
            if literal and not re.match(r"[|&+!=<>-]", following):
                continue
        raise ValueError(f"Expected exactly one literal {key} = {expected} in Windows GN arguments")
