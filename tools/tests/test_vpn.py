import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import vpn


class VPNPackagingTests(unittest.TestCase):
    def testChangedSDKRequiresAnExplicitRollbackPlan(self):
        with tempfile.TemporaryDirectory() as directory:
            slot = Path(directory)
            binary = slot / "aven-vpn"
            binary.write_bytes(b"working provider")
            (slot / "helper.json").write_text(json.dumps({"sdk": {"/old/library": "hash"}}))
            with (
                mock.patch.object(vpn, "SLOT", slot),
                mock.patch.object(vpn.platform, "system", return_value="Darwin"),
                mock.patch.object(vpn.platform, "machine", return_value="arm64"),
                mock.patch.object(vpn, "run", return_value="go fixture") as runner,
                mock.patch.object(vpn, "digest", return_value="hash"),
                mock.patch.object(vpn, "dependencies", return_value={"library": slot / "library"}),
            ):
                with self.assertRaisesRegex(ValueError, "SDK changed"):
                    vpn.build()
                runner.assert_called_once()
                self.assertEqual(runner.call_args.args[1:], ("version",))
                self.assertEqual(runner.call_args.kwargs["cwd"], vpn.MODULE)
                self.assertEqual(runner.call_args.kwargs["env"]["GOMODCACHE"], str(vpn.ROOT / ".local/go-mod"))
            self.assertEqual(binary.read_bytes(), b"working provider")

    def testExplicitFixtureBinaryUsesNormalDependencyPackagingWithoutBuildingProduction(self):
        import engine

        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Aven.app"
            binary = Path(directory) / "fixture-helper"
            binary.write_bytes(b"test helper")
            with (
                mock.patch.object(vpn, "build") as build,
                mock.patch.object(vpn, "dependencies", return_value={}),
                mock.patch.object(vpn, "run", return_value=""),
                mock.patch.object(
                    engine,
                    "stage_file",
                    side_effect=lambda source, destination: (
                        destination.write_bytes(source.read_bytes()) if source == binary else None
                    ),
                ),
            ):
                helper = vpn.stage(app, binary=binary)
                build.assert_not_called()
                self.assertEqual(helper.read_bytes(), b"test helper")
                self.assertTrue(helper.stat().st_mode & 0o100)

    def testDependencyParserKeepsPathsWithSpaces(self):
        result = vpn.dependency_paths(
            "test:\n\t/opt/homebrew/Cellar/example/lib/lib example.dylib (compatibility version 1.0.0, current version 1.0.0)\n"
        )
        self.assertEqual(result, ["/opt/homebrew/Cellar/example/lib/lib example.dylib"])

    def testUnexpectedRuntimeSearchPathIsRejected(self):
        with mock.patch.object(
            vpn, "run", return_value="helper:\n\t@rpath/unknown.dylib (compatibility version 1.0.0)\n"
        ):
            with self.assertRaisesRegex(ValueError, "Unexpected non-system"):
                vpn.dependencies(Path("/private/tmp/helper"))

    def testSourcesExcludeDocumentationAndIncludeProtocolAndProvider(self):
        paths = vpn.sources()
        self.assertIn("network/vpn/broker/control.go", paths)
        self.assertIn("network/vpn/openconnect/provider_darwin.c", paths)
        self.assertIn("network/vpn/go.mod", paths)
        self.assertNotIn("network/vpn/README.md", paths)
