import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


class MacStartupTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_profile_routes_are_blocked_without_blocking_browsing_settings(self):
        source = (Path(__file__).resolve().parents[2] / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
        policy = re.search(r"^bool IsChromiumProfileURL\(.*?^\}", source, re.MULTILINE | re.DOTALL)
        self.assertIsNotNone(policy)
        program = (
            """
#include <cassert>
#include <string>
#include <string_view>
struct GURL {
  std::string scheme, hostname, pathname;
  bool SchemeIs(const char* candidate) const { return scheme == candidate; }
  const auto& host() const { return hostname; }
  const auto& path() const { return pathname; }
};
"""
            + policy.group()
            + """
int main() {
  for (const char* host : {"profile-picker", "profile-internals", "profile-customization"}) {
    assert(IsChromiumProfileURL({"chrome", host, "/"}));
    assert(IsChromiumProfileURL({"chrome-untrusted", host, "/"}));
    assert(!IsChromiumProfileURL({"https", host, "/"}));
  }
  for (const char* path : {"/people", "/manageProfile", "/account", "/googleServices",
                           "/syncSetup", "/signOut", "/importData"}) {
    assert(IsChromiumProfileURL({"chrome", "settings", path}));
    assert(IsChromiumProfileURL({"chrome", "settings", std::string(path) + "/advanced"}));
    assert(!IsChromiumProfileURL({"https", "settings", path}));
  }
  for (const char* path : {"/", "/privacy", "/payments", "/searchEngines", "/content/siteDetails"}) {
    assert(!IsChromiumProfileURL({"chrome", "settings", path}));
  }
}
"""
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "profile-routes-test"
            subprocess.run(
                ["c++", "-std=c++20", "-x", "c++", "-o", str(executable), "-"],
                input=program,
                text=True,
                capture_output=True,
                check=True,
            )
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_reopen_is_handled_before_and_after_native_ui_loads(self):
        source = (Path(__file__).resolve().parents[2] / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
        handler = re.search(r"^bool AvenHandleApplicationReopen\(\) \{.*?^\}", source, re.MULTILINE | re.DOTALL)
        factory = re.search(
            r"^std::unique_ptr<ChromeBrowserMainExtraParts> CreateAvenNativeExtraParts\(\) \{.*?^\}",
            source,
            re.MULTILINE | re.DOTALL,
        )
        self.assertIsNotNone(handler)
        self.assertIsNotNone(factory)
        native_ui = re.search(r"^bool AvenUsesNativeUI\(\) \{.*?^\}", source, re.MULTILINE | re.DOTALL)
        self.assertIsNotNone(native_ui)
        native_patch = (
            Path(__file__).resolve().parents[2] / "platforms/macos/chromium/patches/native-ui.patch"
        ).read_text()
        repeat = re.search(
            r"^\+  if \(command_line.GetArgs\(\).empty\(\) && AvenHandleApplicationReopen\(\)\) \{\n"
            r"\+    return;\n\+  \}",
            native_patch,
            re.MULTILINE,
        )
        self.assertIsNotNone(repeat)
        picker = re.search(r"^\+  if \(AvenUsesNativeUI\(\)\) \{\n\+    return;\n\+  \}", native_patch, re.MULTILINE)
        self.assertIsNotNone(picker)
        program = (
            "#include <cassert>\n#include <memory>\n#include <vector>\n#include <string>\n"
            "struct ChromeBrowserMainExtraParts {};\n"
            "using AvenNativeExtraParts = ChromeBrowserMainExtraParts;\n"
            "bool native_ui_enabled = false;\nvoid (*reopen_ui)() = nullptr;\n"
            + factory.group()
            + "\n"
            + handler.group()
            + "\n"
            + native_ui.group()
            + """
struct CommandLine {
  std::vector<std::string> args;
  const auto& GetArgs() const { return args; }
};
int chromium_starts = 0;
int picker_displays = 0;
void show_profile_picker() {
"""
            + "\n".join(line[1:] for line in picker.group().splitlines())
            + """
  ++picker_displays;
}
void repeated_launch(const CommandLine& command_line) {
"""
            + "\n".join(line[1:] for line in repeat.group().splitlines())
            + """
  ++chromium_starts;
}
int main() {
  assert(!AvenHandleApplicationReopen());
  assert(!AvenUsesNativeUI());
  show_profile_picker();
  assert(picker_displays == 1);
  repeated_launch({});
  assert(chromium_starts == 1);
  auto parts = CreateAvenNativeExtraParts();
  assert(AvenUsesNativeUI());
  show_profile_picker();
  assert(picker_displays == 1);
  repeated_launch({});
  assert(chromium_starts == 1);
  repeated_launch({{"https://example.test/"}});
  assert(chromium_starts == 2);
  assert(AvenHandleApplicationReopen());
  assert(AvenHandleApplicationReopen());
  static int presentations = 0;
  reopen_ui = [] { ++presentations; };
  assert(AvenHandleApplicationReopen());
  assert(presentations == 1);
  assert(AvenHandleApplicationReopen());
  assert(presentations == 2);
  show_profile_picker();
  show_profile_picker();
  assert(picker_displays == 1);
  assert(presentations == 2);
}
"""
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "startup-test"
            subprocess.run(
                ["c++", "-std=c++20", "-x", "c++", "-o", str(executable), "-"],
                input=program,
                text=True,
                capture_output=True,
                check=True,
            )
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
