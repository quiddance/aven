"""Supervise a nonpublishing, native desktop rehearsal. Never print child output."""

import base64
import hashlib
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import desktop_client as client
import mac_integration as integration

WORKFLOW = "quiddance/aven/.github/workflows/intel-rehearsal.yml@refs/heads/main"
MAC_INPUTS = {
    "assemble": ("engine",),
    "example": ("engine", "unsigned"),
    "notarize": ("unsigned",),
    "verify": ("engine", "unsigned", "signed"),
    "upgrade": ("engine", "verified"),
}
UNSIGNED_INPUTS = {"assemble": ("engine",), "verify": ("engine", "unsigned")}
# Every profile lists the inputs for its supported stages. An unsupported
# platform or capability must never fall back to a different runner.
PROFILES = {
    "macos-intel": MAC_INPUTS,
    "macos-arm64": MAC_INPUTS,
    "windows-x64": UNSIGNED_INPUTS,
    "windows-arm64": UNSIGNED_INPUTS,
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


def target():
    name = os.environ["CLIENT_TARGET"]
    if name not in PROFILES:
        raise ValueError("Unknown desktop target")
    return name


def inputs():
    return PROFILES[target()]


def plan():
    profile = inputs()
    previous = os.environ.get("PREVIOUS_RUN", "")
    integration.checked(os.environ["ENGINE_DIGEST"], "[a-f0-9]{64}")
    if previous:
        integration.checked(previous, "[1-9][0-9]{0,19}")
        if previous == os.environ["GITHUB_RUN_ID"]:
            raise ValueError("Expected an earlier assembly")
    for key, kind in (("UNSIGNED_DIGEST", "unsigned"), ("SIGNED_DIGEST", "signed"), ("RECEIPT", "unsigned")):
        value = os.environ.get(key, "")
        if previous and kind in profile["verify"]:
            integration.checked(value, "[a-f0-9]{64}")
        elif value:
            raise ValueError("Unexpected recheck inputs")
    stages = list(MAC_INPUTS)
    selected = [s for s in profile if not previous or s in ("verify", "upgrade")]
    return {
        "stages": json.dumps(selected, separators=(",", ":")),
        "expected": ",".join("success" if s in selected else "skipped" for s in stages),
    }


def guard():
    system, machine, arch = client.HOSTS[target()]
    mac = system == "Darwin"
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
        "RUNNER_OS": "macOS" if mac else system,
        "RUNNER_ARCH": arch,
        "GITHUB_ACTIONS": "true",
    }
    stage = os.environ["REHEARSAL_STAGE"]
    if (
        any(os.environ.get(key) != value for key, value in expected.items())
        or os.environ.get("RUNNER_DEBUG") == "1"
        or (platform.system(), platform.machine().lower()) != (system, machine)
        or stage not in inputs()
    ):
        raise ValueError("Unexpected worker")
    if mac:
        cpu_key, cpu_value = (
            ("hw.optional.arm64", b"1") if machine == "arm64" else ("machdep.cpu.vendor", b"GenuineIntel")
        )
        if (
            subprocess.check_output(["/usr/sbin/sysctl", "-n", cpu_key]).strip() != cpu_value
            or subprocess.check_output(["/usr/sbin/sysctl", "-in", "sysctl.proc_translated"]).strip() == b"1"
        ):
            raise ValueError("Expected native Mac")
    elif os.environ.get("SIGNED_DIGEST") or os.environ.get("VERIFIED_DIGEST"):
        raise ValueError("Unexpected signed input")
    integration.checked(os.environ["GITHUB_RUN_ID"], "[1-9][0-9]{0,19}")
    previous = os.environ.get("PREVIOUS_RUN", "")
    if previous:
        integration.checked(previous, "[1-9][0-9]{0,19}")
        if stage != "verify" or previous == os.environ["GITHUB_RUN_ID"]:
            raise ValueError("Only a fresh verification may read a previous run")
    for kind in {"engine", *inputs()[stage]}:
        integration.checked(os.environ[kind.upper() + "_DIGEST"], "[a-f0-9]{64}")
    if "unsigned" in inputs()[stage]:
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
        INTEL_STAGE=os.environ["REHEARSAL_STAGE"],
        MAC_TARGET=target(),
        ENGINE_RUN="52804017224" if target() == "macos-arm64" else "51453000094",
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
        return f"probe/desktop-v1/{target()}.zip"
    run = os.environ["GITHUB_RUN_ID"]
    if os.environ["REHEARSAL_STAGE"] == "verify" and kind in {"signed", "unsigned"}:
        run = os.environ.get("PREVIOUS_RUN") or run
    if inputs() is UNSIGNED_INPUTS:
        if kind != "unsigned":
            raise ValueError("Unexpected handoff")
        return f"probe/desktop-rehearsal/{target()}/{run}/unsigned.zip"
    return "probe/intel-rehearsal/" + run + "/" + kind + ".zip"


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
    for kind in inputs()[stage]:
        path = root.parent / (kind + ".zip")
        if path.exists() or path.is_symlink():
            raise ValueError("Unexpected input")
        try:
            transfer("get-object", kind, path)
        except subprocess.CalledProcessError:
            # Only a failed read can be retried. The private runner folder was
            # created empty and this path was absent immediately before the GET.
            path.unlink(missing_ok=True)
            print(f"Retrying the {kind} transfer once.")
            transfer("get-object", kind, path)
        if digest(path).hex() != os.environ[kind.upper() + "_DIGEST"]:
            raise ValueError("Unexpected transfer digest")
        if kind == "engine":
            root.mkdir(mode=0o700)
            with ZipFile(path) as package:
                data = json.loads(package.read("client.json"))
                if data["target"] != target() or (
                    inputs() is UNSIGNED_INPUTS and data.get("rehearsal") != "unsigned-v1"
                ):
                    raise ValueError("Unexpected package")
                package.extractall(root)
            path.unlink()


