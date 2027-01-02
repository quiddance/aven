"""Refresh one clone's reviewed main ref from a private, installed guard."""

import argparse
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_sessions as sessions
import chromium_host as host

HERE = Path(__file__).resolve().parent
ORIGIN = "https://github.com/quiddance/aven.git"
BRANCH = "refs/heads/main"
LABEL = "dance.quid.aven.chromium-refresh"


def git(root, *args):
    command = [
        "git",
        "--no-optional-locks",
        "--no-replace-objects",
        "-c",
        "credential.interactive=false",
        "-c",
        "http.followRedirects=false",
        "-C",
        root,
        *args,
    ]
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_ASKPASS="/usr/bin/false", GH_PROMPT_DISABLED="1")
    with subprocess.Popen(
        command,
        start_new_session=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=env,
        text=True,
    ) as process:
        try:
            output, _ = process.communicate(timeout=40)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            raise
        if process.returncode:
            raise ValueError(f"Git {args[0]} failed. Check connectivity, access and history.")
        return output.rstrip("\n")


def refresh(root):
    sessions.require(sessions.common(root) == root, "Expected the installed guard's primary checkout")
    sessions.require(git(root, "remote", "get-url", "--all", "origin") == ORIGIN, "Expected the Aven HTTPS origin")
    old = git(root, "for-each-ref", "--format=%(objectname)%(symref)", host.MAIN)
    sessions.require(re.fullmatch("[0-9a-f]{40}", old), "Fetch origin main first")
    remote = git(root, "ls-remote", "--exit-code", "--refs", ORIGIN, BRANCH)
    head, ref = remote.split("\t")
    sessions.require(ref == BRANCH and re.fullmatch("[0-9a-f]{40}", head), "Unexpected remote main")
    if head != old:
        # Fetch objects only. Never let a slow poll overwrite a newer foreground fetch.
        git(
            root,
            "fetch",
            "--no-tags",
            "--no-write-fetch-head",
            "--no-prune",
            "--no-recurse-submodules",
            "--no-auto-maintenance",
            "--no-write-commit-graph",
            "--refmap=",
            ORIGIN,
            BRANCH,
        )
        git(root, "merge-base", "--is-ancestor", old, head)
    pin = host.engine.validate_lock(json.loads(git(root, "show", f"{head}:{host.PIN}")))
    if head == old:
        return "current"
    store = sessions.storage(root)
    with sessions.lease(store, "chromium.lock"):
        sessions.require(not os.path.lexists(store / host.PENDING), "Interrupted Chromium producer")
        git(root, "update-ref", "--no-deref", "-m", "Aven background refresh", host.MAIN, head, old)
    return f"updated to {head} (Chromium {pin['version']})"


def agent():
    # Isolated Python can report a versioned Homebrew Cellar path. Prefer
    # the stable launcher only when it points to this very interpreter.
    python = sys.executable
    stable = shutil.which(f"python{sys.version_info.major}.{sys.version_info.minor}")
    if stable and Path(stable).is_absolute() and Path(stable).samefile(python):
        python = stable
    return {
        "Label": LABEL,
        "ProgramArguments": [python, "-I", "-B", "-S", str(HERE / "refresh_chromium.py")],
        "EnvironmentVariables": {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
        "RunAtLoad": True,
        "StartInterval": 60,
        "ProcessType": "Background",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plist", action="store_true", help="Print the per-user LaunchAgent configuration")
    options = parser.parse_args()
    guard = HERE.parent
    sessions.identity(guard)
    sessions.require(not guard.stat().st_mode & 0o077, "Expected a private guard directory")
    root = Path((guard / "checkout").read_text().rstrip("\n"))
    if options.plist:
        sys.stdout.buffer.write(plistlib.dumps(agent()))
    else:
        print(refresh(root))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(f"Aven main refresh deferred: {error}")
