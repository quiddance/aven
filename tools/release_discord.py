"""Announce public Aven releases without forwarding free-form GitHub text."""

import json
import os
import re
from datetime import date
from http.client import HTTPException, HTTPSConnection
from pathlib import Path

from release_plan import NIGHTLY_TAGS, REPO, STABLE_TAGS, URL, numeric

# Only presentation and packaging conventions live here. Availability comes
# from the published release, including for channels with just one installer.
PLATFORMS = {
    "macos": ("Mac", {"dmg", "pkg"}),
    "windows": ("Windows", {"zip", "exe", "msi", "msix"}),
    "linux": ("Linux", {"AppImage", "deb", "rpm"}),
    "android": ("Android", {"apk"}),
}
MAC_CHIPS = {"arm64": "Apple silicon", "x64": "Intel", "x86_64": "Intel"}
PACKAGE = re.compile(
    r"([a-z]+)-(arm64|x64|x86_64|amd64|aarch64|universal|x86)"
    r"(-unsigned)?\.([a-zA-Z]+)"
)


def downloads(assets, version, tag):
    prefix = f"Aven-{version}-"
    names = {
        asset["name"]
        for asset in assets
        if asset.get("state") == "uploaded" and isinstance(asset.get("name"), str) and asset["name"].startswith(prefix)
    }
    for name in sorted(names):
        package = PACKAGE.fullmatch(name.removeprefix(prefix))
        if not package:
            continue
        system, arch, unsigned, extension = package.groups()
        if system not in PLATFORMS:
            continue
        platform, formats = PLATFORMS[system]
        if extension not in formats:
            continue
        if system == "macos" and arch in MAC_CHIPS:
            arch = f"({MAC_CHIPS[arch]})"
        label = f"{platform} {arch}"
        if unsigned or extension != "dmg":
            kind = extension if extension == "AppImage" else extension.upper()
            if system == "windows" and extension == "exe":
                kind = "EXE installer"
            label += f" ({'unsigned ' if unsigned else ''}{kind})"
        # Use the trusted repository and validated filename, never free-form URLs or labels.
        yield f"[Download for {label}]({URL}/releases/download/{tag}/{name})"


def announcement(event):
    repo = event["repository"]
    release = event["release"]
    if event["action"] != "published" or repo["full_name"] != REPO or repo["private"] or release["draft"]:
        return None
    tag = release["tag_name"]
    nightly = release["prerelease"]
    if not tag.startswith(NIGHTLY_TAGS if nightly else STABLE_TAGS):
        return None
    version = tag.partition("/v")[2]
    try:
        parts = numeric(version)
        if nightly:
            if len(str(parts[0])) != 4:
                return None
            date(*parts)
    except (ValueError, OverflowError):
        return None
    channel = "Nightly" if nightly else "Stable"
    page = f"{URL}/releases/tag/{tag}"
    links = list(downloads(release.get("assets", []), version, tag))
    links.append(f"[Release notes]({page})")
    description = "\n".join(links)
    if len(description) > 4096:
        description = f"[Downloads and release notes]({page})"
    return {
        "allowed_mentions": {"parse": []},
        "embeds": [{"title": f"Aven {channel} {version}", "url": page, "description": description}],
    }


def send(webhook, payload):
    match = re.fullmatch(r"https://discord\.com(/api/webhooks/[0-9]{17,20}/[\w.-]+)", webhook, re.ASCII)
    if not match:
        raise SystemExit("Missing or invalid DISCORD_WEBHOOK_URL")
    connection = HTTPSConnection("discord.com", timeout=15)
    try:
        connection.request(
            "POST",
            match[1] + "?wait=true",
            json.dumps(payload),
            {"Content-Type": "application/json", "User-Agent": f"AvenReleaseNotifier ({URL})"},
        )
        status = connection.getresponse().status
    except (HTTPException, OSError):
        raise SystemExit("Discord delivery uncertain. Check the channel before retrying.") from None
    finally:
        connection.close()
    if status != 200:
        raise SystemExit(f"Discord returned HTTP {status}. Check the channel before retrying.")


if __name__ == "__main__":
    message = announcement(json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes()))
    if message:
        send(os.environ.get("DISCORD_WEBHOOK_URL", ""), message)
