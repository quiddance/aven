import datetime
import hashlib
import importlib.util
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location("engine", Path(__file__).parents[1] / "engine.py")
engine = importlib.util.module_from_spec(spec)
spec.loader.exec_module(engine)


class CanvasBrokerTests(unittest.TestCase):
    def test_synchronous_readback_is_available_during_prerender_activation(self):
        # A deferred sync binder can deadlock a prerenderingchange handler
        # against the renderer's own activation acknowledgement.
        patch_path = engine.ROOT / engine.MAC_CHROMIUM / "patches/native-ui.patch"
        source = patch_path.read_text()
        policy = source.split("+++ b/content/browser/mojo_binder_policy_applier.cc\n", 1)[1].split("\n--- a/", 1)[0]
        self.assertIn("kSyncMethodInterfaces", policy)
        self.assertIn(
            '"lorica.mojom.CanvasReadback"', "\n".join(line for line in policy.splitlines() if line.startswith("+"))
        )
        self.assertIn("&lorica::fingerprint::BindFrame", source)
        self.assertIn("&lorica::fingerprint::BindWorker", source)

    def test_media_sdk_hooks_cover_script_visible_results(self):
        source = (engine.ROOT / engine.MAC_CHROMIUM / "patches/native-ui.patch").read_text()
        hooks = [line for line in source.splitlines() if line.startswith("+") and "lorica::media::" in line]
        for method in ("ReadPixels", "DiscloseRenderer", "AdapterInfo", "Offline", "Analyse"):
            self.assertEqual(
                sum(f"lorica::media::{method}(" in line for line in hooks), 4 if method == "Analyse" else 1
            )
        self.assertIn('#include "aven_embedder/lorica_webgpu.h"', source)
        self.assertIn("lorica::media::Transfer::Copied(", source)
        self.assertIn("receipt.complete(drawingBufferFormat())", source)
        self.assertLess(
            source.index("lorica::media::Offline("), source.index("resolver->Resolve(rendered_buffer.Get())")
        )

    def test_signal_sdk_hooks_cover_browser_and_renderer_routes(self):
        source = (engine.ROOT / engine.MAC_CHROMIUM / "patches/native-ui.patch").read_text()
        hooks = "\n".join(line for line in source.splitlines() if line.startswith("+"))
        # Profile, renderer, two prefetch paths and signed exchange selection.
        self.assertEqual(hooks.count("lorica::signals::Languages("), 5)
        # These two routes receive stored preferences even for private pages.
        self.assertEqual(hooks.count("IsOffTheRecord(), language::GetIncognitoLanguageList"), 2)
        self.assertEqual(hooks.count("lorica_signal_memory("), 4)
        self.assertIn("lorica_signal_processors(", hooks)
        for name in (
            "Depth",
            "ScreenRect",
            "ColorBits",
            "EqualScreens",
            "Font",
            "FilterVoices",
            "FilterDevices",
            "FilterInventory",
        ):
            self.assertIn(f"lorica::signals::{name}(", hooks)


class CanvasDiscoveryTests(unittest.TestCase):
    def test_folio_type_and_handler_follow_editor_availability(self):
        original = {"CFBundleDocumentTypes": [{"LSItemContentTypes": ["public.html"]}]}
        info = plistlib.loads(plistlib.dumps(original))
        engine.configure_folio_documents(info, False)
        self.assertEqual(info, original)
        for _ in range(2):
            engine.configure_folio_documents(info, True)
        (declaration,) = info["UTExportedTypeDeclarations"]
        self.assertEqual(declaration["UTTypeTagSpecification"]["public.filename-extension"], ["folio"])
        web, folio = info["CFBundleDocumentTypes"]
        self.assertEqual(web, original["CFBundleDocumentTypes"][0])
        self.assertEqual(folio["LSItemContentTypes"], [declaration["UTTypeIdentifier"]])
        self.assertEqual(folio["LSHandlerRank"], "Owner")
        engine.configure_folio_documents(info, False)
        self.assertEqual(info["CFBundleDocumentTypes"], original["CFBundleDocumentTypes"])
        self.assertFalse(info.get("UTExportedTypeDeclarations"))

    def testNativeCanvasRequiresMatchingEidosBesideOverride(self):
        with tempfile.TemporaryDirectory() as temporary:
            canvas = Path(temporary) / "alternate"
            with patch.dict(os.environ, {"AVEN_CANVAS_PATH": str(canvas)}):
                with self.assertRaisesRegex(ValueError, "eidos-canvas"):
                    engine.canvas_inputs()
                gpu = canvas.parent / "eidos/crates/eidos-canvas"
                (gpu / "apple").mkdir(parents=True)
                (gpu / "apple/Package.swift").touch()
                (gpu / "Cargo.toml").touch()
                with self.assertRaisesRegex(ValueError, "native Eidos renderer"):
                    engine.canvas_inputs()

    def testStandaloneCanvasAndExplicitOverride(self):
        with tempfile.TemporaryDirectory() as temporary, patch.dict(os.environ):
            os.environ.pop("AVEN_CANVAS_PATH", None)
            root = Path(temporary)
            with patch.object(engine, "ROOT", root / "browser"):
                old = root / "aven-services/canvas/render/src/folio.rs"
                old.parent.mkdir(parents=True)
                old.touch()
                self.assertIsNone(engine.canvas_root())
                canvas = root / "aven-canvas"
                marker = canvas / "render/src/folio.rs"
                marker.parent.mkdir(parents=True)
                marker.touch()
                self.assertEqual(engine.canvas_root(), canvas)
                os.environ["AVEN_CANVAS_PATH"] = str(root / "alternate")
                self.assertEqual(engine.canvas_root(), root / "alternate")
                os.environ["AVEN_CANVAS_PATH"] = "relative"
                with self.assertRaises(ValueError):
                    engine.canvas_root()