# Translate only known diagnostics from the pinned desktop smoke suite.
# The exception can contain raw browser logs. No captured substring may reach Actions.
DESKTOP_ERRORS = {
    "The compact meeting viewport": "meeting-viewport",
    "Meeting focus handoff": "meeting-focus",
    "Meeting window did not": "meeting-window",
    "Manual meeting PiP": "meeting-manual",
    "Meeting Document PiP": "meeting-document",
    "The meeting": "meeting",
    "Could not click the location": "location-input",
    "Location fixture did not reload": "location-reload",
    "Location fixture could not receive": "location-click",
    "Fresh location prompt missing": "location-prompt",
    "Location denial": "location-denial",
    "Notification permission": "notifications",
    "Approved fake camera": "camera",
    "Permission isolation": "device-isolation",
    "Denied device": "device-denial",
    "Quick View": "quick-view",
    "The popup sizing": "popup-sizing",
    "Aven smoke test failed": "browser-exit",
    "Chromium smoke test timed out": "browser-timeout",
    "Incomplete or failed browser smoke test": "browser-report",
}
MILESTONES = (
    "site-permission-bubble",
    "media-device-denial",
    "media-device-permission",
    "pip-dismissal",
    "meeting-pip-participant-navigation",
    "pip-interaction-keeps-focus",
    "pip-return-to-space",
    "meeting-pip-lock",
    "meeting-pip-links",
    "meeting-pip-chat",
    "meeting-pip-resize",
    "meeting-pip-size-toggle",
    "meeting-pip",
    "document-pip",
    "muted-video-pip",
    "automatic-app-video-pip",
    "automatic-video-pip",
    "video-pip-size-toggle",
    "video-pip-close-pauses",
    "video-pip",
    "tab-media-lifecycle",
    "quick-view-layout",
    "glance-page-transfer",
    "native-extension-actions",
    "developer-tools-inline",
    "source-command-inline",
    "split-shortcut-commands",
    "bridge-version",
)


# Only reviewed test sources may provide public assertion numbers.
ARM_SMOKE_SOURCE = "5914e1d13232773e0b0a7f5020603004441a0600fb7e6c19535831a87229cace"
SMOKE_SOURCE = "65f1beabf4ea6a432046a7311100f8044b1e89933c3e3ea5323f0787cc58ffc2"


