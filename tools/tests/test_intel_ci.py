import hashlib
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import intel_ci
import mac_integration as integration

ROOT = Path(__file__).resolve().parents[2]
HOST = {
    "RUNNER_ENVIRONMENT": "github-hosted",
    "RUNNER_OS": "macOS",
    "RUNNER_ARCH": "X64",
    "GITHUB_REPOSITORY": "quiddance/aven",
    "GITHUB_WORKFLOW_REF": integration.WORKFLOW,
    "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_RUN_ATTEMPT": "1",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_REF_PROTECTED": "true",
    "GITHUB_ACTIONS": "true",
    "GITHUB_JOB": "notarize",
    "PATH": "/usr/bin",
    "HOME": "/Users/runner",
    "TMPDIR": "/tmp",
}


@patch.dict(os.environ, HOST, clear=True)
class IntelChecks(unittest.TestCase):
    def test_hardware(self):
        with (
            patch("platform.machine", return_value="x86_64"),
            patch.object(subprocess, "check_output", side_effect=[b"GenuineIntel", b"", b"GenuineIntel", b"1"]),
        ):
            intel_ci.require_native()
            with self.assertRaises(SystemExit):
                intel_ci.require_native()
        with patch.dict(os.environ, RUNNER_ENVIRONMENT="self-hosted"), self.assertRaises(SystemExit):
            intel_ci.require_native()

    def test_protected_context(self):
        self.assertEqual(integration.guard("fetch"), "notarize")
        for key, value in {
            "GITHUB_REPOSITORY": "other/aven",
            "GITHUB_WORKFLOW_REF": integration.WORKFLOW.replace("integration", "other"),
            "GITHUB_JOB": "modules",
            "GITHUB_EVENT_NAME": "pull_request_target",
            "GITHUB_REF": "refs/tags/main",
            "GITHUB_REF_PROTECTED": "false",
            "GITHUB_RUN_ATTEMPT": "2",
            "RUNNER_DEBUG": "1",
            "RUNNER_ARCH": "ARM64",
        }.items():
            with self.subTest(key=key), patch.dict(os.environ, {key: value}), self.assertRaises(ValueError):
                integration.guard("notarize")

    def test_receipt_and_credential_separation(self):
        revision = "a" * 40
        settings = {
            "INPUT_REPOSITORY": "quiddance/fixture",
            "INPUT_REVISION": revision,
            "INPUT_RUN": "12",
            "INPUT_DIGEST": hashlib.sha256(b"approved").hexdigest(),
            "GH_TOKEN": "read-only-fixture",
            **dict.fromkeys(integration.SIGNING, "test-only"),
        }

        def simulate(root, env, *command):
            if command[0:2] == ("git", "rev-parse"):
                return revision.encode()
            if command[0:2] == ("gh", "run"):
                (root / "input").mkdir()
                (root / "input/build.json").write_bytes(b"approved")
            return b""

        with (
            tempfile.TemporaryDirectory() as folder,
            patch.dict(os.environ, settings, RUNNER_TEMP=folder),
            patch.object(integration, "run", side_effect=simulate) as run,
        ):
            integration.main("fetch")
            for call in run.call_args_list:
                self.assertTrue(set(integration.SIGNING).isdisjoint(call.args[1]))
                self.assertEqual("GH_TOKEN" in call.args[1], "fetch" in call.args or "download" in call.args)
            self.assertEqual(run.call_args.args[-1], "prepare")
            integration.main("notarize")
            self.assertEqual(run.call_args.args[-1], "sign")
            self.assertNotIn("GH_TOKEN", run.call_args.args[1])
            self.assertTrue(set(integration.SIGNING).issubset(run.call_args.args[1]))
            (Path(folder) / "integration/input/build.json").write_bytes(b"modified")
            run.reset_mock()
            with self.assertRaises(ValueError):
                integration.main("notarize")
            run.assert_not_called()

    def test_standalone_module_probe_can_import_avenkit(self):
        with (
            patch.dict(
                os.environ,
                GITHUB_JOB="modules",
                GITHUB_WORKSPACE=str(ROOT.parent),
                RUNNER_TEMP="/tmp",
                RUSTUP_TOOLCHAIN="1.96.0",
                CPATH="/unrelated",
                GH_TOKEN="fetch-only",
            ),
            patch.object(integration, "run") as run,
        ):
            integration.main("modules")
            self.assertEqual(run.call_args.args[-2:], ("tools/build.py", "--verify"))
            env = run.call_args.args[1]
            self.assertEqual(env["CPATH"], str(ROOT.parent / "aven/core/Sources/AvenMediaScan"))
            self.assertTrue((ROOT / "core/Sources/AvenMediaScan/module.modulemap").is_file())
            self.assertNotIn("GH_TOKEN", env)

    def test_no_private_access_in_default_builds(self):
        workflows = ROOT / ".github/workflows"
        for file in ("intel-components.yml", "intel-mac.yml", "mac-integration.yml"):
            body = (workflows / file).read_text()
            for term in (
                "contents: write",
                "upload-artifact",
                "actions/cache",
                "pull_request_target",
                "secrets: inherit",
            ):
                self.assertNotIn(term, body)
            if file != "mac-integration.yml":
                self.assertNotIn("secrets.", body)
                self.assertNotIn("environment:", body)
        suite = (workflows / "intel-mac.yml").read_text()
        self.assertIn("python3 -u tools/ci_swift.py", suite)
        self.assertIn("Test run with [1-9][0-9]* tests .*passed", suite)
        before, after = body.split("  notarize:\n")
        self.assertNotIn("TEST_P12", before)
        self.assertNotIn("MODULE_READ_TOKEN", after)
        self.assertNotIn("SIGNER_READ_TOKEN", after.split("      - name: Sign,")[1])
        self.assertEqual(body.count("github.ref_protected && github.run_attempt == 1"), 2)

    def test_reject_unpinned_input_before_fetch(self):
        for repo, rev in [("quiddance/example", "main"), ("fork/example", "a" * 40), ("quiddance/../x", "a" * 40)]:
            with (
                patch.dict(os.environ, INPUT_REPOSITORY=repo, INPUT_REVISION=rev),
                patch.object(integration, "run") as run,
                self.assertRaises(ValueError),
            ):
                integration.fetch(None, {}, "modules")
            run.assert_not_called()