class UpdateVerificationTests(unittest.TestCase):
    @staticmethod
    def profile_output(decoded, identity, certificate):
        def output(command):
            if command == ["/usr/bin/security", "find-certificate", "-a", "-Z"]:
                digest = hashlib.sha256(certificate).hexdigest()
                return f"SHA-256 hash: {digest}\nSHA-1 hash: {identity}\n".encode()
            if command[:3] == ["security", "cms", "-D"]:
                return plistlib.dumps(decoded)
            raise AssertionError(command)

        return output

    def test_signing_selector_matches_one_distinct_certificate_across_keychains(self):
        identity = "B" * 40
        first = self.profile_output({}, identity, b"fixture")
        other = self.profile_output({}, "A" * 40, b"other")
        command = ["/usr/bin/security", "find-certificate", "-a", "-Z"]
        inventory = other(command) + first(command) + first(command)
        with patch.object(engine.subprocess, "check_output", return_value=inventory):
            self.assertEqual(engine.signing_certificate_sha256(identity), hashlib.sha256(b"fixture").digest())

    def testSecurityProfileMustAuthorizeExactAppCertificateAndKeychainGroup(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            app = local / "Aven.app"
            (app / "Contents").mkdir(parents=True)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "dev.aven.browser"}))
            profile = local / "fixture.provisionprofile"
            profile.write_bytes(b"dummy public profile")
            (local / "signing.json").write_text(json.dumps({"provisioning_profile": str(profile)}))
            cert = b"dummy public certificate"
            identity = "B" * 40
            decoded = {
                "Platform": ["OSX"],
                "DeveloperCertificates": [cert],
                "ExpirationDate": datetime.datetime.now() + datetime.timedelta(days=1),
                "Entitlements": {
                    "com.apple.developer.team-identifier": "123456789A",
                    "com.apple.application-identifier": "123456789A.*",
                    "keychain-access-groups": ["123456789A.*"],
                },
            }
            with (
                patch.object(engine, "LOCAL", local),
                patch.object(
                    engine.subprocess, "check_output", side_effect=self.profile_output(decoded, identity, cert)
                ),
            ):
                result = engine.security_entitlements(app, identity)
                self.assertEqual(
                    plistlib.loads(result.read_bytes())["keychain-access-groups"], ["123456789A.dev.aven.browser"]
                )
                with self.assertRaises(ValueError):
                    engine.security_entitlements(app, "A" * 40)
                decoded["DeveloperCertificates"] = [b"other public certificate"]
                with self.assertRaisesRegex(ValueError, "Mac profile"):
                    engine.security_entitlements(app, identity)
                decoded["DeveloperCertificates"] = [cert]
                decoded["Entitlements"]["com.apple.application-identifier"] = "123456789A.foreign"
                with self.assertRaises(ValueError):
                    engine.security_entitlements(app, identity)

    def test_browser_passkeys_require_an_explicit_managed_grant_and_web_handlers(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            app = local / "Aven.app"
            (app / "Contents").mkdir(parents=True)
            info = app / "Contents/Info.plist"
            bundle = "dev.aven.browser"
            identifier = "123456789A." + bundle
            profile = local / "fixture.provisionprofile"
            profile.write_bytes(b"fixture")
            cert = b"fixture certificate"
            identity = "C" * 40
            (local / "signing.json").write_text(json.dumps({"provisioning_profile": str(profile)}))
            allowed = {
                "com.apple.developer.team-identifier": "123456789A",
                "com.apple.application-identifier": identifier,
                "keychain-access-groups": ["123456789A.*"],
                "unrelated": True,
            }
            decoded = {
                "Platform": ["OSX"],
                "DeveloperCertificates": [cert],
                "ExpirationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
                + datetime.timedelta(days=1),
                "Entitlements": allowed,
            }

            def prepare(schemes):
                info.write_bytes(
                    plistlib.dumps(
                        {
                            "CFBundleIdentifier": bundle,
                            "CFBundleURLTypes": [{"CFBundleURLSchemes": schemes}],
                        }
                    )
                )
                with (
                    patch.object(engine, "LOCAL", local),
                    patch.object(
                        engine.subprocess, "check_output", side_effect=self.profile_output(decoded, identity, cert)
                    ),
                ):
                    return plistlib.loads(engine.security_entitlements(app, identity).read_bytes())

            key = engine.BROWSER_PASSKEYS
            for value in [False, 1, "true", ["*"]]:
                allowed[key] = value
                self.assertNotIn(key, prepare(["http", "https"]))
            allowed[key] = True
            enabled = prepare(["http", "https"])
            self.assertIs(enabled[key], True)
            self.assertEqual(enabled["keychain-access-groups"], [identifier])
            self.assertNotIn("unrelated", enabled)
            del allowed[key]
            self.assertNotIn(key, prepare(["http", "https"]))
            allowed[key] = True
            with self.assertRaisesRegex(ValueError, "HTTP"):
                prepare(["https"])
            allowed["com.apple.application-identifier"] = "123456789A.*"
            with self.assertRaisesRegex(ValueError, "explicit"):
                prepare(["http", "https"])

    def test_browser_signing_checks_the_result_and_rejects_inherited_grants(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            helper = root / "Aven Helper.app"
            app = root / "Aven.app"
            key = engine.BROWSER_PASSKEYS
            entitlements = root / "security.entitlements"
            entitlements.write_bytes(plistlib.dumps({key: True}))
            with (
                patch.object(engine, "run") as run,
                patch.object(engine, "security_entitlements", return_value=entitlements) as configure,
                patch.object(engine.subprocess, "check_output", return_value=entitlements.read_bytes()) as inspect,
            ):
                engine.sign_code([helper, app], "identity")
                configure.assert_called_once_with(app, "identity")
                self.assertNotIn("--entitlements", run.call_args_list[0].args)
                self.assertIn("--preserve-metadata=flags", run.call_args_list[1].args)
                self.assertIn(entitlements, run.call_args_list[1].args)
                inspect.assert_called_once_with(["codesign", "-d", "--entitlements", "-", "--xml", str(app)])
                with self.assertRaisesRegex(ValueError, "passkey"):
                    engine.verify_browser_passkeys(app, None)
                inspect.return_value = plistlib.dumps({key: False})
                for expected in (entitlements, None):
                    with self.assertRaisesRegex(ValueError, "passkey"):
                        engine.verify_browser_passkeys(app, expected)
                inspect.return_value = b""
                engine.verify_browser_passkeys(app, None)
                with self.assertRaisesRegex(ValueError, "passkey"):
                    engine.verify_browser_passkeys(app, entitlements)

    def testProfileStorageHelperIsStagedAsAnIndependentExecutableAndHardened(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            binary = root / "bin"
            binary.mkdir()
            source = binary / "CustosGuardian"
            source.write_bytes(b"fixture executable")
            legacy = root / "Aven.app/Contents/Helpers/AvenVaultGuardian"
            legacy.parent.mkdir(parents=True)
            legacy.write_bytes(b"retired helper")
            previous = legacy.with_name("AvenCryptoGuardian")
            previous.write_bytes(b"previous SDK helper")
            helper = engine.stage_profile_storage_helper(binary, root / "Aven.app")
            self.assertFalse(legacy.exists())
            self.assertFalse(previous.exists())
            self.assertEqual(helper.read_bytes(), source.read_bytes())
            self.assertNotEqual(helper.stat().st_ino, source.stat().st_ino)
            self.assertEqual(helper.stat().st_mode & 0o777, 0o755)
            with patch.object(engine, "run") as run:
                engine.sign_code([helper], "fixture certificate")
            self.assertIn("runtime", run.call_args.args)
            previous.symlink_to(root / "missing-foreign-helper")
            with self.assertRaisesRegex(ValueError, "aliased legacy guardian"):
                engine.stage_profile_storage_helper(binary, root / "Aven.app")

    def testCustosIsAnExplicitSourceInput(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with patch.object(engine, "CUSTOS_ROOT", root):
                with self.assertRaisesRegex(ValueError, "Clone the shared"):
                    engine.custos_inputs()
                for name in (
                    "Cargo.toml",
                    "Cargo.lock",
                    "Package.swift",
                    "include/custos.h",
                    "src/vault.rs",
                    "macos/Sources/Adapter.swift",
                ):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text("fixture")
                before = engine.custos_inputs()
                (root / "src/vault.rs").write_text("changed fixture")
                self.assertNotEqual(before, engine.custos_inputs())
                self.assertIn("macos/Sources/Adapter.swift", before)

    def testDepotToolsCannotShadowSigningOrOrdinaryBuildCommands(self):
        success = subprocess.CompletedProcess([], 0, stdout="")
        with patch.object(engine.subprocess, "run", return_value=success) as run:
            engine.run("codesign", "--verify", "/fixture.app")
            self.assertEqual(run.call_args.args[0][0], "codesign")
            shims = str(Path.home() / ".local/share/aven-build-guard/bin")
            original = engine.os.environ["PATH"].split(engine.os.pathsep)
            expected = [p for p in original if p != shims]
            self.assertEqual(run.call_args.kwargs["env"]["PATH"].split(engine.os.pathsep), expected)
            engine.run("caffeinate", "autoninja", "-C", "out")
            tool_directory = engine.LOCAL / "depot_tools"
            self.assertEqual(run.call_args.args[0][1], str(tool_directory / "autoninja"))
            self.assertTrue(run.call_args.kwargs["env"]["PATH"].endswith(engine.os.pathsep + str(tool_directory)))

    def testTransparencyResourcesShipWithLicenseAndRequireBuildOutput(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            binary = root / "bin"
            resources = binary / "Aven_AvenKit.bundle/Resources"
            resources.mkdir(parents=True)
            (resources / "transparency.json").write_text("{}")
            (resources / "Zen-Internet-LICENSE.txt").write_text("MIT attribution fixture")
            app = root / "Aven.app"
            engine.stage_swift_resources(binary, app)
            packaged = app / "Contents/Resources/Aven_AvenKit.bundle/Resources"
            self.assertEqual((packaged / "transparency.json").read_text(), "{}")
            self.assertEqual((packaged / "Zen-Internet-LICENSE.txt").read_text(), "MIT attribution fixture")
            self.assertIn("EasyPrivacy", (app / "Contents/Resources/ContentBlockingNotices.txt").read_text())
            self.assertIn("MIT", (app / "Contents/Resources/CustosNotices.txt").read_text())
            self.assertFalse((app / "Contents/Resources/AdGuardScriptletsLicense.txt").exists())
            (resources / "transparency.json").unlink()
            with self.assertRaisesRegex(ValueError, "missing from the Swift build"):
                engine.stage_swift_resources(binary, app)

    def setUp(self):
        self.lock = dict(
            schema=1,
            version="158.0.8127.18",
            commit="a" * 40,
            depot_tools_commit="b" * 40,
            upstream=engine.UPSTREAM,
            target="arm64-mac",
        )
        self.artifacts = {"engine": "abc", "ui": "def"}
        self.receipt = dict(
            passed=True,
            inputs="tested-inputs",
            lock=self.lock,
            app="app",
            artifacts=self.artifacts,
            checks=[
                "patch-application",
                "dependency-revisions",
                "native-build",
                "swift-tests",
                "update-tool-tests",
                "renderer-smoke",
                "snapshot-smoke",
            ],
        )

    def testBlockerBuildUsesLockedDependenciesAndTestsBeforeReleaseBuild(self):
        with patch.dict(os.environ, GITHUB_ACTIONS="false"), patch.object(engine, "run") as run:
            engine.build_adblock()
        calls = [call.args for call in run.call_args_list]
        self.assertEqual(len(calls), 2)
        self.assertIn("test", calls[0])
        self.assertIn(engine.ROOT / "tools/build_sessions.py", calls[0])
        self.assertNotIn(engine.ROOT / "tools/build_sessions.py", calls[1])
        self.assertIn("--release", calls[1])
        self.assertIn("aarch64-apple-darwin", calls[1])
        for arguments in calls:
            self.assertIn("--locked", arguments)
            self.assertIn("CARGO_HOME=" + str(engine.LOCAL / "cargo-home"), arguments)
            self.assertIn(engine.ROOT / "chromium/adblock/Cargo.toml", arguments)

    def test_source_kit_adblock_build_does_not_require_a_git_checkout(self):
        with (
            tempfile.TemporaryDirectory() as folder,
            patch.dict(os.environ, GITHUB_ACTIONS="false"),
            patch.object(engine, "ROOT", Path(folder)),
            patch.object(engine, "run") as run,
        ):
            engine.build_adblock()
        tests, release = [call.args for call in run.call_args_list]
        self.assertEqual(tests[4:6], ("cargo", "test"))
        self.assertEqual(release[4:7], ("cargo", "build", "--release"))

    def testFailedMissingAndStaleVerificationCannotBeAccepted(self):
        for receipt, lock, inputs in [
            ({}, self.lock, "tested-inputs"),
            ({**self.receipt, "passed": False}, self.lock, "tested-inputs"),
            (self.receipt, self.lock, "edited-sources"),
            (self.receipt, {**self.lock, "commit": "c" * 40}, "tested-inputs"),
        ]:
            with self.subTest(receipt=receipt, inputs=inputs), self.assertRaises(ValueError):
                engine.validate_receipt(receipt, lock, inputs)

    def testDevelopmentLauncherRejectsWidevineOptIn(self):
        import runpy

        launcher = Path(__file__).parents[1] / "run.py"
        for argument in ("--aven-enable-widevine", "--aven-enable-widevine=true"):
            with (
                self.subTest(argument=argument),
                patch.object(sys, "argv", [str(launcher), "/tmp/Aven.app", argument]),
                patch("os.execv") as execute,
                self.assertRaisesRegex(SystemExit, "Widevine is unavailable"),
            ):
                runpy.run_path(str(launcher), run_name="__main__")
            execute.assert_not_called()

    def testDevelopmentLauncherRefusesUnrelatedFiles(self):
        import runpy

        launcher = Path(__file__).parents[1] / "run.py"
        with (
            patch.object(sys, "argv", [str(launcher), "/tmp/unrelated.txt"]),
            patch("os.execv") as execute,
            self.assertRaisesRegex(SystemExit, "application bundle"),
        ):
            runpy.run_path(str(launcher), run_name="__main__")
        execute.assert_not_called()

    def testLocalWidevineMarkerCannotEnableDevelopmentLaunch(self):
        import runpy

        launcher = Path(__file__).parents[1] / "run.py"
        for enabled in (False, True):
            with (
                self.subTest(enabled=enabled),
                patch.object(sys, "argv", [str(launcher), "/tmp/Aven.app"]),
                patch.dict(engine.os.environ),
                patch.object(Path, "is_file", lambda path, enabled=enabled: path.name == "Aven" or enabled),
                patch("os.execv") as execute,
            ):
                runpy.run_path(str(launcher), run_name="__main__")
            executable, arguments = execute.call_args.args
            self.assertEqual(executable, "/usr/bin/open")
            self.assertEqual(arguments[:4], [executable, "-n", str(Path("/tmp/Aven.app").resolve()), "--env"])
            self.assertTrue(arguments[4].startswith("AVEN_WORKSPACE_PATH="))
            self.assertEqual(arguments[5], "--args")
            self.assertNotIn("--aven-enable-widevine", arguments)
            self.assertIn("--disable-sync", arguments)
            self.assertIn("--disable-background-networking", arguments)
            self.assertTrue(any(value.startswith("--user-data-dir=") for value in arguments))

    def testStagingPreservesOpenFilesAndDoesNotRewriteIdenticalBytes(self):
        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary) / "source"
            target = Path(temporary) / "library"
            source.write_bytes(b"new library")
            target.write_bytes(b"old library")
            with target.open("rb") as running:
                self.assertTrue(engine.stage_file(source, target))
                self.assertEqual(running.read(), b"old library")
            self.assertEqual(target.read_bytes(), b"new library")
            before = target.stat()
            self.assertFalse(engine.stage_file(source, target))
            self.assertEqual((target.stat().st_ino, target.stat().st_mtime_ns), (before.st_ino, before.st_mtime_ns))

    def testMissingRuntimeGateAndChangedArtifactsCannotBeAccepted(self):
        with self.assertRaises(ValueError):
            engine.validate_receipt({**self.receipt, "checks": ["native-build"]}, self.lock, "tested-inputs")
        with self.assertRaises(ValueError):
            engine.validate_receipt({**self.receipt, "checks": self.receipt["checks"][:-1]}, self.lock, "tested-inputs")
        with patch.object(engine, "artifacts", return_value={"engine": "changed"}):
            with self.assertRaises(ValueError):
                engine.validate_receipt(self.receipt, self.lock, "tested-inputs")
        with patch.object(engine, "artifacts", return_value=self.artifacts):
            engine.validate_receipt(self.receipt, self.lock, "tested-inputs")

    def testDevelopmentReceiptCannotBeAcceptedEvenWithAllGateNames(self):
        with self.assertRaisesRegex(ValueError, "Development receipts"):
            engine.validate_receipt({**self.receipt, "profile": "development"}, self.lock, "tested-inputs")

    def testDevelopmentRequiresAnUnchangedVerifiedNativeBaseline(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            (local / "accepted.json").write_text(
                json.dumps({**self.receipt, "native_inputs": "old", "signing_identity": "A" * 40})
            )
            with (
                patch.object(engine, "LOCAL", local),
                patch.object(engine, "inputs", return_value="inputs"),
                patch.object(engine, "artifacts", return_value=self.artifacts),
                patch.object(engine, "native_inputs", return_value="changed"),
                patch.object(engine, "signing_identity", return_value="A" * 40),
                patch.object(engine, "run") as run,
            ):
                with self.assertRaisesRegex(ValueError, "run full verify"):
                    engine.develop(self.lock)
                run.assert_not_called()

    def testDevelopmentReusesEngineLibrariesAndMakesRendererChecksOptional(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary).resolve()
            baseline = local / "verified/out/Aven.app"
            for name in ("Contents/MacOS/Aven", "Contents/Frameworks/AvenUI.dylib"):
                path = baseline / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"verified engine")
            (baseline.parent / "component.dylib").write_bytes(b"verified library")
            binary = local / "swift-bin"
            binary.mkdir()
            (binary / "libAvenUI.dylib").write_bytes(b"updated UI")
            (binary / "CustosGuardian").write_bytes(b"updated encrypted storage helper")
            resources = binary / "Aven_AvenKit.bundle/Resources"
            resources.mkdir(parents=True)
            (resources / "transparency.json").write_text('{"example.com": "html {}"}')
            receipt = {
                **self.receipt,
                "app": str(baseline),
                "artifacts": engine.artifacts(baseline),
                "native_inputs": "native",
                "signing_identity": "A" * 40,
                "designated_requirement": "stable",
            }
            accepted = local / "accepted.json"
            accepted.write_text(json.dumps(receipt))
            calls = []

            def run(*args, **kwargs):
                calls.append(args)
                if args[0] == "cp":
                    shutil.copytree(args[-2], args[-1])
                return str(binary) if "--show-bin-path" in args else ""

            def targets(app):
                return [app.parent / "component.dylib", app / "Contents/Frameworks/AvenUI.dylib", app]

            with (
                patch.object(engine, "LOCAL", local),
                patch.object(engine, "inputs", return_value="inputs"),
                patch.object(engine, "native_inputs", return_value="native"),
                patch.object(engine, "signing_identity", return_value="A" * 40),
                patch.object(engine, "designated_requirement", return_value="stable"),
                patch.object(engine, "require_stopped"),
                patch.object(engine, "stage_browser_branding") as branding,
                patch.object(engine, "build_custos") as custos_build,
                patch.object(engine, "build_canvas") as canvas_build,
                patch.dict(sys.modules, {"vpn": (vpn := Mock())}),
                patch.object(engine, "signing_targets", side_effect=targets),
                patch.object(engine, "verify_browser_passkeys"),
                patch.object(engine, "run", side_effect=run),
            ):
                app = engine.develop(self.lock)
                library = app.parent / "component.dylib"
                unchanged = (library.stat().st_ino, library.stat().st_mtime_ns, library.read_bytes())
                engine.develop(self.lock)
                self.assertEqual(custos_build.call_count, 2)
                self.assertEqual(canvas_build.call_count, 2)
                self.assertEqual(vpn.stage.call_count, 2)
                self.assertEqual((library.stat().st_ino, library.stat().st_mtime_ns, library.read_bytes()), unchanged)
                self.assertEqual(sum(call[0] == "cp" for call in calls), 1)
                self.assertFalse(any("tools/smoke.py" in call for call in calls))
                self.assertFalse(any(call[0] in ("gn", "gclient", "autoninja") for call in calls))
                self.assertFalse(any(call[0] == "codesign" and call[-1] == library for call in calls))
                self.assertEqual((app / "Contents/Frameworks/AvenUI.dylib").read_bytes(), b"updated UI")
                self.assertEqual(
                    (app / "Contents/Resources/Aven_AvenKit.bundle/Resources/transparency.json").read_text(),
                    '{"example.com": "html {}"}',
                )
                engine.develop(self.lock, smoke=True)
                self.assertEqual(sum("tools/smoke.py" in call for call in calls), 1)
                self.assertTrue(all(call.kwargs == {"development": True} for call in branding.call_args_list))
            state = json.loads((local / "development/receipt.json").read_text())
            self.assertTrue(state["passed"])
            self.assertEqual(state["profile"], "development")
            self.assertIn("renderer-smoke", state["checks"])
            self.assertEqual(json.loads(accepted.read_text()), receipt)

    def testRunningDevelopmentBundleCannotBeRewritten(self):
        with patch.object(engine.subprocess, "run", return_value=subprocess.CompletedProcess(["pgrep"], 0)):
            with self.assertRaisesRegex(ValueError, "Quit Aven"):
                engine.require_stopped("pattern", "Quit Aven")
        with patch.object(engine.subprocess, "run", return_value=subprocess.CompletedProcess(["pgrep"], 1)):
            engine.require_stopped("pattern", "Quit Aven")
        with patch.object(
            engine.subprocess, "run", return_value=subprocess.CompletedProcess(["pgrep"], 2, stderr="failure")
        ):
            with self.assertRaises(subprocess.CalledProcessError):
                engine.require_stopped("pattern", "Quit Aven")

    def testBrowserAndBothNotificationHelpersUseAvenIconWithoutChangingIdentity(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            icon = root / "assets/aven-icon/fold/ivory.icns"
            icon.parent.mkdir(parents=True)
            icon.write_bytes(b"Aven icon")
            catalog = root / "Assets.car"
            catalog.write_bytes(b"Aven AppIcon")
            compiler = patch.object(engine, "compile_browser_icon_catalog", return_value=catalog)
            compile_catalog = compiler.start()
            self.addCleanup(compiler.stop)
            dock = patch.object(engine, "stage_dock_tile", return_value=False)
            self.addCleanup(dock.stop)
            stage_dock = dock.start()
            artwork = patch.object(engine, "stage_engine_artwork", return_value=False)
            self.addCleanup(artwork.stop)
            stage_artwork = artwork.start()
            for name in ("ivory", "cobalt", "midnight", "ember"):
                (icon.parent / f"{name}.png").write_bytes(name.encode())
            app = root / "Aven.app"
            helpers = app / "Contents/Frameworks/Aven Framework.framework/Versions/1/Helpers"
            bundles = [
                app,
                helpers / "Aven Helper (Alerts).app",
                helpers / "Aven Helper (Aperitif Alerts).app",
                helpers / "Aven Helper (Renderer).app",
            ]
            for bundle in bundles:
                contents = bundle / "Contents"
                (contents / "Resources").mkdir(parents=True)
                (contents / "Resources/app.icns").write_bytes(b"Chromium icon")
                (contents / "Resources/Assets.car").write_bytes(b"Chromium AppIcon")
                identifier = (
                    "dev.aven.browser" if bundle == app else "dev.aven.browser.framework.AlertNotificationService"
                )
                if "Renderer" in bundle.name:
                    identifier = "dev.aven.browser.helper.renderer"
                (contents / "Info.plist").write_bytes(
                    plistlib.dumps(
                        dict(CFBundleIdentifier=identifier, CFBundleIconFile="app.icns", CFBundleIconName="AppIcon")
                    )
                )
            originals = [(p / "Contents/Info.plist").read_bytes() for p in bundles]
            with patch.object(engine, "ROOT", root), patch.object(engine, "run") as sign:
                self.assertTrue(engine.stage_browser_branding(app, self.lock))
                self.assertEqual(compile_catalog.call_count, 1)
                stage_dock.assert_called_once_with(app, nightly=False)
                self.assertEqual(stage_artwork.call_args.args[:2], (app, self.lock))
                self.assertEqual(compile_catalog.call_args.args[0], icon)
                self.assertFalse(engine.stage_browser_branding(app, self.lock))
                # An incremental update must repair a stale catalog even with the plist already branded.
                (app / "Contents/Resources/Assets.car").write_bytes(b"Chromium AppIcon")
                self.assertTrue(engine.stage_browser_branding(app, self.lock))
                sign.assert_not_called()
            for name in ("ivory", "cobalt", "midnight", "ember"):
                self.assertEqual((app / f"Contents/Resources/AvenIcons/{name}.png").read_bytes(), name.encode())
            for bundle, original in zip(bundles[:3], originals[:3], strict=True):
                info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
                self.assertEqual(info.get("NSDockTilePlugIn"), engine.DOCK_PLUGIN if bundle == app else None)
                self.assertEqual(info["CFBundleIconName"], "AppIcon")
                self.assertEqual(info["CFBundleIconFile"], "Aven.icns")
                self.assertEqual(info["CFBundleIdentifier"], plistlib.loads(original)["CFBundleIdentifier"])
                self.assertEqual((bundle / "Contents/Resources/Aven.icns").read_bytes(), icon.read_bytes())
                self.assertEqual((bundle / "Contents/Resources/app.icns").read_bytes(), icon.read_bytes())
                self.assertEqual((bundle / "Contents/Resources/Assets.car").read_bytes(), catalog.read_bytes())
            self.assertEqual((bundles[3] / "Contents/Resources/Assets.car").read_bytes(), b"Chromium AppIcon")
            self.assertEqual((bundles[3] / "Contents/Info.plist").read_bytes(), originals[3])
            self.assertEqual((bundles[3] / "Contents/Resources/app.icns").read_bytes(), b"Chromium icon")
            info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
            self.assertEqual(info["CFBundleShortVersionString"], "1.0.0")
            self.assertEqual(info["CFBundleVersion"], "1.0.0")
            self.assertEqual(info["NSHumanReadableCopyright"], "Copyright © 2026 Quiddance, LLC. All rights reserved.")
            self.assertFalse(info["AvenDevelopmentBuild"])
            with patch.object(engine, "ROOT", root):
                engine.stage_browser_branding(app, self.lock, development=True)
                self.assertTrue(plistlib.loads((app / "Contents/Info.plist").read_bytes())["AvenDevelopmentBuild"])
                engine.stage_browser_branding(app, self.lock)
                self.assertFalse(plistlib.loads((app / "Contents/Info.plist").read_bytes())["AvenDevelopmentBuild"])

    def testMissingNotificationHelpersCannotSilentlySkipBranding(self):
        with tempfile.TemporaryDirectory() as temporary:
            with self.assertRaisesRegex(ValueError, "Notification helper bundles are missing"):
                engine.stage_browser_branding(Path(temporary) / "Aven.app", self.lock)

    def testSigningIdentityMustBeConfiguredAndCannotFallBackToAdHoc(self):
        with tempfile.TemporaryDirectory() as temporary, patch.object(engine, "LOCAL", Path(temporary)):
            with self.assertRaisesRegex(ValueError, "Configure"):
                engine.signing_identity()
            config = Path(temporary) / "signing.json"
            for identity in ["-", "Apple Development", "a" * 39, None]:
                config.write_text(json.dumps({"identity": identity}))
                with self.subTest(identity=identity), self.assertRaises(ValueError):
                    engine.signing_identity()
            config.write_text(json.dumps({"identity": "a" * 40}))
            self.assertEqual(engine.signing_identity(), "A" * 40)

    def testDockTilePackagingAndSigningOrder(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary).resolve() / "Aven.app"
            (app / "Contents/MacOS").mkdir(parents=True)
            (app / "Contents/MacOS/Aven").write_bytes(b"app")
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "Aven"}))

            def compile_plugin(*args):
                self.assertIn("-bundle", args)
                self.assertIn("-fobjc-arc", args)
                args[-1].write_bytes(b"\xcf\xfa\xed\xfe" + b"fixture")

            with patch.object(engine, "run", side_effect=compile_plugin):
                self.assertTrue(engine.stage_dock_tile(app))
                self.assertFalse(engine.stage_dock_tile(app))
            plugin = app / "Contents/PlugIns" / engine.DOCK_PLUGIN
            info = plistlib.loads((plugin / "Contents/Info.plist").read_bytes())
            self.assertEqual(info["NSPrincipalClass"], "AvenDockTile")
            self.assertEqual(info["CFBundleIdentifier"], "dev.aven.browser.docktile")
            self.assertEqual(engine.signing_targets(app), [plugin, app])
            with patch.object(engine, "run", side_effect=compile_plugin) as compile_tile:
                self.assertTrue(engine.stage_dock_tile(app, nightly=True))
                self.assertIn("-DAvenDockTile=AvenNightlyDockTile", compile_tile.call_args.args)
            info = plistlib.loads((plugin / "Contents/Info.plist").read_bytes())
            self.assertEqual(info["NSPrincipalClass"], "AvenNightlyDockTile")
            self.assertEqual(info["CFBundleIdentifier"], "dev.aven.browser.nightly.docktile")

    def testSigningCoversMachOLeavesBeforeBundlesAndRegeneratesRequirements(self):
        with tempfile.TemporaryDirectory() as temporary:
            runtime = Path(temporary).resolve() / "out"
            app = runtime / "Aven.app"
            framework = app / "Contents/Frameworks/Aven Framework.framework"
            helper = framework / "Versions/1/Helpers/Aven Helper.app"
            for bundle, executable in [(app, "Aven"), (framework, "Aven Framework"), (helper, "Aven Helper")]:
                is_app = bundle.suffix == ".app"
                info = bundle / ("Contents/Info.plist" if is_app else "Resources/Info.plist")
                info.parent.mkdir(parents=True, exist_ok=True)
                info.write_bytes(plistlib.dumps({"CFBundleExecutable": executable}))
                binary = bundle / ("Contents/MacOS" if is_app else "") / executable
                binary.parent.mkdir(parents=True, exist_ok=True)
                binary.write_bytes(b"\xcf\xfa\xed\xfe" + b"bundle executable")
            library = runtime / "libcomponent.dylib"
            library.write_bytes(b"\xcf\xfa\xed\xfe" + b"component library")
            crashpad = framework / "Versions/1/Helpers/crashpad_handler"
            crashpad.write_bytes(b"\xca\xfe\xba\xbe" + b"universal executable")
            (app / "Contents/resource.dat").write_bytes(b"not executable")
            (app / "Contents/alias.dylib").symlink_to(library)
            targets = engine.signing_targets(app)
            self.assertEqual(targets[-3:], [helper, framework, app])
            self.assertEqual(set(targets[:-3]), {library, crashpad})
            identity = "A" * 40
            with (
                patch.object(engine, "run") as run,
                patch.object(engine, "security_entitlements", return_value=None),
                patch.object(engine, "verify_browser_passkeys") as verify,
            ):
                engine.sign_browser(app, identity)
                verify.assert_called_once_with(app, None)
            signing = run.call_args_list[:-1]
            self.assertEqual([call.args[-1] for call in signing], targets)
            for call in signing:
                self.assertIn(identity, call.args)
                self.assertIn("--preserve-metadata=entitlements,flags", call.args)
                self.assertFalse(any("requirements," in str(arg) for arg in call.args))
            self.assertIn('=certificate leaf = H"' + identity + '"', run.call_args.args)
            outside = Path(temporary) / "outside.dylib"
            outside.write_bytes(b"\xcf\xfa\xed\xfe")
            (app / "Contents/escape.dylib").symlink_to(outside)
            with self.assertRaisesRegex(ValueError, "escapes"):
                engine.signing_targets(app)

    def testDesignatedRequirementCannotRemainBoundToABuildHash(self):
        with patch.object(
            engine, "run", return_value='designated => identifier "dev.aven.browser" and anchor apple generic\n'
        ):
            self.assertEqual(
                engine.designated_requirement(Path("Aven.app")),
                'identifier "dev.aven.browser" and anchor apple generic',
            )
        with patch.object(engine, "run", return_value='designated => cdhash H"abc"\n'):
            with self.assertRaisesRegex(ValueError, "stable certificate"):
                engine.designated_requirement(Path("Aven.app"))

    def testChangedRequirementForTheSameCertificateBlocksVerification(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            (local / "accepted.json").write_text(
                json.dumps({"signing_identity": "A" * 40, "designated_requirement": "old identity"})
            )
            with (
                patch.object(engine, "LOCAL", local),
                patch.object(engine, "workspace", return_value=local / "work"),
                patch.object(engine, "inputs", return_value="inputs"),
                patch.object(engine, "build", return_value=Path("Aven.app")),
                patch.object(engine, "signing_identity", return_value="A" * 40),
                patch.object(engine, "designated_requirement", return_value="changed identity"),
            ):
                with self.assertRaisesRegex(ValueError, "continuity is broken"):
                    engine.verify(self.lock)
            self.assertFalse(json.loads((local / "work/verification.json").read_text())["passed"])

    def testSigningCertificateIsPartOfTheVerifiedInputs(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for name in [
                "Package.swift",
                "tools/macos_application.swift",
                "tools/macos_branding.swift",
                "core/Sources/AvenCore/Workspace.swift",
                "platforms/ios/Sources/AvenWebKit/WebKitDriver.swift",
                "platforms/macos/Sources/AvenUI/AvenWindow.swift",
                *engine.SHARED_EMBEDDER_FILES,
                engine.PDF_VIEWER,
                engine.PLATFORM_CODECS,
                engine.FFMPEG_ADTS,
                "platforms/macos/chromium/args.gn",
                "assets/aven-icon/fold/ivory.icns",
            ]:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"input")
            (root / "signing.json").write_text("{}")
            with (
                patch.object(engine, "LOCAL", root),
                patch.object(engine, "ROOT", root),
                patch.object(engine, "custos_inputs", return_value={}),
                patch.object(engine.subprocess, "check_output", return_value="toolchain"),
            ):
                with patch.object(engine, "signing_identity", return_value="A" * 40):
                    before = engine.inputs(self.lock)
                    native = engine.native_inputs(self.lock)
                with patch.object(engine, "signing_identity", return_value="B" * 40):
                    self.assertNotEqual(before, engine.inputs(self.lock))
                    self.assertNotEqual(native, engine.native_inputs(self.lock))
                with patch.object(engine, "signing_identity", return_value="A" * 40):
                    fixture = root / "tools/fixtures/media.html"
                    fixture.parent.mkdir(parents=True)
                    fixture.write_text("media fixture")
                    fixture_inputs = engine.inputs(self.lock)
                    fixture.write_text("changed media fixture")
                    self.assertNotEqual(fixture_inputs, engine.inputs(self.lock))
                    self.assertEqual(native, engine.native_inputs(self.lock))
                    (root / "Package.swift").write_bytes(b"UI package change")
                    self.assertEqual(native, engine.native_inputs(self.lock))
                    for name in (
                        "core/Sources/AvenCore/Workspace.swift",
                        "platforms/ios/Sources/AvenWebKit/WebKitDriver.swift",
                        "platforms/macos/Sources/AvenUI/AvenWindow.swift",
                    ):
                        previous = engine.inputs(self.lock)
                        (root / name).write_bytes(b"source change")
                        self.assertNotEqual(previous, engine.inputs(self.lock))
                        self.assertEqual(native, engine.native_inputs(self.lock))
                    for shared in (
                        *engine.SHARED_EMBEDDER_FILES,
                        engine.PDF_VIEWER,
                        engine.PLATFORM_CODECS,
                        engine.FFMPEG_ADTS,
                    ):
                        previous = engine.inputs(self.lock)
                        (root / shared).write_text("updated shared Chromium input")
                        self.assertNotEqual(previous, engine.inputs(self.lock))
                        self.assertNotEqual(native, engine.native_inputs(self.lock))
                        native = engine.native_inputs(self.lock)
                    blocker = root / "chromium/adblock/Cargo.lock"
                    blocker.parent.mkdir(parents=True)
                    blocker.write_text("pinned blocker dependencies")
                    self.assertNotEqual(native, engine.native_inputs(self.lock))
                    native = engine.native_inputs(self.lock)
                    (root / "platforms/macos/chromium/args.gn").write_bytes(b"engine change")
                    self.assertNotEqual(native, engine.native_inputs(self.lock))

    def testInvalidOrUnpinnedUpstreamIsRejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "lock.json"
            for key, value in [
                ("upstream", "https://example.com/engine.git"),
                ("commit", "main"),
                ("commit", "../escape"),
                ("version", "latest"),
                ("target", "other"),
            ]:
                path.write_text(json.dumps({**self.lock, key: value}))
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    engine.read_lock(path)

    def testDepsMayOverrideAGitlinkButCannotHideUnverifiedChanges(self):
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            parent = work / "parent"
            child = parent / "child"

            def git(path, *args):
                return subprocess.check_output(
                    ["git", "-c", "user.name=Aven Test", "-c", "user.email=test@aven.invalid", *args],
                    cwd=path,
                    text=True,
                    stderr=subprocess.DEVNULL,
                ).strip()

            child.mkdir(parents=True)
            git(child, "init", "-q")
            (child / "source").write_text("old")
            git(child, "add", "source")
            git(child, "commit", "-qm", "old dependency")
            old = git(child, "rev-parse", "HEAD")
            git(parent, "init", "-q")
            git(parent, "update-index", "--add", "--cacheinfo", f"160000,{old},child")
            git(parent, "commit", "-qm", "parent gitlink")
            (child / "source").write_text("DEPS override")
            git(child, "add", "source")
            git(child, "commit", "-qm", "new dependency")
            revisions = {"parent/child": {"rev": git(child, "rev-parse", "HEAD")}}
            engine.check_dependency_clean(parent, work, revisions)
            with self.assertRaises(ValueError):
                engine.check_dependency_clean(parent, work, {})
            (child / "source").write_text("unverified edit")
            with self.assertRaises(ValueError):
                engine.check_dependency_clean(child, work, revisions)

    def testMissingFloatingOrMismatchedDependencyPinsAreRejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            (work / "src/aven_embedder").mkdir(parents=True)
            (work / "prepared.json").write_text(
                json.dumps({"diff": engine.hashlib.sha256(b"").hexdigest(), "overlay": {}})
            )
            actual = {"src": {"rev": self.lock["commit"]}, "src/dependency": {"rev": "c" * 40}}
            for pinned in (None, "refs/heads/main", "d" * 40):
                expected = {"src/dependency": {"rev": pinned}}

                def run(*args, **kwargs):
                    if args[0] == "gclient":
                        destination = args[args.index("--output-json") + 1]
                        destination.write_text(json.dumps(actual if "--actual" in args else expected))
                    return ""

                with (
                    self.subTest(pin=pinned),
                    patch.object(engine, "workspace", return_value=work),
                    patch.object(engine, "require_head"),
                    patch.object(engine, "run", side_effect=run),
                ):
                    with self.assertRaises(ValueError):
                        engine.check_source(self.lock)

    def testFailedAcceptanceLeavesLastKnownGoodPointerUntouched(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            work = local / "engines" / self.lock["commit"]
            work.mkdir(parents=True)
            accepted = local / "accepted.json"
            accepted.write_text('{"last-known-good":true}')
            (work / "verification.json").write_text(json.dumps({**self.receipt, "passed": False}))
            with patch.object(engine, "LOCAL", local), patch.object(engine, "inputs", return_value="tested-inputs"):
                with self.assertRaises(ValueError):
                    engine.accept(self.lock)
            self.assertEqual(json.loads(accepted.read_text()), {"last-known-good": True})

    def testRunningAcceptedBrowserDoesNotBlockAnEngineUpdate(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            (local / "accepted.json").write_text(json.dumps(self.receipt))

            def launch(*args, **kwargs):
                with (local / "engine-operation.lock").open("w") as other:
                    engine.fcntl.flock(other, engine.fcntl.LOCK_EX | engine.fcntl.LOCK_NB)

            with (
                patch.object(engine, "LOCAL", local),
                patch.object(engine, "artifacts", return_value=self.artifacts),
                patch.object(engine, "run", side_effect=launch),
                patch.object(sys, "argv", ["engine.py", "run"]),
            ):
                engine.main()

    def testRollbackChecksOldArtifactsBeforeChangingThePointer(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            (local / "accepted.json").write_text('{"current":true}')
            (local / "previous-accepted.json").write_text(json.dumps(self.receipt))
            with (
                patch.object(engine, "LOCAL", local),
                patch.object(engine, "artifacts", return_value={"engine": "tampered"}),
            ):
                with self.assertRaises(ValueError):
                    engine.rollback()
            self.assertEqual(json.loads((local / "accepted.json").read_text()), {"current": True})

    @unittest.skipUnless(sys.platform == "darwin", "APFS snapshots are a macOS build feature")
    def testVerifiedSnapshotSurvivesLaterIncrementalBuildChanges(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            app = local / "build/Aven.app"
            binary = app / "Contents/MacOS/Aven"
            ui = app / "Contents/Frameworks/AvenUI.dylib"
            for path in (binary, ui):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"verified bytes")
            (app.parent / "libcomponent.dylib").write_bytes(b"component bytes")
            with patch.object(engine, "LOCAL", local):
                frozen = engine.snapshot(app)
            verified = engine.artifacts(frozen)
            binary.write_bytes(b"new incremental build")
            ui.write_bytes(b"new UI")
            (app.parent / "libcomponent.dylib").write_bytes(b"changed component")
            self.assertEqual(engine.artifacts(frozen), verified)
            self.assertEqual((frozen / "Contents/MacOS/Aven").read_bytes(), b"verified bytes")

    def testRuntimeLinksCannotRedirectToAnUnverifiedExternalLibrary(self):
        with tempfile.TemporaryDirectory() as temporary:
            local = Path(temporary)
            app = local / "out/Aven.app"
            for name in ("Contents/MacOS/Aven", "Contents/Frameworks/AvenUI.dylib"):
                path = app / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"binary")
            external = local / "outside.dylib"
            external.write_bytes(b"not verified")
            (app / "Contents/Frameworks/redirect.dylib").symlink_to(external)
            with self.assertRaises(ValueError):
                engine.artifacts(app)


class DesktopStagingTests(unittest.TestCase):
    def test_staging_can_preserve_tuned_gn_args(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            chromium = root / "chromium"
            chromium.mkdir()

            def git(*arguments):
                return subprocess.run(["git", *arguments], cwd=chromium, check=True, capture_output=True).stdout

            git("init", "-q")
            patches = {
                "desktop.patch": "desktop",
                "navigation.patch": "desktop",
                "download_index.patch": "desktop",
                "dialog_parent.patch": "linux",
                "background_blur.patch": "linux",
                "window_drag.patch": "linux",
                "protected_profiles.patch": "linux",
                "profile_cache.patch": "linux",
            }
            for name in patches:
                (chromium / f"{name}.txt").write_bytes(b"original\n")
            git("add", ".")
            git(
                "-c",
                "user.name=Aven Test",
                "-c",
                "user.email=test@example.invalid",
                "commit",
                "-qm",
                "pin",
                "--no-gpg-sign",
            )

            script = root / "platforms/desktop/build.py"
            sources = {
                "platforms/macos/chromium/lock.json": json.dumps({"commit": git("rev-parse", "HEAD").decode().strip()}),
                "platforms/linux/args.gn": 'target_os = "linux"\ntarget_cpu = "x64"\n',
                "platforms/desktop/chromium/desktop.cc": "shared desktop source",
                "platforms/linux/chromium/window.cc": "Linux window source",
                "platforms/linux/chromium/space_editor.h": "Linux Space editor",
                "platforms/windows/chromium/page_favicon.h": "Shared page favicon observer",
                "platforms/windows/chromium/protected_profile_ui.h": "Shared profile UI",
                "platforms/linux/space_icon_paths.h": "authored Linux Space icon paths",
                "platforms/desktop/prototype/appearance.h": "appearance",
                "platforms/desktop/prototype/aven_store.h": "Linux store",
                "platforms/desktop/prototype/aven_menu_mark.h": "canonical Aven menu mark",
                "platforms/desktop/prototype/aven_core_bridge.h": "core ABI",
                "platforms/desktop/prototype/traffic_control_core_bridge.h": "traffic ABI",
                "platforms/desktop/prototype/application_quit_core_bridge.h": "quit ABI",
                "platforms/desktop/prototype/settings_shortcut_icon_core_bridge.h": "settings ABI",
                "platforms/desktop/chromium/aven_essential_preview_script.inc": "shared service reader",
                "LICENSE": "Aven license",
                "NOTICE": "Aven notice",
                "assets/icons/LICENSE": "MIT icon notice",
                "assets/licenses/Arc-Import-LICENSE.txt": "import notice",
                "platforms/desktop/icons/aven_icons.h": "shared icon paths",
                "core/Sources/AvenDownloadRepositoryABI/aven_download_repository_bridge.h": "canonical Downloads ABI",
                "core/Sources/AvenMediaScan/media_scan.h": "shared Media scan limits",
            }
            for name, content in sources.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content, encoding="utf-8")
            shutil.copyfile(engine.ROOT / "platforms/desktop/build.py", script)
            for name, platform in patches.items():
                tracked = chromium / f"{name}.txt"
                tracked.write_bytes(b"patched\n")
                (root / "platforms" / platform / "chromium" / name).write_bytes(git("diff", "--", tracked.name))
                tracked.write_bytes(b"original\n")

            # The Windows sequence modifies lines introduced by the desktop patch.
            with (root / "platforms/desktop/chromium/navigation.patch").open("ab") as patch_file:
                patch_file.write(
                    b"--- a/desktop.patch.txt\n+++ b/desktop.patch.txt\n@@ -1 +1 @@\n-patched\n+combined\n"
                )

            def stage(*options):
                return subprocess.run(
                    [sys.executable, str(script), str(chromium), "linux", "--custos-sdk", str(root / "sdk"), *options],
                    capture_output=True,
                    text=True,
                )

            overlay = chromium / "aven_desktop"
            args = chromium / "out/aven-linux-arm64/args.gn"
            preserve = "--preserve-gn-args"
            rejected = [
                ((preserve,), "requires an existing regular file"),
                (("--stage-only", preserve, "--gn-args="), "cannot be used with --gn-args"),
                (("--stage-only", preserve), "requires an existing regular file"),
            ]
            for options, error in rejected:
                with self.subTest(options=options):
                    result = stage(*options)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(error, result.stderr)
                    self.assertFalse(overlay.exists())
                    self.assertFalse(args.exists())
                    self.assertEqual(git("status", "--porcelain"), b"")

            initial_args = b'target_os = "linux"\r\ntarget_cpu = "arm64"\r\n# tuned output\r\n'
            template_args = initial_args.split(b"#")[0].replace(b"\r\n", engine.os.linesep.encode())
            args.parent.mkdir(parents=True)
            if sys.platform == "darwin":
                external_args = root / "external-args.gn"
                external_args.write_bytes(initial_args)
                args.symlink_to(external_args)
                result = stage("--stage-only", preserve)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("requires an existing regular file", result.stderr)
                self.assertEqual(external_args.read_bytes(), initial_args)
                self.assertFalse(overlay.exists())
                self.assertEqual(git("status", "--porcelain", "--untracked-files=no"), b"")
                args.unlink()
            overlay.mkdir()
            (overlay / ".aven-platform").write_text("linux\n", encoding="utf-8")
            (overlay / "window.cc").write_text("previous Linux window source", encoding="utf-8")
            unrelated = chromium / "staged.txt"
            unrelated.write_bytes(b"other work\n")
            git("add", unrelated.name)
            index = git("diff", "--cached")
            conflict = chromium / "navigation.patch.txt"
            conflict.write_bytes(b"local edit\n")
            args.write_bytes(initial_args)
            self.assertNotEqual(stage("--stage-only", preserve).returncode, 0)
            self.assertEqual(conflict.read_bytes(), b"local edit\n")
            self.assertEqual((chromium / "desktop.patch.txt").read_bytes(), b"original\n")
            conflict.write_bytes(b"original\n")
            for options, expected in [((preserve,), initial_args), ((), template_args)]:
                with self.subTest(options=options):
                    args.write_bytes(initial_args)
                    before = args.stat().st_mtime_ns
                    result = stage("--stage-only", *options)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(Path(result.stdout.strip()), args.parent.resolve())
                    self.assertEqual((args.parent / "Aven-LICENSE.txt").read_text(), "Aven license")
                    self.assertEqual((args.parent / "Aven-NOTICE.txt").read_text(), "Aven notice")
                    self.assertEqual((args.parent / "AvenIcons-LICENSE.txt").read_text(), "MIT icon notice")
                    self.assertEqual(args.read_bytes(), expected)
                    if options:
                        self.assertEqual(args.stat().st_mtime_ns, before)
                    for name in patches:
                        contents = b"combined\n" if name == "desktop.patch" else b"patched\n"
                        self.assertEqual((chromium / f"{name}.txt").read_bytes(), contents)
                    self.assertEqual(git("diff", "--cached"), index)
                    for name, content in sources.items():
                        if name.endswith((".cc", ".h", ".inc")):
                            self.assertEqual((overlay / Path(name).name).read_bytes(), content.encode("utf-8"))

            staged = {overlay / Path(name).name for name in sources if name.endswith((".cc", ".h", ".inc"))}
            old_time = 1_600_000_000_000_000_000
            for target in staged:
                engine.os.utime(target, ns=(old_time, old_time))
            window_target = overlay / "window.cc"
            window_target.chmod(0o640)
            before = {target: (target.stat().st_mtime_ns, target.stat().st_mode) for target in staged}
            result = stage("--stage-only", preserve)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(before, {target: (target.stat().st_mtime_ns, target.stat().st_mode) for target in staged})

            source = root / "platforms/linux/chromium/window.cc"
            source_time = source.stat().st_mtime_ns
            changed = b"Linux Window source"
            self.assertEqual(len(changed), source.stat().st_size)
            source.write_bytes(changed)
            engine.os.utime(source, ns=(source_time, source_time))
            result = stage("--stage-only", preserve)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(window_target.read_bytes(), changed)
            self.assertNotEqual(window_target.stat().st_mtime_ns, before[window_target][0])
            self.assertEqual(window_target.stat().st_mode, before[window_target][1])
            for target in staged - {window_target}:
                self.assertEqual((target.stat().st_mtime_ns, target.stat().st_mode), before[target])

            missing = overlay / "aven_core_bridge.h"
            missing.unlink()
            before = {target: (target.stat().st_mtime_ns, target.stat().st_mode) for target in staged - {missing}}
            result = stage("--stage-only", preserve)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(missing.read_bytes(), b"core ABI")
            self.assertEqual(before, {target: (target.stat().st_mtime_ns, target.stat().st_mode) for target in before})

    def test_windows_staging_requires_the_matching_sdk_and_dll(self):
        spec = importlib.util.spec_from_file_location("desktop_build", engine.ROOT / "platforms/desktop/build.py")
        build = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(build)
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            lock = root / "chromium/adblock/Cargo.lock"
            lock.parent.mkdir(parents=True)
            lock.write_bytes(b"first")
            dll = root / ".local/adblock-target/aarch64-pc-windows-msvc/release/aven_adblock.dll"
            dll.parent.mkdir(parents=True)
            dll.write_bytes(b"library")
            with self.assertRaisesRegex(ValueError, "Rebuild"):
                build.windows_blocker(root, "arm64")
            dll.with_suffix(".sdk").write_text(build.blocker_id(root, "arm64", dll))
            self.assertEqual(build.windows_blocker(root, "arm64"), dll)
            lock.write_bytes(b"second")
            with self.assertRaisesRegex(ValueError, "Rebuild"):
                build.windows_blocker(root, "arm64")
            lock.write_bytes(b"first")
            dll.write_bytes(b"other build")
            with self.assertRaisesRegex(ValueError, "Rebuild"):
                build.windows_blocker(root, "arm64")

    def test_staging_copy_keeps_same_file_and_missing_source_errors(self):
        spec = importlib.util.spec_from_file_location("desktop_build", engine.ROOT / "platforms/desktop/build.py")
        build = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(build)
        with tempfile.TemporaryDirectory() as temporary:
            source = Path(temporary) / "source.cc"
            source.write_bytes(b"source")
            with self.assertRaises(shutil.SameFileError):
                build.copy_if_changed(source, source)
            with self.assertRaises(FileNotFoundError):
                build.copy_if_changed(source.with_name("missing.cc"), source)
            self.assertEqual(source.read_bytes(), b"source")
            destination = source.with_name("destination.cc")
            destination.write_bytes(b"previous")
            read_bytes = Path.read_bytes

            def comparison_read(path):
                if path == destination:
                    raise PermissionError("write-only destination")
                return read_bytes(path)

            with patch.object(Path, "read_bytes", comparison_read):
                build.copy_if_changed(source, destination)
            self.assertEqual(destination.read_bytes(), b"source")


if __name__ == "__main__":
    unittest.main()
