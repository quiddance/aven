"""Supervise a nonpublishing, native Intel rehearsal. Never print child output."""

import base64
import hashlib
import json
import os
import platform
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import mac_integration as integration

WORKFLOW = "quiddance/aven/.github/workflows/intel-rehearsal.yml@refs/heads/main"
INPUTS = {
    "assemble": ("engine",),
    "example": ("engine", "unsigned"),
    "notarize": ("unsigned",),
    "verify": ("engine", "unsigned", "signed"),
    "upgrade": ("engine", "verified"),
}
OUTPUTS = {"assemble": "unsigned", "notarize": "signed", "verify": "verified"}
PHASES = {
    "source",
    "engine",
    "assembly",
    "archive",
    "icons",
    "signed-input",
    "unsigned-input",
    "verification",
    "preflight",
    "predecessor",
    "upgrade",
    "example",
    "prepare",
    "signing",
    "package",
    "symbols",
    "sources",
    "driver",
    "ui",
    "sdk",
    "vpn",
    "history",
    "import",
    "pdf",
    "headed",
    "installer",
    "image",
    "relink",
    "app-ticket",
    "image-ticket",
    "release-notes",
    "relaunch",
}


def guard():
    expected = {
        "GITHUB_WORKFLOW_REF": WORKFLOW,
        "GITHUB_REPOSITORY": "quiddance/aven",
        "GITHUB_REF": "refs/heads/main",
        "GITHUB_REF_PROTECTED": "true",
        "GITHUB_EVENT_NAME": "workflow_dispatch",
        "GITHUB_RUN_ATTEMPT": "1",
        "GITHUB_ACTOR_ID": "767890",
        "GITHUB_JOB": "worker",
        "RUNNER_ENVIRONMENT": "github-hosted",
        "RUNNER_OS": "macOS",
        "RUNNER_ARCH": "X64",
        "GITHUB_ACTIONS": "true",
    }
    stage = os.environ["INTEL_STAGE"]
    if (
        any(os.environ.get(key) != value for key, value in expected.items())
        or os.environ.get("RUNNER_DEBUG") == "1"
        or platform.system() != "Darwin"
        or platform.machine() != "x86_64"
        or subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.vendor"]).strip() != b"GenuineIntel"
        or subprocess.check_output(["/usr/sbin/sysctl", "-in", "sysctl.proc_translated"]).strip() == b"1"
    ):
        raise ValueError("Unexpected worker")
    integration.checked(os.environ["GITHUB_RUN_ID"], "[1-9][0-9]{0,19}")
    for kind in {"engine", *INPUTS[stage]}:
        integration.checked(os.environ[kind.upper() + "_DIGEST"], "[a-f0-9]{64}")
    if "unsigned" in INPUTS[stage]:
        integration.checked(os.environ["RECEIPT"], "[a-f0-9]{64}")
    return stage


def clean_env():
    env = {
        k: v
        for k, v in os.environ.items()
        if k
        in (
            "HOME",
            "PATH",
            "TMPDIR",
            "LANG",
            "INTEL_STAGE",
            "RECEIPT",
            "RUNNER_TEMP",
            "RUNNER_ENVIRONMENT",
            "RUNNER_ARCH",
            "RUNNER_OS",
            "UNSIGNED_DIGEST",
            "SIGNED_DIGEST",
            "VERIFIED_DIGEST",
            "GITHUB_ACTIONS",
            "GITHUB_REPOSITORY",
            "GITHUB_REF_PROTECTED",
            "GITHUB_REF",
            "GITHUB_RUN_ATTEMPT",
            "GITHUB_JOB",
            "GITHUB_WORKFLOW_REF",
            "GITHUB_EVENT_NAME",
            "GITHUB_ACTOR_ID",
        )
    }
    env.update(
        MODE="rehearse",
        ENGINE_RUN="51453000094",
        AVEN_DISABLE_DIAGNOSTICS="1",
        RUSTUP_TOOLCHAIN="1.96.0",
        MACOSX_DEPLOYMENT_TARGET="14.0",
    )
    return env


