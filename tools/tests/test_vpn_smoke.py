import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import vpn_smoke


class VPNHeadlessTests(unittest.TestCase):
    def test_server_routes_and_counts_use_the_fixture_listener(self):
        config = {"public": "http://127.0.0.1:32123"}
        with patch.object(vpn_smoke, "HTTPConnection") as connect:
            response = connect.return_value.getresponse.return_value.__enter__.return_value
            response.status = 204
            vpn_smoke.server_request(config, "/routing/split")
            connect.assert_called_with("127.0.0.1", 32123, timeout=3)
            connect.return_value.request.assert_called_with("GET", "/routing/split")
            response.status = 200
            response.read.return_value = b'{"public:/probe":1}'
            self.assertEqual(vpn_smoke.server_request(config, "/counts"), {"public:/probe": 1})

    def test_full_and_split_origin_counts_prove_the_selected_route(self):
        before = {"public:/probe": 12, "private:/probe": 4, "direct-public:/probe": 8}
        for routing, direct in [("full", 8), ("split", 12)]:
            after = {"public:/probe": 24, "private:/probe": 10, "direct-public:/probe": 8 + direct}
            vpn_smoke.check_routing_counts(before, after, routing)
            for key in after:
                with self.subTest(routing=routing, key=key), self.assertRaises(RuntimeError):
                    vpn_smoke.check_routing_counts(before, dict(after, **{key: after[key] - 1}), routing)

    def test_rejects_old_normal_and_running_apps_before_browser_launch(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Aven.app"
            library = app / "Contents/Frameworks/AvenUI.dylib"
            library.parent.mkdir(parents=True)
            library.write_bytes(b"old build")
            with patch.object(vpn_smoke.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "lacks the hidden"):
                    vpn_smoke.preflight(app)
                run.assert_not_called()
                library.write_bytes(vpn_smoke.PROTOCOL.encode())
                run.return_value = subprocess.CompletedProcess([], 1, "", "")
                with self.assertRaisesRegex(ValueError, "signed VPN fixture"):
                    vpn_smoke.preflight(app)
                run.return_value = subprocess.CompletedProcess([], 0, vpn_smoke.FIXTURE + "\n", "")
                with patch.object(vpn_smoke.macos_run, "processes", return_value=[123]):
                    with self.assertRaisesRegex(ValueError, "already running"):
                        vpn_smoke.preflight(app)

    def test_explicit_guest_selection_never_falls_back_to_the_host(self):
        with (
            patch.dict(os.environ, {"AVEN_SMOKE_VM": "chosen-guest"}),
            patch.object(vpn_smoke.sys, "platform", "darwin"),
            patch.object(vpn_smoke.subprocess, "Popen") as launch,
        ):
            with self.assertRaisesRegex(ValueError, "no host browser"):
                vpn_smoke.run(Path("missing.app"), "version", Path("missing-server"))
            launch.assert_not_called()

    def test_complete_matching_hidden_matrix_is_required(self):
        report = {
            "passed": True,
            "headless": True,
            "vpnProtocol": vpn_smoke.PROTOCOL,
            "chromiumVersion": "test",
            "checks": ["vpn-off-public-only", "vpn-private-https-page"],
        }
        with self.assertRaises(RuntimeError):
            vpn_smoke.check_report(report, "test")
        for policy in ("block", "allowDirect"):
            report["checks"] += [
                f"vpn-connected-{policy}-both-origins",
                f"vpn-connected-auxiliary-pages-{policy}",
                f"vpn-retired-inflight-{policy}",
                f"vpn-disconnected-{policy}",
                f"vpn-disabled-{policy}-public-only",
            ]
        vpn_smoke.check_report(report, "test")
        for field, value in [
            ("headless", False),
            ("passed", False),
            ("chromiumVersion", "old"),
            ("vpnProtocol", "old"),
        ]:
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                vpn_smoke.check_report(dict(report, **{field: value}), "test")
