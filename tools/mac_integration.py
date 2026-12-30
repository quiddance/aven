"""Protected Mac integrations. Only fixed progress messages may reach CI logs."""

import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

WORKFLOW = "quiddance/aven/.github/workflows/mac-integration.yml@refs/heads/main"
SIGNING = (
    "TEST_P12_BASE64",
    "TEST_P12_PASSWORD",
    "TEST_APPLE_TEAM_ID",
    "TEST_NOTARY_KEY_BASE64",
    "TEST_NOTARY_KEY_ID",
    "TEST_NOTARY_ISSUER",
)


def checked(value, pattern):
    if not re.fullmatch(pattern, value):
        raise ValueError("Invalid protected input")
    return value


def guard(operation):
    expected = {
        "GITHUB_WORKFLOW_REF": WORKFLOW,
        "GITHUB_REPOSITORY": "quiddance/aven",
        "GITHUB_REF": "refs/heads/main",
        "GITHUB_REF_PROTECTED": "true",
        "GITHUB_EVENT_NAME": "workflow_dispatch",
        "GITHUB_RUN_ATTEMPT": "1",
        "RUNNER_ENVIRONMENT": "github-hosted",
        "RUNNER_OS": "macOS",
        "RUNNER_ARCH": "X64",
    }
    job = os.environ["GITHUB_JOB"]
    if (
        job not in ("modules", "notarize")
        or operation not in ("fetch", job)
        or any(os.environ.get(key) != value for key, value in expected.items())
        or os.environ.get("RUNNER_DEBUG") == "1"
    ):
        raise ValueError("Expected the protected Intel Mac workflow")
    return job


def run(root, env, *command):
    return subprocess.check_output(command, cwd=root, env=env, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)


def receipt(root):
    digest = checked(os.environ["INPUT_DIGEST"], "[0-9a-f]{64}")
    path = root / "input/build.json"
    if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError("Unexpected assembly")
    return digest


def fetch(root, env, job):
    repo = checked(os.environ["INPUT_REPOSITORY"], "quiddance/[A-Za-z0-9][A-Za-z0-9-]*")
    commit = checked(os.environ["INPUT_REVISION"], "[0-9a-f]{40}")
    access = dict(env, GH_TOKEN=os.environ["GH_TOKEN"], GH_HOST="github.com", GIT_TERMINAL_PROMPT="0")
    if not access["GH_TOKEN"]:
        raise ValueError("Missing read access")
    root.mkdir(mode=0o700)
    run(root, env, "git", "init", "--quiet")
    run(
        root,
        access,
        "git",
        "-c",
        "credential.helper=",
        "-c",
        "credential.helper=!gh auth git-credential",
        "fetch",
        "--no-tags",
        "--depth=1",
        f"https://github.com/{repo}.git",
        commit,
    )
    run(root, env, "git", "checkout", "--detach", commit)
    if run(root, env, "git", "rev-parse", "HEAD").strip() != commit.encode():
        raise ValueError("Unexpected revision")
    if job == "notarize":
        source = checked(os.environ["INPUT_RUN"], "[1-9][0-9]{0,19}")
        run(root, access, "gh", "run", "download", source, "--repo", repo, "--name", "intel-unsigned", "--dir", "input")
        run(root, dict(env, RECEIPT=receipt(root)), sys.executable, "-I", "tools/approved_intel.py", "prepare")


def main(operation):
    job = guard(operation)
    root = Path(os.environ["RUNNER_TEMP"]) / "integration"
    env = {
        key: os.environ[key]
        for key in (
            "PATH",
            "HOME",
            "TMPDIR",
            "RUNNER_TEMP",
            "GITHUB_WORKFLOW_REF",
            "GITHUB_JOB",
            "GITHUB_ACTIONS",
            "GITHUB_REPOSITORY",
            "GITHUB_REF",
            "GITHUB_REF_PROTECTED",
            "GITHUB_EVENT_NAME",
            "GITHUB_RUN_ATTEMPT",
            "RUNNER_ENVIRONMENT",
            "RUNNER_OS",
            "RUNNER_ARCH",
        )
    }
    if operation == "fetch":
        fetch(root, env, job)
    elif operation == "modules":
        env.update(
            AVEN_DISABLE_DIAGNOSTICS="1",
            RUSTUP_TOOLCHAIN=os.environ["RUSTUP_TOOLCHAIN"],
            MACOSX_DEPLOYMENT_TARGET="14.0",
        )
        aven = Path(os.environ["GITHUB_WORKSPACE"]) / "aven"
        run(root, env, sys.executable, "tools/configure.py", "--aven", aven)
        # Standalone Swift probes import AvenKit outside SwiftPM's module search path.
        env["CPATH"] = str(aven / "core/Sources/AvenMediaScan")
        run(root, env, sys.executable, "tools/build.py", "--verify")
    else:
        env["RECEIPT"] = receipt(root)
        for key in SIGNING:
            if not os.environ[key]:
                raise ValueError("Missing test signing inputs")
            env[key] = os.environ[key]
        run(root, env, sys.executable, "-I", "tools/approved_intel.py", "sign")


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Exception:
        raise SystemExit("Protected Mac integration failed. Check approvals, pinned inputs and toolchain.") from None
    print("Protected Mac step passed.")