def digest(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("Expected a regular file")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").digest()


def key(kind):
    if kind == "engine":
        return "probe/desktop-v1/macos-intel.zip"
    return "probe/intel-rehearsal/" + os.environ["GITHUB_RUN_ID"] + "/" + kind + ".zip"


def transfer(operation, kind, *args):
    if not os.environ.get("AWS_SESSION_TOKEN"):
        raise ValueError("No transfer session")
    result = subprocess.check_output(
        [
            "aws",
            "s3api",
            operation,
            "--region",
            "eu-central-1",
            "--bucket",
            os.environ["CLIENT_BUCKET"],
            "--key",
            key(kind),
            "--output",
            "json",
            *args,
        ],
        stderr=subprocess.DEVNULL,
        stdin=subprocess.DEVNULL,
        timeout=600,
    )
    return json.loads(result)


def signer(root, stage):
    if (
        stage != "notarize"
        or os.environ["APPROVED_RUN"] != os.environ["GITHUB_RUN_ID"]
        or os.environ["APPROVED_RECEIPT"] != os.environ["RECEIPT"]
    ):
        raise ValueError("Approval mismatch")
    # The signer executes only the separately pinned tools checkout. No assembly code is imported.
    integration.fetch(root, clean_env(), "adapter")


def fetch(root, stage):
    for kind in INPUTS[stage]:
        path = root.parent / (kind + ".zip")
        if path.exists() or path.is_symlink():
            raise ValueError("Unexpected input")
        transfer("get-object", kind, path)
        if digest(path).hex() != os.environ[kind.upper() + "_DIGEST"]:
            raise ValueError("Unexpected transfer digest")
        if kind == "engine":
            root.mkdir(mode=0o700)
            with ZipFile(path) as package:
                if json.loads(package.read("client.json"))["target"] != "macos-intel":
                    raise ValueError("Unexpected package")
                package.extractall(root)
            path.unlink()


def execute(root, stage, operation):
    env = clean_env()
    if operation == "work":
        operation = "prepare" if stage == "notarize" else stage
    elif stage != "notarize" or operation not in ("sign", "package"):
        raise ValueError("Unexpected operation")
    if operation == "sign":
        for name in integration.SIGNING:
            if not os.environ.get(name):
                raise ValueError("Missing signing input")
            env[name] = os.environ[name]
    result = subprocess.run(
        [sys.executable, "-E", "-s", "hosted_intel.py", operation],
        cwd=root,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    if result.returncode:
        marker = root / "phase"
        phase = ""
        if marker.is_file() and not marker.is_symlink() and marker.stat().st_size <= 32:
            phase = marker.read_bytes().decode("ascii", errors="replace")
        raise SystemExit("Intel rehearsal failed during " + (phase if phase in PHASES else "startup") + ".")


def store(root, stage):
    path = root.parent / "result.zip"
    value = digest(path)
    checksum = base64.b64encode(value).decode("ascii")
    result = transfer(
        "put-object", OUTPUTS[stage], "--body", path, "--if-none-match", "*", "--checksum-sha256", checksum
    )
    if result["ChecksumSHA256"] != checksum:
        raise ValueError("Transfer mismatch")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print("handoff=" + value.hex(), file=output)
        if stage == "assemble":
            receipt = digest(root / "build.json").hex()
            print("receipt=" + receipt, file=output)
            print("Assembly receipt SHA-256", receipt)
            print("Assembly package SHA-256", value.hex())


def main(operation):
    stage = guard()
    folder = Path(os.environ["RUNNER_TEMP"]) / "intel-rehearsal"
    root = folder / "worker"
    if operation == "check":
        folder.mkdir(mode=0o700)
    elif operation in ("work", "sign", "package"):
        execute(root, stage, operation)
    else:
        {"fetch": fetch, "store": store, "signer": signer}[operation](root, stage)


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Exception:
        sys.exit("Protected Intel rehearsal step failed. Check the approved inputs and runner.")
    print("Intel rehearsal step passed.")
