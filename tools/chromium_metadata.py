"""Read Chromium release metadata from the upstream HTTPS endpoints."""

import json
import re
import subprocess

GITILES = "https://chromium.googlesource.com/chromium/src/+/"


def _read(url, timeout):
    output = subprocess.check_output(
        [
            "curl",
            "--disable",
            "--silent",
            "--show-error",
            "--fail",
            "--proto",
            "=https",
            "--max-time",
            str(timeout),
            "--write-out",
            "\\n%{http_code}",
            "--",
            url,
        ]
    )
    body, _, status = output.rpartition(b"\n")
    if status != b"200":
        raise ValueError("Expected HTTP 200 for Chromium metadata")
    return body.decode()


def release_commit(version, *, timeout=60):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Expected a four-component Chromium release version")
    raw = _read(f"{GITILES}refs/tags/{version}?format=JSON", timeout)
    if not raw.startswith(")]}'\n"):
        raise ValueError("Missing Gitiles JSON prefix")
    commit = json.loads(raw[5:])["commit"]
    if not re.fullmatch("[0-9a-f]{40}", commit):
        raise ValueError("Invalid Chromium tag")
    return commit


STABLE = (
    "https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/stable/versions/all/releases"
    "?filter=endtime%3Dnone%2Cfraction%3E0&pageSize=100"
)


def stable_rollouts():
    """Keep the largest active audience for each version across release groups."""
    data = json.loads(_read(STABLE, 60))
    if data.get("nextPageToken"):
        raise ValueError("Incomplete Stable rollout history")
    shares = {}
    for row in data["releases"]:
        version = row["version"]
        share = row["fraction"]
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){3}", version) or type(share) not in (float, int) or not 0 < share <= 1:
            raise ValueError("Invalid Stable rollout")
        if row["serving"].get("endTime") or any("control" in group["tag"] for group in row.get("rolloutData", [])):
            continue
        shares[version] = max(share, shares.get(version, 0))
    return dict(sorted(shares.items(), key=lambda item: tuple(map(int, item[0].split("."))), reverse=True))


def latest_mac_version(rollouts=None):
    for version, share in (stable_rollouts() if rollouts is None else rollouts).items():
        if share >= 0.5:
            return version
    raise ValueError("No broadly served Mac ARM64 Stable version. Review the release advisory.")
