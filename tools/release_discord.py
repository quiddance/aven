"""Announce public Aven releases without forwarding free-form GitHub text."""

import json
import os
import re
from datetime import date
from http.client import HTTPException, HTTPSConnection
from pathlib import Path

from release_plan import MAC, REPO, URL, numeric


def announcement(event):
    repo = event["repository"]
    release = event["release"]
    if event["action"] != "published" or repo["full_name"] != REPO or repo["private"] or release["draft"]:
        return None
    tag = release["tag_name"]
    nightly = release["prerelease"]
    prefix = "macos-nightly/v" if nightly else MAC.tag("")
    if not tag.startswith(prefix):
        return None
    version = tag.removeprefix(prefix)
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
    installer = f"Aven-{version}-macos-arm64.dmg"
    links = f"[Release notes]({page})"
    if any(asset["name"] == installer and asset["state"] == "uploaded" for asset in release.get("assets", [])):
        links = f"[Download for Apple silicon]({URL}/releases/download/{tag}/{installer}) · {links}"
    return {
        "allowed_mentions": {"parse": []},
        "embeds": [{"title": f"Aven {channel} {version} for macOS", "url": page, "description": links}],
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
