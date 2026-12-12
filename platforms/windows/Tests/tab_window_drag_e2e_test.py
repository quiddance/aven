"""Host source-contract checks; Windows compilation and physical input remain separate."""

import hashlib
import importlib.util
import json
import re
import unittest
from pathlib import Path
from threading import Lock
from types import SimpleNamespace
from unittest import mock

ROOT = Path(__file__).resolve().parents[3]
INPUT = ROOT / "platforms/windows/Tests/pinned_input.cs"
LEAF = ROOT / "platforms/windows/Tests/pinned_tab_window_drag.ps1"
START = "    // Opt-in external tab-window witness;"
END = "    // End opt-in external tab-window witness.\n"
LEGACY_SHA = "663A6209F486B2A235CDA79CA8069AD91E6FB2EEC9D27E5737A8878B7E79118F"


def extension():
    source = INPUT.read_text()
    begin = source.index(START)
    end = source.index(END, begin) + len(END)
    return source, source[begin:end], source[:begin] + source[end:]


def leaf_function(name):
    source = LEAF.read_text()
    begin = source.index("    function " + name)
    match = re.search(r"(?m)^    function ", source[begin + 1 :])
    return source[begin : begin + 1 + match.start()] if match else source[begin:]


class TabWindowDragE2ESourceTests(unittest.TestCase):
    def test_every_legacy_input_byte_is_preserved(self):
        _, _, legacy = extension()
        self.assertEqual(hashlib.sha256(legacy.encode()).hexdigest().upper(), LEGACY_SHA)

    def test_extension_reuses_input_without_new_injection_or_focus_routes(self):
        _, added, _ = extension()
        for forbidden in (
            "SendInput(",
            "SetForegroundWindow(",
            "SetPhysicalCursorPos(",
            "AttachThreadInput(",
            "PostMessage(",
            "GetWindowText",
            "SetCapture(",
        ):
            self.assertNotIn(forbidden, added)
        self.assertEqual(added.count("BeginSidebarDrag(source, pid, island, x, y)"), 1)
        self.assertEqual(added.count("MoveExactPointer(proof.Source,"), 1)
        self.assertEqual(added.count("ReleaseSidebarDrag()"), 1)
        self.assertNotIn("AutomationElement", added)

    def test_static_ghost_capture_keeps_old_capture_helper_and_held_native_admission(self):
        capture = leaf_function("TWD-CaptureGhost")
        self.assertNotIn("Feature-Focus", capture)
        self.assertNotIn("Feature-Capture", capture)
        self.assertNotIn("AutomationElement", capture)
        self.assertNotIn("CopyFromScreen", capture)
        self.assertNotIn("--motion", capture)
        self.assertIn("-f $before[0],$featurePid,$exe,$bmp", capture)
        self.assertEqual(capture.count("ObserveHeldTabWindowDrag($Proof)"), 3)
        helper = ROOT / "platforms/windows/Tests/window_capture.cpp"
        self.assertEqual(
            hashlib.sha256(helper.read_bytes()).hexdigest().upper(),
            "695968934C6AEF8D8D32926D10B437B4AC951FC1D79ABD881910A921B8FF9DD0",
        )

    def test_real_menu_and_no_post_action_activation_repair(self):
        source = LEAF.read_text()
        self.assertIn("Feature-Key ContextMenu $rowID", source)
        self.assertIn("Feature-Key Enter $menuID", source)
        self.assertNotIn("Feature-Menu 'Show in New Window'", source)
        self.assertNotIn("InvokePattern", source)
        self.assertNotIn("SetForegroundWindow", source)
        self.assertNotIn("MW-Activate", source)
        self.assertEqual(source.count("TWD-SetupActivate $featurePrimary"), 1)
        self.assertLess(source.index("TWD-SetupActivate $featurePrimary"), source.index("$case.phase='outside-cancel'"))
        self.assertIn("TWD-Retained $source $sourceBefore;TWD-Pulse $source", source)

    def test_desktop_and_final_product_require_explicit_admission(self):
        source = LEAF.read_text()
        self.assertIn("$Admission.CompanionVersion -eq 2", source)
        self.assertIn("aven_core_workspace_transfer_window_tab", source)
        self.assertIn("a separately bound existing inert underlay is required", source)
        self.assertIn("'StageReceiptSha256','MetadataReceiptSha256','SourceBindingsSha256'", source)
        self.assertNotIn("Start-Browser", source)
        self.assertNotIn("Feature-Relaunch", source)

    def test_post_commit_endpoint_is_freshly_authenticated_and_strict_normal_path(self):
        retained = leaf_function("TWD-Retained")
        self.assertIn("$Page.renderer -eq $Before.renderer", retained)
        self.assertIn("authenticated_fresh_destination=$true", retained)
        self.assertIn("legacy_hwnd_identity_required=$true", retained)
        page = leaf_function("TWD-Page")
        self.assertIn("$page=Feature-Page", page)
        self.assertIn("$Page", retained)
        self.assertIn("Chrome_RenderWidgetHostHWND", page)
        self.assertIn("::GetParent($native) -eq $page.viewport", page)

    def test_setup_caption_call_matches_existing_public_helper_arity(self):
        signatures = re.findall(r"public static void ClickOwnedBrowserCaption\(([^)]*)\)\s*\{", INPUT.read_text(), re.S)
        self.assertEqual(len(signatures), 1)
        parameters = signatures[0].split(",")
        self.assertEqual(len(parameters), 9)
        calls = re.findall(r"\[AvenPinnedInput\]::ClickOwnedBrowserCaption\(([^)]*)\)", LEAF.read_text())
        self.assertEqual(len(calls), 1)
        arguments = calls[0].split(",")
        self.assertEqual(len(arguments), len(parameters))
        self.assertEqual(arguments[-1], "$guard")

    def test_target_role_returns_complete_personal_document_with_ordinary_names(self):
        role = re.search(r"(?m)^    \$targetRole='([^']+)'$", LEAF.read_text()).group(1)
        path = LEAF.parent / "pinned_child_fixture.py"
        spec = importlib.util.spec_from_file_location("actual_tab_window_fixture", path)
        helper = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(helper)
        self.assertEqual(helper.MULTI_WINDOW_PROFILES[role], "personal")
        responses, handlers = [], []

        class FixtureBase:
            def respond(self, page):
                responses.append(page)

            def send_response(self, *_):
                raise AssertionError("The ordinary target must not enter the held-tail response.")

            def send_error(self, *_):
                raise AssertionError("The exact target role must be accepted.")

        class Captured(Exception):
            pass

        def capture_server(address, handler):
            self.assertEqual(address, ("127.0.0.1", 0))
            handlers.append(handler)
            raise Captured

        fixture = SimpleNamespace(Fixture=FixtureBase, ThreadingHTTPServer=capture_server)
        with mock.patch.object(helper, "load_fixture", return_value=fixture), self.assertRaises(Captured):
            helper.serve_features(Path("unused"), Path("unused"), "left", "MultiWindow")
        handler = handlers[0]()
        handler.path = "/feature-page?multi=" + role
        handler.headers = {}
        handler.server = SimpleNamespace(
            multi_window_lock=Lock(),
            multi_window={"sources": [], "echoes": [], "reload_timeouts": []},
            requests=[],
            loads={"/feature-page": []},
            reload_responses=[],
        )
        with mock.patch.object(helper, "Event", side_effect=AssertionError("No withholding gate is permitted.")):
            handler.do_GET()
        self.assertEqual(len(responses), 1)
        self.assertEqual(handler.server.reload_responses, [])
        source = handler.server.multi_window["sources"][0]
        self.assertEqual(source["role"], role)
        self.assertEqual(handler.server.loads["/feature-page"], [source["token"]])
        self.assertIn("Feature document " + source["token"], responses[0])
        for name in (
            "Feature draft",
            "Multiwindow profile state",
            "Multiwindow profile echo",
            "Multiwindow document state",
        ):
            self.assertIn('aria-label="' + name + '"', responses[0])
            self.assertNotIn('aria-label="' + name + " " + role + '"', responses[0])

    def test_no_existing_case_or_fixture_caller_changes(self):
        expected = {
            "pinned_features.ps1": "ED9B1D6D311352B5BAABD771F639FDFBFC402D6D32CCC034E9403F297E937019",
            "pinned_child_fixture.py": "AB1D19F97A8A38080DBFEEF4FA2A0080487AF82DB4B50DFDC5C0345EAC30E1AB",
        }
        for name, digest in expected.items():
            with self.subTest(name=name):
                self.assertEqual(hashlib.sha256((LEAF.parent / name).read_bytes()).hexdigest().upper(), digest)

    def test_task_binding_is_an_exact_reversible_single_case_seam(self):
        recipe = ROOT / ".local/windows-tab-window-drag/e2e/binding-recipe.json"
        data = json.loads(recipe.read_text())
        source = (ROOT / data["path"]).read_text()
        self.assertEqual(source.count(data["old"]), 1)
        mapped = source.replace(data["old"], data["new"])
        self.assertEqual(mapped.count(data["new"]), 1)
        self.assertEqual(mapped.replace(data["new"], data["old"]), source)
        self.assertNotIn("--force-renderer-accessibility", data["new"])
        for name in (INPUT, LEAF):
            raw = name.read_bytes()
            self.assertNotIn(b"\r", raw)
            self.assertTrue(raw.endswith(b"\n"))
            self.assertTrue(all(line.rstrip() == line for line in raw.splitlines()))


if __name__ == "__main__":
    unittest.main()
