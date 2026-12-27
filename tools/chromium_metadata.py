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


def latest_mac_version():
    raw = _read(
        "https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/stable/versions?pageSize=1", 60
    )
    return json.loads(raw)["versions"][0]["version"]
