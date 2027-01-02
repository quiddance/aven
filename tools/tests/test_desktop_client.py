import hashlib
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop_client as worker
import linux_engine_client as linux

HOST = {
    "GITHUB_REPOSITORY": "quiddance/aven",
    "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_REF_PROTECTED": "true",
    "GITHUB_RUN_ATTEMPT": "1",
    "GITHUB_ACTOR_ID": "767890",
    "GITHUB_WORKFLOW_REF": worker.WORKFLOW,
    "GITHUB_JOB": "client",
    "RUNNER_ENVIRONMENT": "github-hosted",
    "RUNNER_ARCH": "X64",
}


@patch.dict(os.environ, HOST, clear=True)
class DesktopClient(unittest.TestCase):
    def test_setup_reports_only_a_known_windows_phase(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            self.assertEqual(worker.failure_phase(root, "macos-intel"), "startup")
            marker = root / "phase"
            for phase in worker.WINDOWS_SETUP:
                marker.write_text(phase)
                self.assertEqual(worker.failure_phase(root, "windows-x64"), phase)
                self.assertEqual(worker.failure_phase(root, "windows-arm64"), phase)
                self.assertIsNone(worker.failure_phase(root, "macos-arm64"))
            for data in (
                b"setup-unknown",
                b"smoke-unknown",
                b"smoke-exit\nprivate",
                b"setup-terms\nprivate",
                b"x" * 33,
                b"\xff",
            ):
                marker.write_bytes(data)
                self.assertIsNone(worker.failure_phase(root, "windows-x64"))
                self.assertIsNone(worker.failure_phase(root, "windows-arm64"))
            marker.write_text("smoke")
            self.assertEqual(worker.failure_phase(root, "linux-arm64"), "smoke")

    def test_owner_dispatch_on_native_worker(self):
        with patch("platform.system", return_value="Darwin"), patch("platform.machine", return_value="x86_64"):
            worker.guard("macos-intel", "0" * 64)
            for key in (*HOST, "RUNNER_DEBUG"):
                with (
                    patch.dict(os.environ, {key: "1" if key == "RUNNER_DEBUG" else "bad"}),
                    self.assertRaises(ValueError),
                ):
                    worker.guard("macos-intel", "0" * 64)
            with self.assertRaises(ValueError):
                worker.guard("macos-arm64", "0" * 64)
            with self.assertRaises(ValueError):
                worker.guard("macos-intel", "latest")

    def test_verification_precedes_execution_and_credentials_stay_out(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(worker.subprocess, "run") as run:
            root = Path(folder)
            path = root / "desktop.zip"
            with ZipFile(path, "w") as out:
                out.writestr("client.json", json.dumps(dict(target="windows-x64")))
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            with self.assertRaises(ValueError):
                worker.build(path, "windows-x64", "0" * 64)
            with self.assertRaises(ValueError):
                worker.build(path, "macos-intel", digest)
            run.assert_not_called()
            run.return_value.returncode = 0
            private = {"AWS_SESSION_TOKEN", "ACTIONS_ID_TOKEN_REQUEST_TOKEN", "TEST_P12_BASE64", "GH_TOKEN"}
            with patch.dict(os.environ, dict.fromkeys(private, "fixture")):
                worker.build(path, "windows-x64", digest)
            run.assert_called_once()
            self.assertTrue(private.isdisjoint(run.call_args.kwargs["env"]))
            self.assertFalse(path.exists())

    def test_linux_runtime_rejects_changed_or_extra_files(self):
        with tempfile.TemporaryDirectory() as folder:
            runtime = Path(folder)
            chrome = runtime / "chrome"
            chrome.write_bytes(b"fixture")
            entries = {"chrome": hashlib.sha256(chrome.read_bytes()).hexdigest()}
            approved = hashlib.sha256(json.dumps(entries, sort_keys=True).encode()).hexdigest()
            with patch.object(linux, "RUNTIME", approved):
                linux.verify(runtime)
                chrome.write_bytes(b"changed")
                with self.assertRaises(ValueError):
                    linux.verify(runtime)
                chrome.write_bytes(b"fixture")
                (runtime / "profile").write_bytes(b"extra")
                with self.assertRaises(ValueError):
                    linux.verify(runtime)

    def test_linux_namespace_policy_expires_on_failure(self):
        with (
            tempfile.TemporaryDirectory() as folder,
            patch.dict(os.environ, RUNNER_TEMP=str(Path(folder).resolve())),
            patch.object(Path, "exists", return_value=True),
            patch.object(Path, "read_text", return_value="1"),
            patch.object(linux.subprocess, "run") as invoke,
        ):
            chrome = Path(folder).resolve() / "native-client/engine/chrome"
            chrome.parent.mkdir(parents=True)
            chrome.touch()
            with self.assertRaises(ValueError), linux.sandbox(chrome.parent):
                self.fail("Only the exact browser may get a profile")
            invoke.assert_not_called()
            with self.assertRaises(RuntimeError), linux.sandbox(chrome):
                raise RuntimeError("simulated timeout")
            add, remove = invoke.call_args_list
            self.assertEqual(add.args[0][-1], "--add")
            self.assertEqual(remove.args[0][-1], "--remove")
            self.assertEqual(add.kwargs["input"], remove.kwargs["input"])
            self.assertIn(f" {chrome} ", add.kwargs["input"])
            self.assertNotIn("*", add.kwargs["input"])

    def test_caller_forwards_only_the_two_engine_settings(self):
        base = Path(worker.__file__).resolve().parents[1] / ".github/workflows"
        caller = (base / "desktop-build.yml").read_text()
        client = (base / "desktop-client.yml").read_text()
        self.assertNotIn("secrets: inherit", caller)
        self.assertEqual(caller.count("secrets."), 2)
        for key in ("CLIENT_READER", "CLIENT_BUCKET"):
            self.assertIn(key + ": ${{ secrets." + key + " }}", caller)
            self.assertIn(f"      {key}:\n        required: true", client.split("    inputs:")[0])

    def test_workflows_are_disposable(self):
        base = Path(worker.__file__).resolve().parents[1] / ".github/workflows"
        for name in ("desktop-build", "desktop-client"):
            body = (base / (name + ".yml")).read_text()
            for forbidden in (
                "upload-artifact",
                "contents: write",
                "actions/cache",
                "pull_request",
                "depot-",
                "TEST_P12",
            ):
                self.assertNotIn(forbidden, body)
        for module in ("updater", "network/vpn"):
            mod = (base.parents[1] / module / "go.mod").read_text()
            required = next(line.split()[1] for line in mod.splitlines() if line.startswith("go "))
            self.assertIn(f"go-version: '{required}'", body)
        self.assertIn("environment: desktop-engines", body)
        self.assertIn("output-env-credentials: false", body)
        self.assertNotIn("secrets.", body.split("- name: Assemble")[1])