def assertion_line(root, report):
    # A Python smoke exception embeds the dictionary repr, sometimes with double
    # quotes for messages containing apostrophes. Never print its dynamic fields.
    error = re.search(r"""'error': ['"]""", report)
    if not error:
        return None
    source = root / "aven/platforms/macos/Sources/AvenUI/EngineSmoke.swift"
    if not source.is_file() or source.is_symlink() or source.stat().st_size > 1_000_000:
        return None
    data = source.read_bytes()
    expected = ARM_SMOKE_SOURCE if target() == "macos-arm64" else SMOKE_SOURCE
    if hashlib.sha256(data).hexdigest() != expected:
        return None
    detail = report[error.end() :]
    lines = []
    for number, line in enumerate(data.decode().splitlines(), 1):
        start = re.search(r'(?:fail\(|error:\s*|^\s*)"([^"\\]+)', line)
        if start and len(start[1]) >= 12 and detail.startswith(start[1]):
            lines.append(number)
    return lines[0] if len(lines) == 1 else None


def desktop_phase(log, root):
    log.seek(max(0, log.seek(0, os.SEEK_END) - 65536))
    trace = log.read(65536).decode("utf-8", errors="replace")
    match = re.search(r"RuntimeError: Incomplete or failed browser smoke test: (.*)", trace)
    report = match[1] if match else trace
    label = next((label for text, label in DESKTOP_ERRORS.items() if text in report), "headed")
    line = assertion_line(root, report)
    if line is not None:
        label = f"{label} (EngineSmoke.swift line {line})"
    checks = re.search(r"'checks': \[([^\]]*)\]", report)
    if checks:
        positions = [(checks[1].rfind(repr(name)), name) for name in MILESTONES]
        position, last = max(positions)
        if position >= 0:
            return f"{label} after {last}"
    return label


def execute(root, stage, operation):
    if inputs() is UNSIGNED_INPUTS:
        if operation != "work" or stage not in inputs():
            raise ValueError("Unexpected unsigned operation")
        env = client.worker_env(target())
        env["ASSEMBLY_RUN"] = os.environ.get("PREVIOUS_RUN") or os.environ["GITHUB_RUN_ID"]
        marker = root / "verified.sha256"
        if marker.exists() or marker.is_symlink():
            raise ValueError("Unexpected previous result")
        client.run_worker(root, target(), env, "client_check.py", stage)
        if stage == "verify":
            if marker.is_symlink() or marker.read_bytes() != os.environ["UNSIGNED_DIGEST"].encode("ascii"):
                raise ValueError("Missing verification receipt")
            if target() == "windows-arm64" and client.failure_phase(root, target()) == "smoke-shell-covered":
                print(
                    "::warning::Windows overlay covered Aven. Verify foreground focus separately on interactive ARM64."
                )
            with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
                print("verified=" + os.environ["UNSIGNED_DIGEST"], file=output)
        return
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
    with tempfile.TemporaryFile() as log:
        result = subprocess.run(
            [sys.executable, "-E", "-s", "hosted_intel.py", operation],
            cwd=root,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=log if stage == "verify" else subprocess.DEVNULL,
            check=False,
        )
        if result.returncode:
            marker = root / "phase"
            phase = ""
            if marker.is_file() and not marker.is_symlink() and marker.stat().st_size <= 32:
                phase = marker.read_bytes().decode("ascii", errors="replace")
            label = phase if phase in PHASES else "startup"
            if stage == "verify" and label == "headed":
                label = desktop_phase(log, root)
            raise SystemExit("Mac rehearsal failed during " + label + ".")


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
    if operation == "plan":
        with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
            for key, value in plan().items():
                print(f"{key}={value}", file=output)
        return
    stage = guard()
    if inputs() is UNSIGNED_INPUTS and operation not in ("check", "fetch", "work"):
        if operation != "store" or stage != "assemble":
            raise ValueError("Unsupported capability")
    folder = Path(os.environ["RUNNER_TEMP"]) / "desktop-rehearsal"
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
        sys.exit("Protected desktop rehearsal step failed. Check the approved inputs and runner.")
    print("Desktop rehearsal step passed.")
