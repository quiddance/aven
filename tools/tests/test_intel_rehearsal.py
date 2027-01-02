import hashlib
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop_rehearsal as worker

ENV = {
    "GITHUB_WORKFLOW_REF": worker.WORKFLOW,
    "GITHUB_REPOSITORY": "quiddance/aven",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_REF_PROTECTED": "true",
    "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_RUN_ATTEMPT": "1",
    "GITHUB_ACTOR_ID": "767890",
    "GITHUB_JOB": "worker",
    "GITHUB_ACTIONS": "true",
    "GITHUB_RUN_ID": "123",
    "RUNNER_ENVIRONMENT": "github-hosted",
    "RUNNER_OS": "macOS",
    "RUNNER_ARCH": "X64",
    "CLIENT_TARGET": "macos-intel",
    "REHEARSAL_STAGE": "notarize",
    "ENGINE_DIGEST": "f" * 64,
    "UNSIGNED_DIGEST": "a" * 64,
    "RECEIPT": "b" * 64,
}


@patch.dict(os.environ, ENV, clear=True)
class Rehearsal(unittest.TestCase):
    def test_stage_plans_and_recheck_inputs(self):
        for target, fresh, retry in (
            ("macos-intel", "success,success,success,success,success", "skipped,skipped,skipped,success,success"),
            ("macos-arm64", "success,success,success,success,success", "skipped,skipped,skipped,success,success"),
            ("windows-arm64", "success,skipped,skipped,success,skipped", "skipped,skipped,skipped,success,skipped"),
            ("windows-x64", "success,skipped,skipped,success,skipped", "skipped,skipped,skipped,success,skipped"),
        ):
            with patch.dict(os.environ, CLIENT_TARGET=target, UNSIGNED_DIGEST="", RECEIPT=""):
                self.assertEqual(worker.plan()["expected"], fresh)
                for name in ("RECEIPT", "UNSIGNED_DIGEST", "SIGNED_DIGEST", "PREVIOUS_RUN"):
                    with patch.dict(os.environ, {name: "1" * 64}), self.assertRaises(ValueError):
                        worker.plan()
                signed = "c" * 64 if target.startswith("macos") else ""
                with patch.dict(
                    os.environ, PREVIOUS_RUN="122", UNSIGNED_DIGEST="b" * 64, RECEIPT="a" * 64, SIGNED_DIGEST=signed
                ):
                    self.assertEqual(worker.plan()["expected"], retry)
                    for changes in (
                        dict(PREVIOUS_RUN="123"),
                        dict(RECEIPT=""),
                        dict(UNSIGNED_DIGEST="bad"),
                        dict(SIGNED_DIGEST="" if signed else "a" * 64),
                    ):
                        with patch.dict(os.environ, changes), self.assertRaises(ValueError):
                            worker.plan()
        with (
            patch.dict(os.environ, CLIENT_TARGET="linux-arm64", UNSIGNED_DIGEST="", RECEIPT=""),
            self.assertRaises(ValueError),
        ):
            worker.plan()

    def test_arm_windows_requires_native_runner_and_separate_storage(self):
        with (
            patch.dict(
                os.environ,
                CLIENT_TARGET="windows-arm64",
                RUNNER_OS="Windows",
                RUNNER_ARCH="ARM64",
                REHEARSAL_STAGE="verify",
                PREVIOUS_RUN="122",
            ),
            patch("platform.system", return_value="Windows"),
            patch("platform.machine", return_value="ARM64"),
        ):
            self.assertEqual(worker.guard(), "verify")
            self.assertEqual(worker.key("unsigned"), "probe/desktop-rehearsal/windows-arm64/122/unsigned.zip")
            self.assertEqual(worker.key("engine"), "probe/desktop-v1/windows-arm64.zip")
            with patch("platform.machine", return_value="AMD64"), self.assertRaises(ValueError):
                worker.guard()
            for change in (
                dict(RUNNER_ARCH="X64"),
                dict(CLIENT_TARGET="windows-x64"),
                dict(REHEARSAL_STAGE="notarize"),
            ):
                with patch.dict(os.environ, change), self.assertRaises(ValueError):
                    worker.guard()

    def test_unsigned_windows_scope(self):
        with (
            patch.dict(
                os.environ,
                CLIENT_TARGET="windows-x64",
                RUNNER_OS="Windows",
                REHEARSAL_STAGE="verify",
                PREVIOUS_RUN="122",
                AWS_SESSION_TOKEN="secret",
                TEST_P12_PASSWORD="secret",
                ACTIONS_ID_TOKEN_REQUEST_TOKEN="secret",
            ),
            patch("platform.system", return_value="Windows"),
            patch("platform.machine", return_value="AMD64"),
            patch("subprocess.run") as run,
            tempfile.TemporaryDirectory() as folder,
        ):
            root = Path(folder)
            self.assertEqual(worker.guard(), "verify")
            self.assertEqual(worker.key("unsigned"), "probe/desktop-rehearsal/windows-x64/122/unsigned.zip")
            self.assertEqual(worker.key("engine"), "probe/desktop-v1/windows-x64.zip")
            with self.assertRaises(ValueError):
                worker.key("signed")
            for changes in (
                dict(RUNNER_ARCH="ARM64"),
                dict(REHEARSAL_STAGE="notarize"),
                dict(SIGNED_DIGEST="e" * 64),
                dict(CLIENT_TARGET="macos-intel"),
            ):
                with patch.dict(os.environ, changes), self.assertRaises(ValueError):
                    worker.guard()
            for op in ("sign", "package"):
                with self.assertRaises(ValueError):
                    worker.execute(root, "verify", op)
            run.assert_not_called()
            run.return_value.returncode = 0
            with patch.dict(os.environ, GITHUB_OUTPUT=str(root / "out")):
                with self.assertRaises(FileNotFoundError):
                    worker.execute(root, "verify", "work")

                def confirmed(*args, **kwargs):
                    (root / "verified.sha256").write_text(ENV["UNSIGNED_DIGEST"])
                    return subprocess.CompletedProcess(args, 0)

                run.side_effect = confirmed
                worker.execute(root, "verify", "work")
            self.assertEqual(run.call_args.args[0][-2:], ["client_check.py", "verify"])
            env = run.call_args.kwargs["env"]
            self.assertEqual(env["ASSEMBLY_RUN"], "122")
            self.assertFalse(any(k.startswith(("TEST_", "AWS_", "ACTIONS_", "GH_")) for k in env))
            self.assertEqual((root / "out").read_text(), "verified=" + ENV["UNSIGNED_DIGEST"] + "\n")

    def test_arm_coverage_warning_is_fixed_and_requires_receipt(self):
        from io import StringIO

        with tempfile.TemporaryDirectory() as folder, patch.object(worker.client, "run_worker") as run:
            root = Path(folder)
            marker = root / "verified.sha256"
            with (
                patch.dict(os.environ, CLIENT_TARGET="windows-arm64", GITHUB_OUTPUT=str(root / "out")),
                patch("sys.stdout", new_callable=StringIO) as report,
            ):
                (root / "phase").write_text("smoke-shell-covered")
                with self.assertRaises(FileNotFoundError):
                    worker.execute(root, "verify", "work")
                self.assertEqual(report.getvalue(), "")
                run.side_effect = lambda *args: marker.write_text(os.environ["UNSIGNED_DIGEST"])
                worker.execute(root, "verify", "work")
                self.assertEqual(
                    report.getvalue(),
                    "::warning::Windows overlay covered Aven. Verify foreground focus separately on interactive ARM64.\n",
                )

    def test_manual_owner_on_native_intel_only(self):
        with (
            patch("platform.system", return_value="Darwin"),
            patch("platform.machine", return_value="x86_64"),
            patch("subprocess.check_output", side_effect=lambda cmd: b"GenuineIntel" if "-n" in cmd else b"0"),
        ):
            self.assertEqual(worker.guard(), "notarize")
            for key in (*ENV, "RUNNER_DEBUG"):
                with (
                    patch.dict(os.environ, {key: "1" if key == "RUNNER_DEBUG" else "unexpected"}),
                    self.assertRaises((ValueError, KeyError)),
                ):
                    worker.guard()
            with patch("subprocess.check_output", return_value=b"1"), self.assertRaises(ValueError):
                worker.guard()

    def test_native_apple_silicon(self):
        with (
            patch.dict(os.environ, CLIENT_TARGET="macos-arm64", RUNNER_ARCH="ARM64"),
            patch("platform.system", return_value="Darwin"),
            patch("platform.machine", return_value="arm64"),
            patch("subprocess.check_output", side_effect=lambda cmd: b"1" if cmd[-1] == "hw.optional.arm64" else b"0"),
        ):
            self.assertEqual(worker.guard(), "notarize")
            self.assertEqual(worker.key("engine"), "probe/desktop-v1/macos-arm64.zip")
            self.assertEqual(worker.clean_env()["ENGINE_RUN"], "52804017224")
            self.assertEqual(worker.clean_env()["MAC_TARGET"], "macos-arm64")
            for changes in (dict(CLIENT_TARGET="macos-intel"), dict(RUNNER_ARCH="X64"), dict(CLIENT_TARGET="other")):
                with patch.dict(os.environ, changes), self.assertRaises(ValueError):
                    worker.guard()
            with patch("platform.machine", return_value="x86_64"), self.assertRaises(ValueError):
                worker.guard()
            for result in (b"0", b"1"):
                with patch("subprocess.check_output", return_value=result), self.assertRaises(ValueError):
                    worker.guard()

    def test_recheck_reads_only_previous_packages_and_writes_only_to_fresh_run(self):
        with (
            patch.dict(os.environ, REHEARSAL_STAGE="verify", PREVIOUS_RUN="122", SIGNED_DIGEST="d" * 64),
            patch("platform.system", return_value="Darwin"),
            patch("platform.machine", return_value="x86_64"),
            patch("subprocess.check_output", side_effect=lambda cmd: b"GenuineIntel" if "-n" in cmd else b"0"),
        ):
            self.assertEqual(worker.guard(), "verify")
            for kind in ("signed", "unsigned"):
                self.assertEqual(worker.key(kind), f"probe/intel-rehearsal/122/{kind}.zip")
            self.assertEqual(worker.key("verified"), "probe/intel-rehearsal/123/verified.zip")
            self.assertEqual(worker.key("engine"), "probe/desktop-v1/macos-intel.zip")
            for stage in ("assemble", "example", "notarize", "upgrade"):
                with patch.dict(os.environ, REHEARSAL_STAGE=stage), self.assertRaises(ValueError):
                    worker.guard()
            for invalid in ("123", "../122", "0", "122\n"):
                with patch.dict(os.environ, PREVIOUS_RUN=invalid), self.assertRaises(ValueError):
                    worker.guard()
            for key in ("SIGNED_DIGEST", "UNSIGNED_DIGEST", "RECEIPT"):
                with patch.dict(os.environ, {key: ""}), self.assertRaises(ValueError):
                    worker.guard()

    def test_desktop_failure_emits_only_known_labels(self):
        def fail(*args, **kwargs):
            kwargs["stderr"].write(
                b"RuntimeError: Incomplete or failed browser smoke test: "
                b"{'checks': ['meeting-pip', 'meeting-pip-resize', 'private detail'], "
                b"'error': 'Fresh location prompt missing: private title'}\n::warning::private detail"
            )
            return type("Failure", (), {"returncode": 1})

        with tempfile.TemporaryDirectory() as tmp, patch("subprocess.run", side_effect=fail):
            (Path(tmp) / "phase").write_text("headed")
            with self.assertRaisesRegex(
                SystemExit, r"^Mac rehearsal failed during location-prompt after meeting-pip-resize\.$"
            ):
                worker.execute(Path(tmp), "verify", "work")
        with tempfile.TemporaryFile() as stream:
            stream.write(b"private data\n" * 10000)
            self.assertEqual(worker.desktop_phase(stream, Path(tmp)), "headed")

    def test_signer_requires_exact_approval(self):
        with (
            patch.object(worker.integration, "fetch") as fetch,
            patch.dict(os.environ, APPROVED_RUN="124", APPROVED_RECEIPT=ENV["RECEIPT"]),
        ):
            with self.assertRaises(ValueError):
                worker.signer(Path("."), "notarize")
            with patch.dict(os.environ, APPROVED_RUN="123", APPROVED_RECEIPT="c" * 64), self.assertRaises(ValueError):
                worker.signer(Path("."), "notarize")
            fetch.assert_not_called()
            with patch.dict(os.environ, APPROVED_RUN="123"):
                worker.signer(Path("."), "notarize")
            self.assertEqual(fetch.call_args.args[2], "adapter")

    def test_only_sign_step_gets_apple_credentials(self):
        secrets = dict.fromkeys(
            (
                *worker.integration.SIGNING,
                "GH_TOKEN",
                "AWS_SESSION_TOKEN",
                "ACTIONS_ID_TOKEN_REQUEST_TOKEN",
                "GITHUB_ENV",
                "GITHUB_OUTPUT",
                "SIGNER_READ_TOKEN",
            ),
            "private",
        )
        with patch.dict(os.environ, secrets), patch("subprocess.run") as run:
            run.return_value.returncode = 0
            for stage in worker.MAC_INPUTS:
                for op in ("work", "sign", "package"):
                    if op != "work" and stage != "notarize":
                        with self.assertRaises(ValueError):
                            worker.execute(Path("."), stage, op)
                        continue
                    worker.execute(Path("."), stage, op)
                    env = run.call_args.kwargs["env"]
                    self.assertEqual(
                        secrets.keys() & env.keys(), set(worker.integration.SIGNING) if op == "sign" else set()
                    )
                    self.assertEqual(env["MODE"], "rehearse")

    def test_interrupted_read_restarts_once_and_checks_digest(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(worker, "transfer") as transfer:
            root = Path(tmp) / "worker"
            path = root.parent / "unsigned.zip"
            failure = subprocess.CalledProcessError(1, "aws")

            def read(operation, kind, dest):
                self.assertEqual((operation, kind, dest), ("get-object", "unsigned", path))
                self.assertFalse(path.exists())
                if transfer.call_count == 1:
                    dest.write_bytes(b"partial")
                    raise failure
                dest.write_bytes(b"complete")

            transfer.side_effect = read
            with patch.dict(os.environ, UNSIGNED_DIGEST=hashlib.sha256(b"complete").hexdigest()):
                worker.fetch(root, "notarize")
            self.assertEqual(transfer.call_count, 2)
            path.unlink()
            transfer.reset_mock()
            transfer.side_effect = failure
            with self.assertRaises(subprocess.CalledProcessError):
                worker.fetch(root, "notarize")
            self.assertEqual(transfer.call_count, 2)

    def test_assertion_line_uses_pinned_source_only(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryFile() as stream:
            root = Path(tmp)
            source = root / "aven/platforms/macos/Sources/AvenUI/EngineSmoke.swift"
            source.parent.mkdir(parents=True)
            source.write_text('func test() {\n    return fail("Quick View layout: \\(detail)")\n}\n')
            stream.write(
                b"RuntimeError: Incomplete or failed browser smoke test: {'error': 'Quick View layout: PRIVATE'}"
            )
            self.assertEqual(worker.desktop_phase(stream, root), "quick-view")
            with patch.object(worker, "SMOKE_SOURCE", worker.digest(source).hex()):
                self.assertEqual(worker.desktop_phase(stream, root), "quick-view (EngineSmoke.swift line 2)")
                source.write_text("changed")
                self.assertEqual(worker.desktop_phase(stream, root), "quick-view")

    def test_wrong_package_never_runs(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(worker, "transfer") as transfer:
            root = Path(tmp) / "worker"
            transfer.side_effect = lambda op, kind, path: path.write_bytes(b"other")
            with self.assertRaises(ValueError):
                worker.fetch(root, "notarize")
            self.assertFalse(root.exists())
            self.assertEqual(transfer.call_count, 1)
            self.assertEqual(transfer.call_args.args[1], "unsigned")

    def test_single_write_and_verified_sha(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(worker, "transfer") as transfer:
            root = Path(tmp) / "worker"
            root.mkdir()
            (root.parent / "result.zip").write_bytes(b"fixture")
            output = root / "out"
            transfer.return_value = {"ChecksumSHA256": "wrong"}
            with patch.dict(os.environ, GITHUB_OUTPUT=str(output)):
                with self.assertRaises(ValueError):
                    worker.store(root, "verify")
                self.assertFalse(output.exists())
                self.assertIn("--if-none-match", transfer.call_args.args)
                self.assertIn("/123/verified.zip", worker.key("verified"))
                transfer.return_value = {"ChecksumSHA256": transfer.call_args.args[-1]}
                worker.store(root, "verify")
                self.assertEqual(output.read_text(), "handoff=" + hashlib.sha256(b"fixture").hexdigest() + "\n")

    def test_unsigned_worker_receives_only_explicit_transfer_settings(self):
        workflows = Path(worker.__file__).resolve().parents[1] / ".github/workflows"
        caller = (workflows / "intel-rehearsal.yml").read_text()
        router = (workflows / "intel-worker.yml").read_text()
        unsigned = (workflows / "desktop-worker.yml").read_text()
        forwarded = router.split("  unsigned:\n", 1)[1].split("  worker:\n", 1)[0]
        self.assertEqual(forwarded.count("secrets."), 2)
        self.assertEqual(caller.count("secrets.WINDOWS_TRANSFER"), 2)
        for key in ("WINDOWS_TRANSFER", "CLIENT_BUCKET"):
            mapping = key + ": ${{ secrets." + key + " }}"
            self.assertIn(key + ": {required: true}", unsigned)
            self.assertIn(mapping, forwarded)
            self.assertIn(key + ":", router.split("jobs:")[0])
            for stage, following in (("assemble", "example"), ("verify", "upgrade")):
                section = caller.split(f"  {stage}:\n", 1)[1].split(f"  {following}:\n", 1)[0]
                self.assertIn(mapping, section)

    def test_fixed_messages_and_stages(self):
        with tempfile.TemporaryDirectory() as tmp, patch("subprocess.run") as run:
            run.return_value.returncode = 1
            (Path(tmp) / "phase").write_text("private content")
            with self.assertRaisesRegex(SystemExit, r"^Mac rehearsal failed during startup\.$"):
                worker.execute(Path(tmp), "example", "work")
        workflows = Path(worker.__file__).resolve().parents[1] / ".github/workflows"
        caller = (workflows / "intel-rehearsal.yml").read_text()
        job = (workflows / "intel-worker.yml").read_text()
        unsigned = (workflows / "desktop-worker.yml").read_text()
        self.assertIn("inputs.target == 'windows-arm64' && 'windows-11-vs2026-arm' || 'windows-2025'", unsigned)
        self.assertIn("inputs.target == 'windows-arm64' && 'noasserts'", unsigned)
        for workflow in (job, unsigned):
            self.assertIn("inputs.target == 'windows-x64' || inputs.target == 'windows-arm64'", workflow)
        self.assertIn("environment: desktop-engines", unsigned)
        self.assertIn("secrets.WINDOWS_TRANSFER", unsigned)
        for secret in ("INTEL_TRANSFER", "macos-intel-signing", "SIGNER_", "TEST_", "HOSTED_"):
            self.assertNotIn(secret, unsigned)
        for blocked in (
            "secrets: inherit",
            "upload-artifact",
            "contents: write",
            "pull_request",
            "depot-",
            "actions/cache",
        ):
            self.assertNotIn(blocked, caller + job + unsigned)
        self.assertIn("needs: [plan, assemble, example, notarize, verify, upgrade]", caller)
        self.assertIn("needs: [plan, assemble, example]", caller)
        self.assertIn("inputs.target == 'macos-arm64' && 'macos-26' || 'macos-26-intel'", job)
        self.assertEqual(caller.count("target: ${{ inputs.target }}"), 5)
        self.assertIn("CLIENT_TARGET: ${{ inputs.target }}", job)
        for name in (
            *worker.integration.SIGNING,
            "HOSTED_SIGNER_REVISION",
            "SIGNER_READ_TOKEN",
            "HOSTED_RECEIPT",
            "HOSTED_RUN",
        ):
            self.assertEqual(caller.count("secrets." + name), 1)
            self.assertIn("secrets." + name, caller.split("  notarize:\n")[1].split("  verify:\n")[0])
            self.assertEqual(job.count("secrets." + name), 1)
