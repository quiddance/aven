"""Prepare a reviewed macOS patch from a pinned upstream source tag."""

import argparse
import json
import re
import urllib.request

from release_flow import summary, update_branch
from release_plan import MAC, git, lock_at, numeric

GITILES = "https://chromium.googlesource.com/chromium/src/+/"


def resolve(version):
    numeric(version, 4)
    with urllib.request.urlopen(f"{GITILES}refs/tags/{version}?format=JSON", timeout=30) as response:
        raw = response.read().decode()
    if not raw.startswith(")]}'\n"):
        raise ValueError("Missing Gitiles JSON prefix")
    commit = json.loads(raw[5:])["commit"]
    if not re.fullmatch("[0-9a-f]{40}", commit):
        raise ValueError("Invalid Chromium tag")
    return commit


def proposal(lock, version, commit):
    old = numeric(lock["version"], 4)
    new = numeric(version, 4)
    if new[:3] != old[:3] or new <= old:
        raise ValueError("Only a newer patch on the approved branch may be proposed")
    if (
        not re.fullmatch("[0-9a-f]{40}", commit)
        or resolve(version) != commit
        or resolve(lock["version"]) != lock["commit"]
    ):
        raise ValueError("Current or proposed tag differs from reviewed source")
    patched = dict(lock, version=version, commit=commit)
    return {
        MAC.lock: json.dumps(patched, indent=2) + "\n",
        "changes/chromium-macos-"
        + version.replace(".", "-")
        + ".md": f"macos chromium\nUpdated Chromium to {version}.\n",
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("version")
    parser.add_argument("commit")
    parser.add_argument("--propose", action="store_true")
    args = parser.parse_args()
    lock = lock_at(git("rev-parse", "HEAD"))
    files = proposal(lock, args.version, args.commit)
    description = (
        f"[Upstream tag]({GITILES}refs/tags/{args.version}) · "
        f"[Compare](https://chromium.googlesource.com/chromium/src/+log/{lock['commit']}..{args.commit})\n\n"
        "Verify the current rollout, security advisory, overlay, dependencies, build and smoke tests before merging. "
        "Select urgent priority for a time-sensitive release."
    )
    summary(description)
    if args.propose:
        update_branch("automation/chromium-macos", f"Update macOS Chromium to {args.version}", files, description)


if __name__ == "__main__":
    main()
